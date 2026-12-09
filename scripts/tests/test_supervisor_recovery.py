import json
import socket
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]


class SupervisorRecoveryTests(unittest.TestCase):
    def test_safe_mode_and_retry_after_failed_recovery(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("ios-supervisor.mjs", "ipc-protocol.mjs"):
                (root / name).write_bytes((ROOT / "kernel/runtime" / name).read_bytes())
            (root / "dsh-ios-entry.mjs").write_text("""
import { existsSync } from 'node:fs'
import { parentPort, workerData } from 'node:worker_threads'
import { FrameDecoder, encodeFrame } from './ipc-protocol.mjs'
if (existsSync('fail-boot')) throw new Error('fixture boot failure')
const token = process.argv.find(arg => arg.startsWith('--private-session-ids='))?.split('=')[1]
const privateBotIds = token ? JSON.parse(Buffer.from(token, 'base64url').toString()) : []
parentPort.postMessage({ data: encodeFrame({ jsonrpc: '2.0', method: 'runtime.ready', params: { safeMode: workerData.safeMode, privateBotIds } }) })
parentPort.postMessage({ data: encodeFrame({ jsonrpc: '2.0', id: 100, method: 'native.python.package.begin', params: {} }) })
const decoder = new FrameDecoder()
parentPort.on('message', ({ stop, data }) => {
  if (stop) return parentPort.close()
  for (const message of decoder.push(data)) {
    if (message.method === 'session.private.update') {
      parentPort.postMessage({ data: encodeFrame({ jsonrpc: '2.0', id: message.id, result: { updated: message.params.botIds.length } }) })
    }
  }
})
""")
            parent, child = socket.socketpair()
            parent.settimeout(8)
            process = subprocess.Popen(
                ["node", str(root / "ios-supervisor.mjs"), f"--workspace={root}", f"--ipc-fd={child.fileno()}"],
                pass_fds=(child.fileno(),), stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
            )
            child.close()
            buffer = bytearray()

            def receive():
                while len(buffer) < 4 or len(buffer) < 4 + struct.unpack(">I", buffer[:4])[0]:
                    chunk = parent.recv(65536)
                    if not chunk:
                        raise EOFError("supervisor closed")
                    buffer.extend(chunk)
                length = struct.unpack(">I", buffer[:4])[0]
                result = json.loads(buffer[4:4 + length])
                del buffer[:4 + length]
                return result

            retired_workers = []

            ready_private_ids = []

            def request(identifier, method, params):
                message = {"jsonrpc": "2.0", "id": identifier, "method": method, "params": params}
                payload = json.dumps(message).encode()
                parent.sendall(struct.pack(">I", len(payload)) + payload)
                while True:
                    reply = receive()
                    if reply.get("method") == "runtime.ready":
                        ready_private_ids.append(reply["params"]["privateBotIds"])
                    if reply.get("method") == "runtime.workerExited":
                        retired_workers.append(reply["params"]["workerID"])
                    if reply.get("id") == identifier and "method" not in reply:
                        return reply

            try:
                self.assertFalse(receive()["params"]["safeMode"])
                begin = receive()
                self.assertEqual(begin["method"], "native.python.package.begin")
                self.assertEqual(request(10, "session.private.update", {"botIds": ["became_private"]})["result"]["updated"], 1)
                self.assertTrue(request(1, "runtime.restart", {"safeMode": True})["result"]["safeMode"])
                self.assertEqual(ready_private_ids[-1], ["became_private"])
                self.assertEqual(retired_workers, [begin["params"]["workerID"]])
                self.assertFalse(request(2, "runtime.restart", {"safeMode": False, "privateBotIds": ["latest_private"]})["result"]["safeMode"])
                self.assertEqual(ready_private_ids[-1], ["latest_private"])
                self.assertEqual(len(set(retired_workers)), 2)
                (root / "fail-boot").touch()
                self.assertIn("error", request(3, "runtime.restart", {"safeMode": False}))
                self.assertEqual(receive()["method"], "runtime.failed")
                (root / "fail-boot").unlink()
                self.assertTrue(request(4, "runtime.restart", {"safeMode": True})["result"]["safeMode"])
            finally:
                parent.close()
                process.wait(timeout=8)
                if process.stderr:
                    process.stderr.close()
