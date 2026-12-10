#!/usr/bin/env python3
"""Exercise the staged DSH runtime over the same private socket RPC used by iOS."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Thread
import json
from pathlib import Path
import shutil
import socket
import struct
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "ios" / "Sources" / "Resources" / "DSHRuntime"
ENTRY = RUNTIME / "ios-supervisor.mjs"


class Peer:
    def __init__(self, connection):
        self.connection = connection
        self.connection.settimeout(30)
        self.buffer = bytearray()
        self.next_id = 1
        self.credentials = []
        self.fixture_endpoint = None
        self.fixture_tool_turn = None
        self.notifications = []

    def send(self, message):
        payload = json.dumps(message, separators=(",", ":")).encode("utf-8")
        self.connection.sendall(struct.pack(">I", len(payload)) + payload)

    def receive(self):
        while len(self.buffer) < 4 or len(self.buffer) < 4 + struct.unpack(">I", self.buffer[:4])[0]:
            chunk = self.connection.recv(65_536)
            if not chunk:
                raise EOFError("Embedded Node process closed the IPC socket")
            self.buffer.extend(chunk)
        length = struct.unpack(">I", self.buffer[:4])[0]
        message = json.loads(bytes(self.buffer[4:4 + length]))
        del self.buffer[:4 + length]
        return message

    def answer_runtime(self, message):
        method = message.get("method")
        if method == "runtime.ready":
            self.send({"jsonrpc": "2.0", "id": message["id"], "result": {"accepted": True}})
        elif method == "credential.resolve":
            self.credentials.append(message.get("params", {}).get("apiBaseURL"))
            endpoint = message.get("params", {}).get("apiBaseURL")
            value = "fixture-only" if self.fixture_endpoint and endpoint == self.fixture_endpoint else ""
            self.send({"jsonrpc": "2.0", "id": message["id"], "result": {"value": value}})
        elif method == "credential.describe":
            self.send({"jsonrpc": "2.0", "id": message["id"], "result": {"configured": False}})
        elif (method == "native.tool.execute" and self.fixture_tool_turn is not None
              and message.get("params", {}).get("turnId") == self.fixture_tool_turn
              and message.get("params", {}).get("name") == "python_exec"):
            self.send({"jsonrpc": "2.0", "id": message["id"], "result": {
                "output": "Tool failed: IPC error (-32000): Traceback (most recent call last): "
                          + message["params"].get("args", {}).get("code", "fixture")
            }})
        elif method == "runtime.failed":
            raise RuntimeError(message.get("params", {}).get("message", "DSH runtime failed"))
        elif message.get("id") is not None:
            self.send({
                "jsonrpc": "2.0", "id": message["id"],
                "error": {"code": -32601, "message": f"Unexpected runtime request: {method}"},
            })

        elif method in ("chat.retryAvailable", "chat.done", "approval.request", "approval.closed", "dsh.tool.event",
                        "chat.userCommitted", "chat.stepCommitted", "chat.stepRetried", "chat.durableThrough", "chat.delta"):
            self.notifications.append(message)

    def wait_for_notice(self, method, turn_id):
        while True:
            for index, notice in enumerate(self.notifications):
                params = notice["params"]
                if params.get("turnId") == turn_id:
                    if notice["method"] == method:
                        self.notifications.pop(index)
                        return params
                    if notice["method"] == "chat.done":
                        raise AssertionError(f"Turn ended before {method}: {params}")
            self.answer_runtime(self.receive())

    def start(self):
        message = self.receive()
        if message.get("method") != "runtime.ready":
            raise RuntimeError(f"Expected runtime.ready, received {message}")
        self.answer_runtime(message)

    def request(self, method, params=None):
        request_id = self.next_id
        self.next_id += 1
        self.send({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params or {}})
        while True:
            message = self.receive()
            if message.get("id") == request_id and "method" not in message:
                if "error" in message:
                    raise RuntimeError(message["error"].get("message", "DSH RPC failed"))
                return message.get("result")
            self.answer_runtime(message)

    def wait_for_chat_done(self):
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            message = self.receive()
            if message.get("method") == "chat.done":
                return message.get("params", {})
            self.answer_runtime(message)
        raise TimeoutError("DSH did not settle the chat turn")


def start_runtime(node, workspace, database):
    parent, child = socket.socketpair()
    command = [
        node, "--no-warnings", "--expose-internals", str(ENTRY), f"--ipc-fd={child.fileno()}",
        f"--workspace={workspace}", f"--database={database}",
        "--api-base=https://api.deepseek.com", "--worker-heap-mb=384",
    ]
    process = subprocess.Popen(
        command, cwd=RUNTIME, pass_fds=(child.fileno(),), stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    child.close()
    return Peer(parent), process


def stop_runtime(peer, process):
    peer.connection.close()
    try:
        process.wait(timeout=10)
    except subprocess.TimeoutExpired:
        process.terminate()
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=5)
    if process.returncode not in (0, -15):
        error = process.stderr.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"Embedded Node exited with {process.returncode}: {error[-4_000:]}")


def plugin_fixture(workspace, name, module):
    path = workspace / "plugin-imports" / name
    path.mkdir(parents=True)
    (path / "package.json").write_text(json.dumps({
        "name": name, "version": "1.0.0", "type": "module",
        "dsh": {"bundle": {"patch": "./cordis.patch.yml", "platforms": ["ios"]}},
    }))
    (path / "cordis.patch.yml").write_text(
        f"- insert:\n    - id: {name}\n      name: ./{name}.mjs\n"
    )
    (path / f"{name}.mjs").write_text(module)
    return {"path": str(path)}


def check_plugin_restart(peer, workspace):
    good = "dsbot-smoke-good"
    bad = "dsbot-smoke-bad"
    for name, module, rollback in (
        (good, "export default { apply() {} }", False),
        (bad, "export default { apply() { throw new Error('fixture failure') } }", True),
    ):
        staged = peer.request("plugins.install.local", plugin_fixture(workspace, name, module))
        if not staged.get("restartRequired"):
            raise AssertionError(f"Plugin was not staged: {staged}")
        restarted = peer.request("runtime.restart")
        if restarted.get("rolledBack") != rollback or restarted.get("safeMode"):
            raise AssertionError(f"Unexpected plugin restart result: {restarted}")
        bundles = peer.request("agent.info")["profile"]["bundles"]
        if good not in bundles or bad in bundles:
            raise AssertionError(f"Incorrect effective profile: {bundles}")
    peer.request("plugins.remove", {"name": good})
    peer.request("runtime.restart")
    if good in peer.request("agent.info")["profile"]["bundles"]:
        raise AssertionError("Removed plugin is still active")


def check_image_config_application(peer):
    before = peer.request("imagegen.configStatus")
    assert before["state"] == "active" and not before["restartRequired"], before
    saved = peer.request("plugins.config.set", {
        "name": "dsh-image-gen",
        "config": {"provider": "openai", "openaiModel": "fixture-local-only", "googleNative": True},
    })
    assert saved["entryId"] == "image-gen" and saved["restartRequired"], saved
    pending = peer.request("imagegen.configStatus")
    assert pending["restartRequired"] and pending["config"] == before["config"], pending
    restarted = peer.request("runtime.restart")
    assert not restarted["rolledBack"] and not restarted["safeMode"], restarted
    applied = peer.request("imagegen.configStatus")
    assert applied["state"] == "active" and not applied["restartRequired"], applied
    assert applied["config"]["openaiModel"] == "fixture-local-only", applied
    assert applied["effectiveConfig"]["provider"] == "openai", applied
    assert applied["effectiveConfig"]["googleNative"] is True, applied
    peer.request("plugins.config.set", {"name": "dsh-image-gen", "config": {}})
    peer.request("runtime.restart")
    cleared = peer.request("imagegen.configStatus")
    assert cleared["state"] == "active" and cleared["config"] == before["config"], cleared


def check_clear_confirmation_scope(peer):
    session_id = "clear-confirm-fixture"
    peer.request("chat.send", {
        "sessionId": session_id, "turnId": "clear-scope-test", "model": "deepseek-flash",
        "apiBaseURL": "https://api.deepseek.com", "systemPrompt": "", "text": "Clear scope fixture",
        "legacyHistory": [], "customTools": False, "isGroup": False,
    })
    peer.wait_for_chat_done()
    target = peer.request("session.history", {"sessionId": session_id})
    assert any(row.get("content") == "Clear scope fixture" for row in target.get("messages", [])), target
    others = peer.request("session.history", {"sessionId": "smoke"})["messages"]
    assert others, "missing control conversation"
    receipt = peer.request("session.clear", {"sessionId": session_id})
    assert receipt["cleared"] is True, receipt
    try:
        after = peer.request("session.history", {"sessionId": session_id})
    except RuntimeError as error:
        if str(error) != f'session "ios:{session_id}" not found':
            raise
    else:
        assert not after.get("messages"), "target was not cleared"
    assert peer.request("session.history", {"sessionId": "smoke"})["messages"] == others, "another topic changed"


def check_preparation_abort(peer, workspace):
    name = "dsbot-pending-turn-fixture"
    plugin = """
