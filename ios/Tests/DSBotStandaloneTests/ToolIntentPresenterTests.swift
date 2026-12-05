import XCTest
@testable import DSBotStandalone

final class ToolIntentPresenterTests: XCTestCase {
    func testIntentSynthesisForReadEditAndPythonTools() {
        let read = DSHToolActivity(
            id: "r1", callId: "c1", sessionId: "s1", turnId: "t1",
            toolName: "workspace_read", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\",\"offset\":1,\"limit\":1000}",
            result: "a\nb\nc", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 1, durationMs: 120
        )
        let readPres = ToolIntentPresenter.present(read)
        XCTAssertTrue(readPres.title.contains("migu_live.py"))
        XCTAssertTrue(readPres.title.contains("L1–1000"))
        XCTAssertEqual(readPres.targetPill, "migu_live.py")
        XCTAssertEqual(readPres.outcomeSummary, "3 行 · 120ms")

        let edit = DSHToolActivity(
            id: "e1", callId: "c2", sessionId: "s1", turnId: "t1",
            toolName: "workspace_edit", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\",\"old_string\":\"def _build_danmaku_context(purl):\\n    return purl\",\"new_string\":\"def _build_danmaku_context(purl):\\n    return purl.split('#')[0]\"}",
            result: "ok", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 2, durationMs: 45
        )
        let editPres = ToolIntentPresenter.present(edit)
        XCTAssertTrue(editPres.title.contains("_build_danmaku_context"))
        XCTAssertEqual(editPres.targetPill, "migu_live.py")

        let py = DSHToolActivity(
            id: "p1", callId: "c3", sessionId: "s1", turnId: "t1",
            toolName: "python_exec", phase: "completed",
            arguments: "{\"code\":\"import ast\\nassert True\"}",
            result: "ok", fileSummary: nil,
            timestamp: .distantPast, sequence: 3, durationMs: 400
        )
        let pyPres = ToolIntentPresenter.present(py)
        XCTAssertTrue(pyPres.title.contains("自检"))
        XCTAssertEqual(pyPres.outcomeSummary, "通过 · 400ms")
    }

    func testPurposeIsDecodedAndCacheTracksResultChanges() {
        var activity = DSHToolActivity(
            id: "purpose", callId: "purpose-call", sessionId: "s1", turnId: "t1",
            toolName: "python_exec", phase: "started",
            arguments: #"{"purpose":"检查 \"migu.py\" 的路径拼接","code":"assert True"}"#,
            result: "", timestamp: .distantPast
        )
        XCTAssertTrue(ToolIntentPresenter.present(activity).title.contains("migu.py"))
        XCTAssertTrue(ToolIntentPresenter.present(activity).title.contains("路径拼接"))
        activity.phase = "failed"
        activity.result = "Error: path mismatch"
        XCTAssertEqual(ToolIntentPresenter.present(activity).errorSnippet, "Error: path mismatch")
        activity.result = "Error: another failure"
        XCTAssertEqual(ToolIntentPresenter.present(activity).errorSnippet, "Error: another failure")
        ToolIntentPresenter.clearCache()
        XCTAssertEqual(ToolIntentPresenter.present(activity).errorSnippet, "Error: another failure")
    }

    func testLongReadOutcomeUsesBoundedPreview() {
        let activity = DSHToolActivity(
            id: "long-read", callId: "long-read-call", sessionId: "s1", turnId: "t1",
            toolName: "read", phase: "completed", arguments: "{}",
            result: String(repeating: "line\n", count: 100_000), timestamp: .distantPast
        )
        XCTAssertTrue(ToolIntentPresenter.present(activity).outcomeSummary?.hasPrefix("预览 ") == true)
    }

    @MainActor
    func testRequestUsageMapsRuntimeSessionToVisibleTopicAndRejectsUnknownTopics() {
        let host = LocalAgentHost()
        host.bots = [BotProfile(id: "main", name: "Test", roleLabel: "Test")]
        host.recordRequestUsageMetrics(["sessionId": "ios:main", "inputTokens": 1234, "model": "model-a"])
        XCTAssertEqual(host.telemetryBySession["main"]?.latestRequestInputTokens, 1234)
        XCTAssertNil(host.telemetryBySession["ios:main"])
        host.recordRequestUsageMetrics(["sessionId": "unknown-bot", "inputTokens": 999])
        XCTAssertNil(host.telemetryBySession["unknown-bot"])
        host.recordRequestUsageMetrics(["sessionId": "main", "inputTokens": -1])
        XCTAssertEqual(host.telemetryBySession["main"]?.latestRequestInputTokens, 1234)
    }

