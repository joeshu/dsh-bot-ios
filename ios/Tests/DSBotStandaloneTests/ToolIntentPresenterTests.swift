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
        XCTAssertEqual(editPres.outcomeSummary, "45ms")
        XCTAssertEqual(ToolIntentPresenter.editDiffCounts(for: edit)?.added, 2)
        XCTAssertEqual(ToolIntentPresenter.editDiffCounts(for: edit)?.removed, 2)
        XCTAssertEqual(ToolIntentPresenter.localizedToolBadge(for: "apply_patch").label, "修改")

        let py = DSHToolActivity(
            id: "p1", callId: "c3", sessionId: "s1", turnId: "t1",
            toolName: "python_exec", phase: "completed",
            arguments: "{\"code\":\"import ast\\nassert True\"}",
            result: "ok", fileSummary: nil,
            timestamp: .distantPast, sequence: 3, durationMs: 400
        )
        let pyPres = ToolIntentPresenter.present(py)
        XCTAssertEqual(pyPres.title, "运行 Python 脚本")
        XCTAssertEqual(pyPres.outcomeSummary, "400ms")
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
        XCTAssertEqual(ToolIntentPresenter.present(activity).title, "检查 migu.py 的 URL 拼接")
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

        let patch = DSHToolActivity(
            id: "d2", callId: "c2", sessionId: "s1", turnId: "t1",
            toolName: "apply_patch", phase: "completed",
            arguments: #"{"patch_text":"*** Begin Patch\n*** Update File: files/migu_live.py\n@@\n-old_line\n+new_line_1\n+new_line_2\n*** End Patch"}"#,
            result: "ok", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 2, durationMs: 30
        )
        let patchPres = ToolIntentPresenter.present(patch)
        XCTAssertEqual(patchPres.addedLines, 2)
        XCTAssertEqual(patchPres.removedLines, 1)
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
    func testIndependentIntentSurvivesCompactedArgumentsAndTracksCacheChanges() {
        var activity = DSHToolActivity(
            id: "metadata", callId: "c", sessionId: "s", turnId: "t",
            toolName: "read", phase: "completed", arguments: "{truncated",
            result: "ok", fileSummary: "files/migu.py", timestamp: .distantPast,
            intent: DSHToolIntent(summary: "定位分片请求丢失鉴权头的位置", source: "argument")
        )
        let presentation = ToolIntentPresenter.present(activity)
        XCTAssertEqual(presentation.title, "定位分片请求丢失鉴权头的位置")
        XCTAssertEqual(presentation.purposeSource, "argument")
        XCTAssertTrue(presentation.operation.contains("migu.py"))
        activity.intent = DSHToolIntent(summary: "检查重试分支的鉴权传递", source: "argument")
        XCTAssertEqual(ToolIntentPresenter.present(activity).title, "检查重试分支的鉴权传递")
    }

    func testNestedContentCannotBecomeAnIntentAndTerminalRetainsActualCommand() {
        let nested = DSHToolActivity(
            id: "nested", callId: "c", sessionId: "s", turnId: "t",
            toolName: "write", phase: "completed",
            arguments: #"{"path":"a.json","payload":{"purpose":"这是文档内容"}}"#,
            result: "ok", timestamp: .distantPast
        )
        XCTAssertNil(ToolIntentPresenter.present(nested).purpose)
        let terminal = DSHToolActivity(
            id: "terminal", callId: "c2", sessionId: "s", turnId: "t",
            toolName: "terminal_exec", phase: "completed",
            arguments: #"{"purpose":"检查播放地址的语法","command":"python -m py_compile migu.py"}"#,
            result: "ok", timestamp: .distantPast
        )
        let presentation = ToolIntentPresenter.present(terminal)
        XCTAssertEqual(presentation.title, "检查播放地址的语法")
        XCTAssertTrue(presentation.operation.contains("py_compile"))
    }

    func testDifferentPurposeOrParentDoesNotMergeConsecutiveReads() {
        let first = DSHToolActivity(
            id: "first", callId: "c1", sessionId: "s", turnId: "t",
            toolName: "read", phase: "completed", arguments: "{}", result: "ok",
            fileSummary: "files/a.py", timestamp: .distantPast,
            intent: DSHToolIntent(summary: "检查鉴权传递", source: "argument"), parentCallId: "parent-a"
        )
        var second = first
        second.intent = DSHToolIntent(summary: "检查错误处理", source: "argument")
        XCTAssertEqual(ToolIntentPresenter.cluster([first, second]).count, 2)
        second.intent = first.intent
        second.parentCallId = "parent-b"
        XCTAssertEqual(ToolIntentPresenter.cluster([first, second]).count, 2)
    }

    func testIntentDecoderRejectsUnknownVersionsAndSources() {
        XCTAssertNil(DSHToolIntent.decode(["version": 2, "summary": "检查配置", "source": "argument"]))
        XCTAssertNil(DSHToolIntent.decode(["version": 1, "summary": "检查配置", "source": "inferred"]))
        XCTAssertEqual(DSHToolIntent.decode(["version": 1, "summary": "检查配置", "source": "argument"])?.summary, "检查配置")
    }

    func testActionOnlyFileLabelsDoNotBecomeTaskPurposes() {
        for purpose in ["读取 migu.py", "读取并分析 migu.py", "Read the file migu.py", "运行 Python 脚本"] {
            let arguments = String(data: try! JSONSerialization.data(withJSONObject: ["purpose": purpose, "path": "migu.py"]), encoding: .utf8)!
            let activity = DSHToolActivity(id: UUID().uuidString, callId: "c", sessionId: "s", turnId: "t",
                                           toolName: "read", phase: "completed", arguments: arguments,
                                           result: "ok", timestamp: .distantPast)
            XCTAssertNil(ToolIntentPresenter.present(activity).purpose, purpose)
        }
    }

    func testMixedToolGroupDoesNotUseTheFirstTaskAsItsSharedPurpose() {
        let first = DSHToolActivity(id: "first", callId: "c1", sessionId: "s", turnId: "t",
                                   toolName: "read", phase: "completed", arguments: "{}", result: "ok",
                                   timestamp: .distantPast, intent: DSHToolIntent(summary: "定位鉴权头丢失位置", source: "argument"))
        var second = first
        second.intent = DSHToolIntent(summary: "检查重试条件", source: "argument")
        XCTAssertEqual(ToolIntentPresenter.groupSummary([first, second]), "2 项工具操作 · 展开查看各步用途")
        second.intent = first.intent
        XCTAssertEqual(ToolIntentPresenter.groupSummary([first, second]), "定位鉴权头丢失位置 · 2 步")
    }

    func testPresentationRevisionInvalidatesOnMutationButDoesNotChangeActivityEquality() {
        let first = DSHToolActivity(id: "revision", callId: "c", sessionId: "s", turnId: "t",
                                   toolName: "read", phase: "completed", arguments: "{}", result: "ok",
                                   fileSummary: "a.py", timestamp: .distantPast)
        var changed = first
        let revision = changed.presentationRevision
        _ = ToolIntentPresenter.present(changed)
        _ = ToolIntentPresenter.present(changed)
        XCTAssertEqual(changed.presentationRevision, revision)
        changed.fileSummary = "b.py"
        XCTAssertNotEqual(changed.presentationRevision, revision)
        XCTAssertEqual(ToolIntentPresenter.present(changed).targetPill, "b.py")
        changed.fileSummary = "a.py"
        XCTAssertEqual(first, changed, "cache revision must not trigger transcript changes for equal durable records")
    }

    func testParentTaskMetadataAndDiagnosticsRemainAvailableWithoutTaskTextInCounters() {
        let parent = DSHToolParent.decode(["activityId": "dsh-tool-12", "summary": "定位鉴权头丢失位置"])
        XCTAssertEqual(parent?.activityId, "dsh-tool-12")
        XCTAssertEqual(parent?.summary, "定位鉴权头丢失位置")
        XCTAssertNil(DSHToolParent.decode(["activityId": "unknown", "summary": "text"]))
        let stats = ToolIntentDiagnosticSummary.decode(["total": 4, "supplied": 2, "missing": 1,
                                                       "generic": 1, "averageParseMs": 0.5, "maxParseMs": 1.0])
        XCTAssertEqual(stats?.total, 4)
        XCTAssertEqual(stats?.averageParseMs, 0.5)
    }

    func testDiagnosticCountsDecodeIntegralJSONNumbersAndRejectFractionalCounts() throws {
        let data = Data(#"{"total":4.0,"supplied":2,"missing":1,"averageParseMs":0.5}"#.utf8)
        let json = try JSONSerialization.jsonObject(with: data)
        XCTAssertEqual(ToolIntentDiagnosticSummary.decode(json)?.total, 4)
        XCTAssertEqual(ToolIntentDiagnosticSummary.decode(json)?.supplied, 2)
        XCTAssertEqual(ToolIntentDiagnosticSummary.decode(json)?.averageParseMs, 0.5)
        XCTAssertNil(ToolIntentDiagnosticSummary.decode(["total": 4.5]))
        XCTAssertNil(ToolIntentDiagnosticSummary.decode(["total": Double.infinity]))
    }

}