import { access, writeFile } from 'node:fs/promises'
import { setTimeout as delay } from 'node:timers/promises'
export default {
  inject: ['sessionPersistence'],
  apply(ctx) {
    const store = ctx.sessionPersistence
    const original = store.stat.bind(store)
    store.stat = async (id) => {
      if (id === 'ios:preparation') {
        await writeFile('preparation-entered', '')
        for (let retry = 0; retry < 500; retry++) {
          if (await access('preparation-release').then(() => true, () => false)) break
          await delay(10)
        }
      }
      return original(id)
    }
  }
}
"""
    peer.request("plugins.install.local", plugin_fixture(workspace, name, plugin))
    peer.request("runtime.restart")
    request_id = peer.next_id
    peer.next_id += 1
    peer.send({"jsonrpc": "2.0", "id": request_id, "method": "chat.send", "params": {
        "sessionId": "preparation", "turnId": "preparing-turn", "model": "deepseek-flash",
        "apiBaseURL": "https://api.deepseek.com", "text": "must never be sent",
    }})
    deadline = time.monotonic() + 5
    while not (workspace / "preparation-entered").exists():
        if time.monotonic() > deadline:
            raise AssertionError("The agent never entered the delayed preparation phase")
        time.sleep(0.01)
    second_id = peer.next_id
    peer.next_id += 1
    peer.send({"jsonrpc": "2.0", "id": second_id, "method": "chat.send", "params": {
        "sessionId": "preparation-other", "turnId": "preparing-other", "model": "deepseek-flash",
        "apiBaseURL": "https://api.deepseek.com", "text": "also must never be sent",
    }})
    try:
        try:
            peer.request("session.truncateFromSeq", {"sessionId": "preparation", "sequence": 0})
        except RuntimeError as error:
            assert "Cannot truncate" in str(error), error
        else:
            raise AssertionError("Truncation was allowed during turn preparation")
        for session in ("preparation", "preparation-third"):
            try:
                peer.request("chat.send", {"sessionId": session, "turnId": "overflow",
                                          "model": "deepseek-flash", "text": "must be rejected"})
            except RuntimeError as error:
                assert "running or preparing" in str(error), error
            else:
                raise AssertionError("Duplicate or third preparation was incorrectly admitted")
        for turn in ("preparing-turn", "preparing-other"):
            result = peer.request("chat.abort", {"turnId": turn})
            assert result.get("aborted") is True, result
    finally:
        (workspace / "preparation-release").touch()
    for turn, session in (("preparing-turn", "preparation"), ("preparing-other", "preparation-other")):
        event = peer.wait_for_notice("chat.done", turn)
        assert event["status"] == "aborted" and event["submitted"] is False, event
        state = peer.request("session.history.page", {"sessionId": session})
        assert not state.get("messages"), state
    peer.request("plugins.remove", {"name": name})
    peer.request("runtime.restart")


def check_worker_exit_recovery(peer, workspace):
    name = "dsbot-worker-exit-fixture"
    module = """