    func testPTCIntentUsesExplicitCodeCommentWithoutInventingSuccess() {
        let activity = DSHToolActivity(
            id: "ptc-purpose", callId: "ptc-call", sessionId: "s1", turnId: "t1",
            toolName: "run_code", phase: "started",
            arguments: ##"{"code":"# purpose: 检查 migu.py 的 URL 拼接\nprint(1)"}"##,
            result: "", timestamp: .distantPast
        )
        XCTAssertEqual(ToolIntentPresenter.present(activity).title, "正在检查 migu.py 的 URL 拼接")
        XCTAssertNil(ToolIntentPresenter.present(activity).outcomeSummary)
    }

    func testOversizedPayloadRemainsStrictlyBounded() {
        let huge = "{\"path\":\"files/big.py\",\"data\":\"" + String(repeating: "x", count: 100_000) + "\"}"
        let activity = DSHToolActivity(
            id: "huge-1", callId: "c-huge", sessionId: "s1", turnId: "t1",
            toolName: "workspace_edit", phase: "completed",
            arguments: huge, result: "ok", fileSummary: "files/big.py",
            timestamp: .distantPast, sequence: 1, durationMs: 50
        )
        let pres = ToolIntentPresenter.present(activity)
        XCTAssertEqual(pres.targetPill, "big.py")
        // Micro-diff must return nil for > 8 KiB payloads without parsing
        XCTAssertNil(ToolIntentPresenter.microDiff(for: activity))
    }

    func testMicroDiffParsesBoundedEditPayload() {
        let edit = DSHToolActivity(
            id: "d1", callId: "c1", sessionId: "s1", turnId: "t1",
            toolName: "workspace_edit", phase: "completed",
            arguments: "{\"old_string\":\"return purl\",\"new_string\":\"return purl.split('#')[0]\"}",
            result: "ok", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 1, durationMs: 20
        )
        let diff = ToolIntentPresenter.microDiff(for: edit)
        XCTAssertNotNil(diff)
        XCTAssertEqual(diff?.addedCount, 1)
        XCTAssertEqual(diff?.removedCount, 1)
        XCTAssertEqual(diff?.fileLabel, "migu_live.py")
    }

    func testClusterAggregatesOnlyConsecutiveSucceededSameFileReads() {
        let r1 = DSHToolActivity(
            id: "r1", callId: "c1", sessionId: "s1", turnId: "t1",
            toolName: "workspace_read", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\"}", result: "a",
            fileSummary: "files/migu_live.py", timestamp: .distantPast, sequence: 1, durationMs: 40
        )
        let r2 = DSHToolActivity(
            id: "r2", callId: "c2", sessionId: "s1", turnId: "t1",
            toolName: "workspace_read", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\"}", result: "b",
            fileSummary: "files/migu_live.py", timestamp: .distantPast, sequence: 2, durationMs: 60
        )
        let failedRead = DSHToolActivity(
            id: "r3", callId: "c3", sessionId: "s1", turnId: "t1",
            toolName: "workspace_read", phase: "failed",
            arguments: "{\"path\":\"files/migu_live.py\"}", result: "Permission denied",
            fileSummary: "files/migu_live.py", timestamp: .distantPast, sequence: 3, durationMs: 10
        )
        let clusters = ToolIntentPresenter.cluster([r1, r2, failedRead])
        XCTAssertEqual(clusters.count, 2)
        XCTAssertTrue(clusters[0].isAggregatedSameFileRead)
        XCTAssertEqual(clusters[0].activities.count, 2)
        XCTAssertEqual(clusters[0].totalDurationMs, 100)
        XCTAssertFalse(clusters[1].isAggregatedSameFileRead)
    }

    func testCleanedThinkingTailAndShortModelName() {
        let raw = "### Step 29\n**Note:** restrict redirect targets in `HttpPool` for segment fetches."
        let cleaned = ToolIntentPresenter.cleanedThinkingTail(raw, maxChars: 120)
        XCTAssertFalse(cleaned.contains("**"))
        XCTAssertFalse(cleaned.contains("`"))
        XCTAssertFalse(cleaned.contains("###"))

        XCTAssertEqual(ToolIntentPresenter.shortModelName("deepseek-chat"), "DeepSeek V3")
        XCTAssertEqual(ToolIntentPresenter.shortModelName("deepseek-reasoner"), "DeepSeek R1")
    }
}