final class ConversationReceiptTests: XCTestCase {
    private func item(_ id: String, turn: String = "t", name: String = "terminal_exec",
                      duration: Int? = 500) -> DSHToolActivity {
        DSHToolActivity(id: id, callId: id, sessionId: "s", turnId: turn,
                        toolName: name, phase: "completed", arguments: #"{"command":"git status"}"#,
                        result: "", timestamp: .distantPast, durationMs: duration)
    }

    func testIntentAndCumulativeTiming() {
        let first = item("a")
        let second = item("b")
        XCTAssertEqual(ToolIntentPresenter.present(first).title, "检查 Git 工作区状态")
        XCTAssertTrue(ToolIntentPresenter.present(first).operation.contains("git status"))
        XCTAssertEqual(ToolIntentPresenter.receiptTitle([first, second]), "检查 Git 工作区状态 · 2 次")
        XCTAssertNil(ToolIntentPresenter.receiptDuration([first]))
        XCTAssertEqual(ToolIntentPresenter.receiptDuration([first, second]), "累计 1.0s")
        XCTAssertNil(ToolIntentPresenter.receiptDuration([first, item("c", duration: nil)]))
        XCTAssertEqual(ToolIntentPresenter.receiptDuration([item("d", duration: 92_000)]), "1m 32s")
        var mixed = first
        mixed.arguments = #"{"command":"git status && pwd"}"#
        XCTAssertNotEqual(ToolIntentPresenter.present(mixed).title, ToolIntentPresenter.present(first).title)
    }