import { setTimeout as delay } from 'node:timers/promises'
import { existsSync, writeFileSync } from 'node:fs'
export default {
  inject: ['sessionPersistence'],
  apply(ctx) {
    const store = ctx.sessionPersistence
    const original = store.stat.bind(store)
    store.stat = async (id) => {
      if (id === 'ios:worker-exit-fixture' && !existsSync('worker-exit-fixture-triggered')) {
        writeFileSync('worker-exit-fixture-triggered', '')
        await delay(350)
        process.exit(72)
      }
      return original(id)
    }
  }
}
"""
    peer.request("plugins.install.local", plugin_fixture(workspace, name, module))
    peer.request("runtime.restart")
    params = {"sessionId": "worker-exit-fixture", "turnId": "worker-exit-turn",
              "model": "deepseek-flash", "apiBaseURL": "https://api.deepseek.com",
              "text": "must not replay"}
    first = peer.next_id
    peer.next_id += 1
    peer.send({"jsonrpc": "2.0", "id": first, "method": "chat.send", "params": params})
    try:
        peer.request("chat.send", params)
    except RuntimeError as error:
        assert "running or preparing" in str(error), error
    else:
        raise AssertionError("A duplicate turn was admitted")
    observed = []
    for _ in range(12):
        message = peer.receive()
        method = message.get("method")
        if method == "runtime.recovering":
            observed.append("recovering")
            assert message["params"]["kind"] == "worker_exit", message
            assert message["params"]["exitCode"] == 72, message
            assert message["params"]["interruptedTurns"] == 1, message
        elif method == "chat.done":
            observed.append("settled")
            assert message["params"]["turnId"] == params["turnId"], message
            assert message["params"]["interruptedByRuntime"] is True, message
        elif message.get("id") == first and "error" in message:
            observed.append("lost_ack")
            assert message["error"]["code"] == -32070, message
        else:
            peer.answer_runtime(message)
        if method == "runtime.ready":
            break
    assert observed == ["recovering", "settled", "lost_ack"], observed
    assert peer.request("runtime.health")["ok"]
    saved = peer.request("session.history.page", {"sessionId": params["sessionId"]})
    assert saved["messages"] == [], saved
    peer.request("plugins.remove", {"name": name})
    peer.request("runtime.restart")

def check_idle_memory_shedding(peer):
    before = peer.request("runtime.health")
    assert before["activeAgents"] > 0 and not before["activeTurns"], before
    result = peer.request("runtime.memory_pressure", {"tier": "critical"})
    after = peer.request("runtime.health")
    assert 0 < result["evictedAgents"] <= 2, result
    assert after["activeAgents"] == before["activeAgents"] - result["evictedAgents"], after
    assert after["retainedHandles"] == before["retainedHandles"] - result["evictedAgents"], after
    assert_retry_history(peer)


def check_model_retry(peer, workspace):
    requests = []

    class Model(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            requests.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()

            def event(kind, **fields):
                data = json.dumps({"type": kind, **fields})
                self.wfile.write(f"event: {kind}\ndata: {data}\n\n".encode())

            event("message_start", message={"id": "fixture", "type": "message", "role": "assistant",
                                           "model": "deepseek-flash", "content": [], "usage": {"input_tokens": 2}})
            if session == "tool-status-fixture" and len(requests) in (1, 2):
                event("content_block_start", index=0, content_block={
                    "type": "tool_use", "id": "status-test-1", "name": "python_exec", "input": {}})
                event("content_block_delta", index=0, delta={
                    "type": "input_json_delta", "partial_json": json.dumps({"code": f"print('local fixture {len(requests)}')"})})
                event("content_block_stop", index=0)
                event("message_delta", delta={"stop_reason": "tool_use"}, usage={"output_tokens": 10})
                event("message_stop")
                return
            if session == "long-tool-fixture" and len(requests) == 1:
                for index in range(55):
                    event("content_block_start", index=index, content_block={
                        "type": "tool_use", "id": f"read-{index}", "name": "read", "input": {}})
                    event("content_block_delta", index=index, delta={
                        "type": "input_json_delta", "partial_json": json.dumps({"file_path": "approved.txt"})})
                    event("content_block_stop", index=index)
                event("message_delta", delta={"stop_reason": "tool_use"}, usage={"output_tokens": 100})
                event("message_stop")
                return
            if session == "bounded-relay-fixture":
                event("content_block_start", index=0, content_block={"type": "text", "text": ""})
                for _ in range(80):
                    event("content_block_delta", index=0, delta={"type": "text_delta", "text": "流🌱" * 600})
                event("content_block_stop", index=0)
                event("message_delta", delta={"stop_reason": "end_turn"}, usage={"output_tokens": 24000})
                event("message_stop")
                return
            files = []
            if session == "approval-fixture" and len(requests) == 1:
                files = ["approved.txt", "denied.txt"]
            if session == "steer-reconcile-fixture" and len(requests) == 1:
                files = ["steer-approved.txt"]
            if session == "retry-fixture" and len(requests) == 2:
                files = ["retry-must-not-write.txt"]
            if files:
                offset = 0
                if session in ("approval-fixture", "steer-reconcile-fixture"):
                    event("content_block_start", index=0, content_block={"type": "text", "text": ""})
                    event("content_block_delta", index=0, delta={"type": "text_delta", "text": "I will write the notes."})
                    event("content_block_stop", index=0)
                    offset = 1
                for index, filename in enumerate(files, start=offset):
                    event("content_block_start", index=index, content_block={
                        "type": "tool_use", "id": f"write-{index}", "name": "write", "input": {}})
                    event("content_block_delta", index=index, delta={
                        "type": "input_json_delta",
                        "partial_json": json.dumps({"file_path": filename, "content": "fixture"}),
                    })
                    event("content_block_stop", index=index)
                event("message_delta", delta={"stop_reason": "tool_use"}, usage={"output_tokens": 10})
                event("message_stop")
                return
            event("content_block_start", index=0, content_block={"type": "text", "text": ""})
            failed = session == "cancel-fixture" or (session == "retry-fixture" and len(requests) == 1)
            text = "Partial." if failed else "Recovered."
            event("content_block_delta", index=0, delta={"type": "text_delta", "text": text})
            if failed:
                event("error", error={"type": "api_error", "message": "fixture interruption"})
                return
            event("content_block_stop", index=0)
            event("message_delta", delta={"stop_reason": "end_turn"}, usage={"output_tokens": 2})
            event("message_stop")

    with ThreadingHTTPServer(("127.0.0.1", 0), Model) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        peer.fixture_endpoint = f"http://127.0.0.1:{server.server_port}"
        try:
            for session in ("retry-fixture", "cancel-fixture"):
                turn = session + "-turn"
                peer.request("chat.send", {
                    "sessionId": session, "turnId": turn, "text": "Write a greeting.",
                    "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash",
                    "interactiveRetry": True, "customTools": True,
                })
                notice = peer.wait_for_notice("chat.retryAvailable", turn)
                assert not peer.request("chat.steer", {"sessionId": session, "turnId": turn,
                    "requestId": "while-waiting-for-retry", "text": "don't enqueue this"})["steered"]
                if session == "retry-fixture":
                    try:
                        peer.request("chat.send", {"sessionId": "other-provider", "turnId": "cross-provider",
                                                   "model": "deepseek-flash", "apiBaseURL": "https://gateway.example/v1",
                                                   "text": "must not disturb the active turn"})
                    except RuntimeError as error:
                        assert "当前模型服务商" in str(error), error
                    else:
                        raise AssertionError("A different endpoint was admitted during an active turn")
                assert not peer.request("chat.retry", {**notice, "turnId": "stale"})["accepted"]
                if session == "cancel-fixture":
                    assert peer.request("chat.abort", {"turnId": turn})["aborted"]
                    assert not peer.request("chat.retry", notice)["accepted"]
                    assert peer.wait_for_notice("chat.done", turn)["status"] == "aborted"
                    break
                first_receipt = peer.request("chat.retry", notice)
                assert first_receipt == {"accepted": True, "repeated": False}, first_receipt
                repeat_receipt = peer.request("chat.retry", notice)
                assert repeat_receipt == {"accepted": True, "repeated": True}, repeat_receipt
                unrelated = peer.request("chat.retry", {**notice, "sessionId": "other-retry-scope"})
                assert unrelated == {"accepted": False, "reason": "step-unavailable"}, unrelated
                done = peer.wait_for_notice("chat.done", turn)
                assert done["status"] == "completed", done
                ordered_notices = [notice for notice in peer.notifications if notice["params"].get("turnId") == turn]
                user = next(row["params"]["message"] for row in ordered_notices if row["method"] == "chat.userCommitted")
                durable_steps = [row["params"]["message"] for row in ordered_notices
                                 if row["method"] == "chat.stepCommitted" and row["params"]["message"]]
                retry_mark = next(row["params"]["sequence"] for row in ordered_notices if row["method"] == "chat.stepRetried")
                history_rows = peer.request("session.history.page", {"sessionId": session})["messages"]
                history_by_id = {row["id"]: row for row in history_rows}
                assert user["sequence"] < retry_mark, (user, retry_mark)
                assert len(durable_steps) >= 2 and durable_steps[0]["sequence"] == retry_mark, durable_steps
                assert [row["id"] for row in done["assistantMessages"]] == [row["id"] for row in durable_steps], done
                assert all(history_by_id[row["id"]]["sequence"] == row["sequence"] for row in durable_steps)
                assert history_by_id[durable_steps[0]["id"]]["retried"] is True, history_rows
                assert history_by_id[durable_steps[-1]["id"]]["presentationOrder"], history_rows
                assert peer.request("chat.retry", notice) == repeat_receipt
                assert len(requests) == 3, requests
                # A text-only recovery retry adds a system safety policy while
                # preserving the conversation history and omitting tool declarations.
                retry_messages = requests[1]["messages"]
                def stable_history(messages):
                    preserved = []
                    for message in messages:
                        if message.get("role") == "system":
                            continue
                        normalized = dict(message)
                        content = normalized.get("content")
                        if normalized.get("role") == "user" and isinstance(content, str):
                            # Runtime reminders are refreshed for each model attempt.
                            normalized["content"] = content.split("\n<system-reminder>", 1)[0]
                        preserved.append(normalized)
                    return preserved
                assert stable_history(requests[0]["messages"]) == stable_history(retry_messages), (requests[0], requests[1])
                assert "本次是模型故障恢复后的文字重试" in json.dumps(requests[1], ensure_ascii=False), requests[1]
                assert not requests[1].get("tools"), requests[1].get("tools")
                assert not requests[2].get("tools"), requests[2].get("tools")
                assert not (workspace / "files" / "retry-must-not-write.txt").exists()
                activities = peer.request("session.history.page", {"sessionId": session})["toolActivities"]
                assert any(row["toolName"] == "write" and "故障恢复只生成文字" in row["result"] for row in activities), activities
                assert_retry_history(peer)
            session = "approval-fixture"
            requests.clear()
            turn = "approve-files"
            peer.request("chat.send", {
                "sessionId": session, "turnId": turn, "text": "Create the two test notes.",
                "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash",
                "permissionMode": "ask", "customTools": True,
            })
            seen = set()
            for approval_index in range(2):
                notice = peer.wait_for_notice("approval.request", turn)
                if approval_index == 0:
                    checkpoint = peer.wait_for_notice("chat.durableThrough", turn)
                    first_step = next(item["params"] for item in peer.notifications
                                      if item["method"] == "chat.stepCommitted" and item["params"].get("turnId") == turn)
                    assert checkpoint["sequence"] >= first_step["sequence"], (checkpoint, first_step)
                assert notice["tool"] == "write" and notice["approvalId"] not in seen, notice
                seen.add(notice["approvalId"])
                approve = "approved.txt" in notice["summary"]
                file = workspace / "files" / ("approved.txt" if approve else "denied.txt")
                assert not file.exists()
                decision = {**notice, "approved": approve}
                assert not peer.request("approval.respond", {**decision, "turnId": "stale"})["found"]
                assert peer.request("approval.respond", decision)["found"]
                assert not peer.request("approval.respond", decision)["found"]
            approval_done = peer.wait_for_notice("chat.done", turn)
            assert approval_done["status"] == "completed", approval_done
            live_approval_rows = [row for row in peer.notifications if row["params"].get("turnId") == turn]
            step = next(row["params"]["message"] for row in live_approval_rows
                        if row["method"] == "chat.stepCommitted" and row["params"]["message"])
            assert step["content"] == "I will write the notes.", step
            approval_history = peer.request("session.history.page", {"sessionId": session})
            call_ids = {row["id"] for row in approval_history["toolActivities"]}
            completed_audits = [audit for audit in approval_history["approvals"] if audit["outcome"] != "unknown"]
            assert len(completed_audits) == 2 and all(audit["toolActivityId"] in call_ids for audit in completed_audits)
            assert any(row["id"] == step["id"] for row in approval_history["messages"])
            for row in approval_history["toolActivities"]:
                assert step["sequence"] < row["callSequence"], (step, row)
                assert row["startedAt"] == row["timestamp"] and row["finishedAt"] >= row["startedAt"], row
            approval_reconcile = peer.request("session.history.reconcile", {
                "sessionId": session,
                "startSeq": approval_done["startSeq"],
                "endSeq": approval_done["nextSeq"],
                "cursor": approval_done["startSeq"],
            })
            assert len(approval_reconcile.get("toolActivities", [])) == len(approval_history["toolActivities"]), approval_reconcile
            assert len([a for a in approval_reconcile.get("approvals", []) if a["outcome"] != "unknown"]) == 2, approval_reconcile
            assert (workspace / "files" / "approved.txt").read_text() == "fixture"
            assert not (workspace / "files" / "denied.txt").exists()
            session = "steer-reconcile-fixture"
            requests.clear()
            turn = "steer-reconcile-turn"
            peer.request("chat.send", {
                "sessionId": session, "turnId": turn, "text": "Initial task.",
                "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash",
                "permissionMode": "ask", "customTools": True,
            })
            steer_approval = peer.wait_for_notice("approval.request", turn)
            steer_receipt = peer.request("chat.steer", {
                "sessionId": session, "turnId": turn,
                "requestId": "steer-reconcile-req-1", "text": "Steered follow-up!",
            })
            assert steer_receipt.get("steered") is True, steer_receipt
            assert peer.request("approval.respond", {**steer_approval, "approved": True})["found"]
            steer_done = peer.wait_for_notice("chat.done", turn)
            assert steer_done["status"] == "completed", steer_done
            steer_user_notices = [
                row["params"] for row in peer.notifications
                if row["method"] == "chat.userCommitted" and row["params"].get("turnId") == turn
            ]
            assert len(steer_user_notices) == 2, steer_user_notices
            assert not steer_user_notices[0].get("steered"), steer_user_notices[0]
            assert steer_user_notices[1].get("steered") is True, steer_user_notices[1]
            assert [row["content"] for row in steer_done.get("userMessages", [])] == ["Initial task.", "Steered follow-up!"], steer_done
            steer_reconcile = peer.request("session.history.reconcile", {
                "sessionId": session,
                "startSeq": steer_done["startSeq"],
                "endSeq": steer_done["nextSeq"],
                "cursor": steer_done["startSeq"],
            })
            assert len(steer_reconcile.get("toolActivities", [])) == 1, steer_reconcile
            assert len([a for a in steer_reconcile.get("approvals", []) if a["outcome"] != "unknown"]) == 1, steer_reconcile
            assert [row["content"] for row in steer_reconcile.get("messages", []) if row["role"] == "user"] == ["Initial task.", "Steered follow-up!"], steer_reconcile
            assert (workspace / "files" / "steer-approved.txt").read_text() == "fixture"
            session = "bounded-relay-fixture"
            turn = "bounded-relay-turn"
            peer.request("chat.send", {
                "sessionId": session, "turnId": turn, "text": "Generate a large local fixture.",
                "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash", "supportsTools": False,
            })
            final = peer.wait_for_notice("chat.done", turn)
            assert final["status"] == "completed" and final["historyTrimmed"], final.keys()
            frames = [row["params"] for row in peer.notifications
                      if row["method"] == "chat.delta" and row["params"].get("turnId") == turn]
            assert [f["deltaIndex"] for f in frames] == list(range(1, final["deltaThrough"] + 1))
            assert "".join(f["content"] for f in frames) == "流🌱" * 48_000
            span = {"startSeq": final["startSeq"], "endSeq": final["nextSeq"], "cursor": final["startSeq"]}
            page = peer.request("session.history.reconcile", {"sessionId": session, **span})
            assert (page["startSeq"], page["endSeq"], page["cursor"]) == tuple(span.values())
            recovered = next(row for row in page["messages"] if row["role"] == "assistant")
            assert recovered["id"] == final["assistantMessages"][0]["id"] and recovered["truncated"], recovered
            try:
                peer.request("session.history.reconcile", {"sessionId": session, **span, "cursor": final["nextSeq"]})
            except RuntimeError as error:
                assert "Invalid reconciliation range" in str(error)
            else:
                raise AssertionError("Invalid range cursor accepted")
            session = "paging-fixture"
            for index in range(12):
                turn = f"page-{index}"
                peer.request("chat.send", {
                    "sessionId": session, "turnId": turn, "text": f"Page message {index}",
                    "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash", "supportsTools": False,
                })
                assert peer.wait_for_notice("chat.done", turn)["status"] == "completed"
            latest = peer.request("session.history.page", {"sessionId": session})
            assert latest["hasMore"] and latest["messages"][-2]["content"] == "Page message 11"
            earlier = peer.request("session.history.page", {"sessionId": session, "beforeSeq": latest["nextBeforeSeq"]})
            sequences = [row["sequence"] for page in (earlier, latest) for row in page["messages"]]
            assert len(sequences) == 24 and sequences == sorted(set(sequences)), sequences
            session = "tool-status-fixture"
            used_activity_ids = set()
            for index in (1, 2):
                requests.clear()
                turn = f"display-native-tool-error-{index}"
                peer.fixture_tool_turn = turn
                peer.request("chat.send", {
                    "sessionId": session, "turnId": turn, "text": "Check the local test output.",
                    "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash", "customTools": True,
                })
                assert peer.wait_for_notice("chat.done", turn)["status"] == "completed"
                events = [n["params"] for n in peer.notifications if n["method"] == "dsh.tool.event"
                          and n["params"]["turnId"] == turn]
                assert [n["phase"] for n in events] == ["started", "failed", "started", "failed"], events
                pairs = [(events[0], events[1]), (events[2], events[3])]
                assert len({event["callId"] for event in events}) == 1, events
                rows = {row["id"]: row for row in peer.request("session.history.page", {"sessionId": session})["toolActivities"]}
                for step, (started, finished) in enumerate(pairs, 1):
                    assert started["activityId"] == finished["activityId"], events
                    identity = started["activityId"]
                    assert identity not in used_activity_ids, events
                    used_activity_ids.add(identity)
                    row = rows[identity]
                    assert row["phase"] == "failed" and row["callSequence"] == started["callSequence"], row
                    assert f"local fixture {step}" in row["result"], row
                    detail = peer.request("session.history.tool", {"sessionId": session, "sequence": row["callSequence"]})
                    assert detail["id"] == identity and detail["callSequence"] == row["callSequence"], detail
                    assert detail["phase"] == "failed" and f"local fixture {step}" in detail["result"], detail
                # Page ends between the two executions: the right-hand, later reuse cannot steal the first result.
                older = peer.request("session.history.page", {
                    "sessionId": session, "beforeSeq": pairs[0][1]["sequence"],
                })
                paged = next(row for row in older["toolActivities"] if row["id"] == pairs[0][0]["activityId"])
                assert paged["phase"] == "failed" and "local fixture 1" in paged["result"], paged

            before = peer.request("session.history.page", {"sessionId": session})["toolActivities"]
            removed = before[-1]
            ack = peer.request("session.truncateFromSeq", {"sessionId": session, "sequence": removed["callSequence"]})
            assert ack["truncated"] and ack["effectiveFromSeq"] <= removed["callSequence"], ack
            after = peer.request("session.history.page", {"sessionId": session})["toolActivities"]
            assert {r["id"] for r in after} == {r["id"] for r in before if r["callSequence"] < ack["effectiveFromSeq"]}, after

            session = "long-tool-fixture"
            turn = "long-tool-history"
            requests.clear()
            peer.request("chat.send", {
                "sessionId": session, "turnId": turn, "text": "Review local fixture records.",
                "apiBaseURL": peer.fixture_endpoint, "model": "deepseek-flash", "customTools": True,
            })
            assert peer.wait_for_notice("chat.done", turn)["status"] == "completed"
            tools = peer.request("session.history.page", {"sessionId": session})["toolActivities"]
            assert len(tools) == 55 and len({row["id"] for row in tools}) == 55, len(tools)
            for row in (tools[0], tools[-1]):
                detail = peer.request("session.history.tool", {"sessionId": session, "sequence": row["callSequence"]})
                assert detail["id"] == row["id"] and detail["phase"] == row["phase"], detail
        finally:
            peer.fixture_endpoint = None
            peer.fixture_tool_turn = None
            server.shutdown()
            thread.join()


def assert_retry_history(peer):
    rows = peer.request("session.history.page", {"sessionId": "retry-fixture"})["messages"]
    assert [(row["role"], row["content"]) for row in rows] == [
        ("user", "Write a greeting."), ("assistant", "Partial."), ("assistant", "Recovered.")
    ], rows
    assert rows[1]["incomplete"] and not rows[2]["incomplete"], rows
    assert rows[1]["retried"] and not rows[2].get("retried"), rows
    assert rows[1]["sequence"] < rows[2]["sequence"], rows


def check_backup_roundtrip(peer):
    phrase = " local smoke passphrase "
    selected = {"destination": "files", "encrypted": True, "sessionIds": ["smoke"]}
    assert peer.request("backup.create", {**selected, "passphrase": " "})["reason"] == "passphraseRequired"
    denied = peer.request("backup.create", {**selected, "sessionIds": ["private_vault"], "passphrase": phrase})
    assert denied.get("ok") is False, denied
    before = peer.request("backup.history")["history"]
    result = peer.request("backup.create", {**selected, "passphrase": phrase})
    assert result["ok"] and result["record"]["encrypted"] and not result["record"]["verifiedSaved"], result
    bundle = result["bundleJSON"]
    assert "Durable DSH turn 0" not in bundle and phrase not in bundle
    assert before == peer.request("backup.history")["history"]
    assert peer.request("backup.export.confirm", {"id": result["record"]["id"]})["ok"]
    assert peer.request("backup.history")["history"][0]["verifiedSaved"]
    wrong = peer.request("backup.inspect", {"bundleJSON": bundle, "passphrase": "wrong"})
    assert wrong["reason"] == "invalidOrPassphrase", wrong
    preview = peer.request("backup.inspect", {"bundleJSON": bundle, "passphrase": phrase})
    assert set(preview) == {"ok", "token", "encrypted", "sessionCount", "messageCount"}, preview
    assert preview["sessionCount"] == 1 and preview["messageCount"] == 2, preview
    assert peer.request("backup.recovered.list")["archives"] == []
    imported = peer.request("backup.restore", {"token": preview["token"]})
    assert imported["ok"] and not imported["duplicate"], imported
    expired = peer.request("backup.restore", {"token": preview["token"]})
    assert expired["reason"] == "previewExpired", expired
    again = peer.request("backup.inspect", {"bundleJSON": bundle, "passphrase": phrase})
    assert peer.request("backup.restore", {"token": again["token"]})["duplicate"]
    assert_recovered_archive(peer)


def assert_recovered_archive(peer):
    archives = peer.request("backup.recovered.list")["archives"]
    assert len(archives) == 1 and archives[0]["messageCount"] == 2, archives
    rows = peer.request("backup.recovered.read", {"id": archives[0]["id"]})["messages"]
    assert [row["text"] for row in rows] == ["Durable DSH turn 0", "Durable DSH turn 1"], rows


def main():
    node = shutil.which("node")
    if not node or not ENTRY.is_file():
        raise SystemExit("Stage DSHRuntime and install Node.js before running the runtime smoke probe")
    node_version = subprocess.check_output([node, "--version"], text=True).strip()
    if node_version != "v24.22.3":
        raise SystemExit(f"Expected host Node v24.22.3 for the pinned smoke environment; found {node_version}")

    with tempfile.TemporaryDirectory(prefix="dsbot-dsh-smoke-") as temporary:
        workspace = Path(temporary) / "dsh-home"
        workspace.mkdir()
        database = workspace / "sessions.sqlite"
        peer, process = start_runtime(node, workspace, database)
        try:
            peer.start()
            info = peer.request("agent.info")
            if (info.get("engine"), info.get("dshVersion"), info.get("nodeVersion")) != (
                "node+dsh", "0.2.3-alpha.2", "24.22.3",
            ):
                raise AssertionError(f"Unexpected runtime identity: {info}")
            health = peer.request("runtime.health")
            assert health["heapLimitMB"] >= 384, health
            plugins = set(info.get("plugins", []))
            if not {"dsh-agent", "dsh-agent-loop", "dsh-session", "dsh-llm",
                    "dsbot-ios-sqlite-session-persistence"}.issubset(plugins):
                raise AssertionError(f"The runtime did not mount the required DSH core: {sorted(plugins)}")

            for index, api_base in enumerate(("https://api.deepseek.com", "https://gateway.example/v1")):
                turn_id = f"smoke-{index}"
                result = peer.request("chat.send", {
                    "sessionId": "smoke", "turnId": turn_id,
                    "model": "deepseek-flash" if index == 0 else "deepseek-flash-thinking",
                    "apiBaseURL": api_base, "systemPrompt": "", "text": f"Durable DSH turn {index}",
                    "legacyHistory": [], "customTools": False, "isGroup": False,
                })
                if result.get("engine") != "node+dsh" or result.get("status") != "accepted":
                    raise AssertionError(f"DSH rejected the smoke turn: {result}")
                done = peer.wait_for_chat_done()
                if done.get("status") != "error" or "no API key" not in done.get("error", ""):
                    raise AssertionError(f"Expected a surfaced missing-key error, got {done}")

            if "https://api.deepseek.com" not in peer.credentials or "https://gateway.example/v1" not in peer.credentials:
                raise AssertionError(f"Keychain bridge did not follow the selected endpoint: {peer.credentials}")
            check_model_retry(peer, workspace)
            check_idle_memory_shedding(peer)
            check_plugin_restart(peer, workspace)
            check_image_config_application(peer)
            inventory_session_id = "inventory-fresh-session"
            inventory = peer.request("session.tools.inventory", {"sessionId": inventory_session_id})
            assert inventory["sessionId"] == inventory_session_id and inventory["tools"] == [], inventory
            check_clear_confirmation_scope(peer)
            check_preparation_abort(peer, workspace)
            check_worker_exit_recovery(peer, workspace)
            peer.request("session.private.update", {"botIds": ["private_vault"]})
            check_backup_roundtrip(peer)
            peer.request("agent.suspend")
            before = peer.request("session.history", {"sessionId": "smoke"})
            contents = [item["content"] for item in before.get("messages", [])]
            if contents != ["Durable DSH turn 0", "Durable DSH turn 1"]:
                raise AssertionError(f"Unexpected SQLite session history: {contents}")
        finally:
            stop_runtime(peer, process)

        # A second Node process must reconstruct the same upstream DSH session.
        peer, process = start_runtime(node, workspace, database)
        try:
            peer.start()
            assert_retry_history(peer)
            recovered = peer.request("session.history", {"sessionId": "smoke"})
            contents = [item["content"] for item in recovered.get("messages", [])]
            if contents != ["Durable DSH turn 0", "Durable DSH turn 1"]:
                raise AssertionError(f"DSH session did not survive runtime restart: {contents}")
            assert_recovered_archive(peer)
            print("DSH IPC: approvals, retry, routing, worker recovery, tool history, truncation and encrypted backup archive passed")
        finally:
            stop_runtime(peer, process)


if __name__ == "__main__":
    main()