    func testGroupsHaveStableAnchorsAndRespectParentPurposeAndTurn() {
        let a = item("a")
        let b = item("b")
        var child = item("c")
        child.parentCallId = "parent"
        var named = item("d")
        named.intent = DSHToolIntent(summary: "检查依赖", source: "argument")
        var other = item("e")
        other.intent = DSHToolIntent(summary: "生成报告", source: "argument")
        let groups = ChatTranscriptProjection.groupReceipts([a, b, child, named, other, item("f", turn: "next")])
        XCTAssertEqual(groups.map(\.id), ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(groups.flatMap(\.items).map(\.id), ["a", "b", "c", "d", "e", "f"])
        XCTAssertFalse(ChatTranscriptProjection.canGroup(a, item("g", turn: "next")))
        XCTAssertFalse(ChatTranscriptProjection.canGroup(a, item("h", name: "workspace_read")))
        XCTAssertEqual(ChatTranscriptProjection.groupReceipts([a, b, item("i")]).count, 1)
    }

    func testPreviewKeepsExitCodeAndSkipsEmptyPrompts() {
        let source = "[exit 127]\nnoise\n\ndsbot:/workspace# > >\npython: not found\n"
        XCTAssertEqual(ChatOutputPreview.render(source, complete: true, lineLimit: 2), "[exit 127]\npython: not found")
    }

    func testOutputPreviewIsBoundedAndUsesResultStreams() {
        let json = #"{"stdout":"one\ntwo","stderr":"three"}"#
        XCTAssertEqual(ChatOutputPreview.render(json, complete: true, lineLimit: 2), "two\nthree")
        let source = String(repeating: "中文\n", count: 3000) + "\u{1B}[31mfinal\u{1B}[0m"
        XCTAssertEqual(ChatOutputPreview.render(source, complete: false, lineLimit: 2), "中文\nfinal")
        XCTAssertEqual(ChatOutputPreview.render("done\n", complete: false, lineLimit: 1), "done")
    }

    func testWrappedPythonFailureShowsMissingModule() {
        var receipt = item("a", name: "python_exec")
        receipt.phase = "failed"
        receipt.result = "Tool failed: IPC error (-32000): Traceback (most recent call last):\nModuleNotFoundError: No module named 'tabulate'"
        let snippet = ToolIntentPresenter.present(receipt).errorSnippet
        XCTAssertEqual(snippet, "Python 缺少模块 tabulate，请检查当前环境中的依赖。")
    }
}
