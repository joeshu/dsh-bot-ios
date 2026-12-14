import XCTest
import SwiftUI
import UIKit
@testable import DSBotStandalone

/// Native layout evidence uses synthetic content and no model/network requests.
final class ChatLayoutSnapshotsTests: XCTestCase {
    @MainActor
    private func capture(_ content: AnyView, name: String, width: CGFloat,
                         appearance: ColorScheme, typeSize: DynamicTypeSize) async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            XCTFail("A window scene is required for native layout capture")
            return
        }
        let previous = scene.windows.first(where: \.isKeyWindow)
        let root = content
            .environment(\.colorScheme, appearance)
            .environment(\.dynamicTypeSize, typeSize)
            .environment(\.horizontalSizeClass, width >= 900 ? .regular : .compact)
        let controller = UIHostingController(rootView: root)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = appearance == .dark ? .dark : .light
        window.rootViewController = controller
        window.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        window.makeKeyAndVisible()
        var tornDown = false
        func teardownWindow() {
            guard !tornDown else { return }
            tornDown = true
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        defer { teardownWindow() }
        controller.view.frame = window.bounds
        try await Task.sleep(nanoseconds: 150_000_000)
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let fit = controller.sizeThatFits(in: CGSize(width: width, height: 10_000))
        XCTAssertTrue(fit.width.isFinite && fit.height.isFinite)
        XCTAssertLessThanOrEqual(fit.width, width + 1, name)
        let image = UIGraphicsImageRenderer(bounds: controller.view.bounds).image { _ in
            XCTAssertTrue(controller.view.drawHierarchy(in: controller.view.bounds, afterScreenUpdates: true), name)
        }
        XCTAssertGreaterThan(image.size.height, 44)
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        teardownWindow()
        await Task.yield()
    }

    @MainActor
    func testChronologicalComponentsAtSmallWidthAndAccessibilitySizes() async throws {
        let tool = DSHToolActivity(id: "layout-process-tool", callId: "call-process", sessionId: "layout", turnId: "turn-live",
            toolName: "workspace_read", phase: "completed", arguments: "{\"path\":\"files/需求与验收标准.md\"}",
            result: "## 验收条件\n- 思考、工具与回复按时间顺序显示\n- 工具结果保留在原步骤", fileSummary: "files/需求与验收标准.md", timestamp: .distantPast, sequence: 2,
            durationMs: 125)
        let olderTool = DSHToolActivity(id: "layout-compact-tool", callId: "call-older", sessionId: "layout", turnId: "turn-older",
            toolName: "workspace_list", phase: "completed", arguments: "{\"path\":\"files/\"}",
            result: "3 files", timestamp: .distantPast, sequence: 1, durationMs: 42)
        for appearance in [ColorScheme.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let suffix = "\(appearance == .dark ? "dark" : "light")-\(size == .accessibility5 ? "AX5" : "standard")"
                let content = AnyView(ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ChatAssistantIdentity(name: "DS Bot", timestamp: nil)
                        ChatThinkingDisclosure(content: "先阅读需求，然后核查交付范围与验收条件。", presentationID: suffix)
                        ChatTimelineRail(number: 2) {
                            ChatTimelineProcessTool(
                                activity: tool,
                                approval: "本轮授权",
                                sessionID: "layout-" + suffix,
                                isCurrentTurn: true,
                                onOpen: {},
                                onOpenFile: {}
                            )
                        }
                        ChatTimelineCompactTool(activity: olderTool, approval: nil, onOpen: {}, onOpenFile: nil)
                        DSMarkdownText("已整理需求范围。\n\n接下来将核查依赖与验收条件。")
                        ChatThinkingDisclosure(content: "根据文件补充遗漏条件。", presentationID: suffix + "-second")
                        DSActionButton("查看本轮完整过程", icon: "list.number", variant: .prominent) {}
                    }.padding(16)
                }.environment(\.chatPresentationSession, "layout-" + suffix))
                try await capture(content, name: "timeline-320-" + suffix, width: 320, appearance: appearance, typeSize: size)
            }
        }
    }

    @MainActor
    func testRootPagesRenderWithNativeNavigation() async throws {
        let host = LocalAgentHost()
        let bot = BotProfile(id: "layout-bot", name: "布局样例 Bot", roleLabel: "助手")
        host.bots = [bot]
        let pages: [(String, AnyView)] = [
            ("conversations", AnyView(UnifiedConversationsTabView(host: host))),
            ("workbench", AnyView(ToolsHubTabView(host: host))),
            ("settings", AnyView(SettingsAndExploreTabView(host: host))),
            ("capabilities", AnyView(NavigationStack { CapabilityCenterView(host: host) })),
            ("chat-empty", AnyView(NavigationStack { ChatView(bot: bot, host: host) })),
            ("bot-profile", AnyView(BotProfileSheet(bot: bot, host: host))),
            ("tasks", AnyView(NavigationStack { SessionTaskCenterView(host: host, bot: bot) })),
            ("usage", AnyView(NavigationStack { UsageDashboardView(host: host) })),
        ]
        for (name, page) in pages {
            try await capture(page, name: name + "-390-light", width: 390, appearance: .light, typeSize: .large)
            try await capture(page, name: name + "-390-dark-AX5", width: 390, appearance: .dark, typeSize: .accessibility5)
            try await capture(page, name: name + "-1180-ipad", width: 1180, appearance: .light, typeSize: .large)
        }
    }

    @MainActor
    func testZeroGutterHighDensityIntentStreamSnapshots() async throws {
        let read1 = DSHToolActivity(
            id: "snap-read-1", callId: "c1", sessionId: "snap", turnId: "t1",
            toolName: "workspace_read", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\",\"offset\":1,\"limit\":1000}",
            result: "line1\nline2\nline3", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 1, durationMs: 85
        )
        let read2 = DSHToolActivity(
            id: "snap-read-2", callId: "c2", sessionId: "snap", turnId: "t1",
            toolName: "workspace_read", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\",\"offset\":1001,\"limit\":1190}",
            result: "line1001\nline1002", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 2, durationMs: 92
        )
        let edit = DSHToolActivity(
            id: "snap-edit-1", callId: "c3", sessionId: "snap", turnId: "t1",
            toolName: "workspace_edit", phase: "completed",
            arguments: "{\"path\":\"files/migu_live.py\",\"old_string\":\"def _build_danmaku_context(purl):\\n    return purl\",\"new_string\":\"def _build_danmaku_context(purl):\\n    return purl.split('#')[0]\"}",
            result: "ok", fileSummary: "files/migu_live.py",
            timestamp: .distantPast, sequence: 3, durationMs: 64
        )
        for appearance in [ColorScheme.light, .dark] {
            let content = AnyView(ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    ChatThinkingDisclosure(content: "**Step 1** — restrict redirect targets in HttpPool for segment fetches to allowlisted domains.", presentationID: "snap-think", isComplete: false, durationSeconds: 18, isCurrentTurn: true)
                    ChatParallelToolClusterView(activities: [read1, read2, edit], sessionID: "snap", isCurrentTurn: true, focusedToolRowID: nil, onOpen: { _ in }, onOpenFile: { _ in })
                    DSMarkdownText("文件已完整读完（2190 行），已完成基线验证并修复 `_build_danmaku_context`。")
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.sm)
            }.background(DS.Color.canvas))
            try await capture(content, name: "intent-stream-390-\(appearance == .dark ? "dark" : "light")", width: 390, appearance: appearance, typeSize: .large)
        }
    }

    /// These fixtures exercise the real compact tool cards without starting a runtime.
    /// Full ChatView scroll/dock geometry still needs a populated device session.
    @MainActor
    func testToolDenseConversationScreenshotScenarios() async throws {
        let cases: [(CGFloat, ColorScheme, DynamicTypeSize, String)] = [
            (390, .light, .large, "390-light"),
            (320, .dark, .large, "320-dark"),
            (320, .light, .accessibility2, "320-AX2"),
        ]
        for (width, appearance, size, suffix) in cases {
            let session = "dense-screenshot-" + suffix
            let content = AnyView(ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ChatAssistantIdentity(name: "Chief", timestamp: nil)
                    ForEach(0..<4) { group in
                        DSMarkdownText([
                            "确认缓存读取逻辑，然后修复容量控制。",
                            "将 `warm_channels` 改为并发预热。",
                            "关闭服务时释放 `server_close()` 的套接字。",
                            "核查 `_bg_resign` 的异常记录与恢复路径。",
                        ][group])
                        DSHToolBurstCard(
                            activities: self.screenshotToolGroup(session: session, group: group),
                            onViewFull: { _ in }, compact: true
                        )
                    }
                    DSMarkdownText("四处修改已完成。接下来验证 `fetch_stream` 的 `Accept-Encoding: identity` 分支。")
                }
                .padding(16)
            }
            .background(DS.Color.canvas)
            .environment(\.chatPresentationSession, session))
            try await capture(content, name: "dense-tools-" + suffix,
                              width: width, appearance: appearance, typeSize: size)
        }
    }

    @MainActor
    func testCompletedToolBurstKeepsReadingSpace() {
        let session = "compact-success-measurement"
        let root = DSHToolBurstCard(activities: screenshotToolGroup(session: session, group: 0),
                                   onViewFull: { _ in }, compact: true)
            .environment(\.chatPresentationSession, session)
            .environment(\.dynamicTypeSize, .large)
            .environment(\.colorScheme, .light)
        let controller = UIHostingController(rootView: root)
        let fit = controller.sizeThatFits(in: CGSize(width: 390, height: 10_000))
        XCTAssertTrue(fit.height.isFinite)
        XCTAssertGreaterThanOrEqual(fit.height, 24, "Collapsed compact tool burst must remain readable and tappable")
        XCTAssertLessThan(fit.height, 120, "A successful burst must leave space for the assistant's answer")
        XCTAssertLessThanOrEqual(fit.width, 391)
    }

    @MainActor
    func testFailureAndContinuationChronologyScreenshotScenarios() async throws {
        for appearance in [ColorScheme.light, .dark] {
            let suffix = appearance == .light ? "light" : "dark"
            let session = "retry-screenshot-" + suffix
            let failed = screenshotTool(session: session, id: "failed", sequence: 2,
                                        tool: "run_code", phase: "failed",
                                        purpose: "运行 selftest，核查版本号与全部断言",
                                        result: "Tool failed: IPC error (-32000): Traceback (most recent call last):\nNameError: name '__file__' is not defined")
            let compiled = screenshotTool(session: session, id: "compiled", sequence: 1,
                                          tool: "run_code", phase: "completed",
                                          purpose: "编译验证修改后的文件", result: "PASS")
            let resumed = screenshotTool(session: session, id: "resumed", sequence: 4,
                                        tool: "run_code", phase: "started",
                                        purpose: "使用 runpy.run_path 以 __main__ 身份继续自检", result: "")
            let content = AnyView(ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ChatAssistantIdentity(name: "Chief", timestamp: nil)
                    DSMarkdownText("语法检查已通过，正在运行内置自检。")
                    DSHToolBurstCard(activities: [compiled, failed], onViewFull: { _ in }, compact: true)
                    // Historical retry metadata is synthetic; it does not assert that a retry succeeded.
                    Label("已重试本步", systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(DS.Color.inkTertiary)
                    HStack {
                        Spacer()
                        Text("继续")
                            .font(.body)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(DS.Color.accentSoft, in: RoundedRectangle(cornerRadius: 18))
                    }
                    DSMarkdownText("从已确认的编译结果继续，调整自检入口。")
                    ChatTimelineProcessTool(activity: resumed, approval: nil, sessionID: session,
                                            isCurrentTurn: true, onOpen: {}, onOpenFile: nil)
                }
                .padding(16)
            }
            .background(DS.Color.canvas)
            .environment(\.chatPresentationSession, session))
            try await capture(content, name: "failure-continue-320-" + suffix,
                              width: 320, appearance: appearance, typeSize: .large)
            try await capture(content, name: "failure-continue-390-AX2-" + suffix,
                              width: 390, appearance: appearance, typeSize: .accessibility2)
        }
    }

    private func screenshotToolGroup(session: String, group: Int) -> [DSHToolActivity] {
        (0..<3).map { index in
            screenshotTool(session: session, id: "group-\(group)-\(index)",
                           sequence: group * 4 + index + 1,
                           tool: index == 2 ? "workspace_edit" : "workspace_read", phase: "completed",
                           purpose: index == 2 ? "更新实现并保留现有检查点" : "读取并核查当前实现", result: "ok")
        }
    }

    private func screenshotTool(session: String, id: String, sequence: Int,
                                tool: String, phase: String, purpose: String,
                                result: String) -> DSHToolActivity {
        let arguments = try! JSONSerialization.data(withJSONObject: [
            "purpose": purpose,
            "path": "files/migu_live_stream_session_recovery.py",
        ], options: [.sortedKeys])
        return DSHToolActivity(id: id, callId: "call-" + id, sessionId: session, turnId: "turn-" + session,
                               toolName: tool, phase: phase, arguments: String(decoding: arguments, as: UTF8.self),
                               result: result, fileSummary: "files/migu_live_stream_session_recovery.py",
                               timestamp: phase == "started" ? Date() : Date(timeIntervalSince1970: 1_700_000_000 + Double(sequence)),
                               sequence: sequence, durationMs: phase == "started" ? nil : 240)
    }

    @MainActor
    func testLiveThinkingPreviewGrowsFromShortTextAndStaysBounded() {
        let session = "thinking-adaptive-height-" + UUID().uuidString
        defer { ChatPresentationState.shared.remove(session: session) }
        func height(_ content: String, item: String) -> CGFloat {
            ChatPresentationState.shared.setExpanded(true, session: session, item: item)
            let view = ChatThinkingDisclosure(content: content, presentationID: item,
                                              isComplete: false, isCurrentTurn: true)
                .environment(\.chatPresentationSession, session)
                .environment(\.dynamicTypeSize, .large)
            return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 320, height: 10_000)).height
        }
        let short = height("核查状态。", item: "short")
        let long = height(String(repeating: "核查状态与执行结果。", count: 100), item: "long")
        XCTAssertGreaterThan(long, short + 30)
        XCTAssertLessThan(long, 360)
    }

    @MainActor
    func testExpandedSixtyThousandCharacterThoughtKeepsBoundedTranscriptHeight() {
        let session = "long-thinking-height-" + UUID().uuidString
        defer { ChatPresentationState.shared.remove(session: session) }
        let source = String(repeating: "核查状态。", count: 12_000)
        XCTAssertGreaterThan(source.count, 50_000)
        for complete in [false, true] {
            let item = complete ? "completed" : "live"
            ChatPresentationState.shared.setExpanded(true, session: session, item: item)
            let root = ChatThinkingDisclosure(content: source, presentationID: item,
                                               isComplete: complete, isCurrentTurn: true)
                .environment(\.chatPresentationSession, session)
                .environment(\.dynamicTypeSize, .large)
            let controller = UIHostingController(rootView: root)
            for width in [CGFloat(320), CGFloat(390)] {
                let fit = controller.sizeThatFits(in: CGSize(width: width, height: 10_000))
                XCTAssertTrue(fit.height.isFinite)
                XCTAssertLessThanOrEqual(fit.width, width + 1)
                XCTAssertLessThan(fit.height, 360, "Full thought text belongs in the reader, not in the transcript")
            }
        }
    }

    @MainActor
    func testLongThinkingAndHistoricalFailureScreenshotScenarios() async throws {
        let source = String(repeating: "核查状态。", count: 12_000) + "接着核查剩余分支。"
        for appearance in [ColorScheme.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility2] {
                let suffix = "\(appearance == .light ? "light" : "dark")-\(size == .large ? "standard" : "AX2")"
                let session = "long-thought-screenshot-" + suffix
                let item = "long-thought"
                ChatPresentationState.shared.setExpanded(true, session: session, item: item)
                defer { ChatPresentationState.shared.remove(session: session) }
                let failed = historicalFailureForScreenshot(session: session)
                let running = screenshotTool(session: session, id: "latest-check", sequence: 5,
                                             tool: "run_code", phase: "started",
                                             purpose: "从已通过的编译检查点继续验证 selftest", result: "")
                let content = AnyView(ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ChatAssistantIdentity(name: "Chief", timestamp: nil)
                        ChatTimelineProcessTool(activity: failed, approval: nil, sessionID: session,
                                                isCurrentTurn: false, onOpen: {}, onOpenFile: nil)
                        DSMarkdownText("保留上一步的失败记录，从已确认的检查点继续。")
                        ChatThinkingDisclosure(content: source, presentationID: item,
                                               isComplete: false, isCurrentTurn: true,
                                               contentByteCount: source.utf8.count,
                                               contentCharacterCount: source.count)
                        ChatTimelineProcessTool(activity: running, approval: nil, sessionID: session,
                                                isCurrentTurn: true, onOpen: {}, onOpenFile: nil)
                    }
                    .padding(16)
                }
                .environment(\.chatPresentationSession, session)
                .background(DS.Color.canvas))
                try await capture(content, name: "long-thinking-historical-failure-320-" + suffix,
                                  width: 320, appearance: appearance, typeSize: size)
            }
        }
    }

    @MainActor
    func testHistoricalFailureDoesNotExpandHugeIPCOutputInTranscript() {
        let session = "historical-failure-height-" + UUID().uuidString
        defer { ChatPresentationState.shared.remove(session: session) }
        let root = ChatTimelineProcessTool(activity: historicalFailureForScreenshot(session: session),
                                          approval: nil, sessionID: session, isCurrentTurn: false,
                                          onOpen: {}, onOpenFile: nil)
            .environment(\.chatPresentationSession, session)
            .environment(\.dynamicTypeSize, .large)
        let controller = UIHostingController(rootView: root)
        let fit = controller.sizeThatFits(in: CGSize(width: 390, height: 10_000))
        XCTAssertTrue(fit.height.isFinite)
        XCTAssertLessThan(fit.height, 140, "Historical failure details must stay behind their disclosure")
        XCTAssertLessThanOrEqual(fit.width, 391)
    }

    @MainActor
    func testGeneratingOpenCodeFenceScreenshotScenarios() async throws {
        let stream = StreamingTurnState()
        stream.begin(sessionId: "open-fence-screenshot", turnId: "long-code-turn")
        stream.appendContent("正在整理验证脚本：\n\n```python\n"
            + String(repeating: "def verify_stream_checkpoint_continuity(): return True\n", count: 1_000))
        stream.phase = .generating
        let row = StreamingTurnRow(botName: "Chief", liveStream: stream, onStreamGrowth: {})
        for appearance in [ColorScheme.light, .dark] {
            let content = AnyView(ScrollView { row.padding(16) }.background(DS.Color.canvas))
            try await capture(content, name: "generating-open-fence-320-\(appearance == .light ? "light" : "dark")",
                              width: 320, appearance: appearance, typeSize: .large)
        }
    }

    private func historicalFailureForScreenshot(session: String) -> DSHToolActivity {
        screenshotTool(session: session, id: "historical-failure", sequence: 1,
                       tool: "run_code", phase: "failed",
                       purpose: "以 __main__ 身份运行 selftest，核对全部断言",
                       result: "Tool failed: IPC error (-32000): Traceback (most recent call last):\n"
                           + String(repeating: "  File \"migu_live_stream_session_recovery.py\", line 980, in selftest\nAssertionError: selftest failed\n", count: 400))
    }

    @MainActor
    func testReadingLayoutWithStepNavigationAndResultsTable() async throws {
        let session = "reading-layout"
        let tools = screenshotToolGroup(session: session, group: 0)
        let markdown = """
        ## 验证结果

        完成 **3 项检查**，其中一项需要后续复核。

        | 检查项 | 结果 | 备注 |
        | --- | --- | --- |
        | 编译 | 通过 | 修改后的文件无语法错误 |
        | 会话恢复与流式刷新 | 待复核 | 在开启辅助字号时核对步骤定位 |
        | 文件读取 | 通过 | 已读取 1,190 行 |
        """
        let content = AnyView(VStack(spacing: 8) {
            ChatTimelineNavigator(position: 3, count: 12, title: "检查会话恢复与流式刷新",
                                  onStep: { _ in }, onOpenTrajectory: {}, onDismiss: {})
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ChatThinkingDisclosure(content: "先检查编译结果，再确认需要复核的项目。", presentationID: session)
                    DSHToolBurstCard(activities: tools, onViewFull: { _ in }, focusedToolRowID: "tool-\(tools[1].id)")
                    DSMarkdownText(markdown)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(DS.Color.canvas)
        .environment(\.chatPresentationSession, session))
        try await capture(content, name: "reading-results-390-light", width: 390, appearance: .light, typeSize: .large)
        try await capture(content, name: "reading-results-320-dark-AX2", width: 320, appearance: .dark, typeSize: .accessibility2)
    }

    @MainActor
    func testBottomApprovalDockSnapshots() async throws {
        let approval = PendingApproval(
            id: "appr-1", sessionId: "snap", turnId: "t1",
            tool: "workspace_edit",
            summary: "files/migu_live.py: - return purl\n+ return purl.split('#')[0]",
            isDSH: true, permissionMode: "ask"
        )
        for appearance in [ColorScheme.light, .dark] {
            let content = AnyView(VStack {
                Spacer()
                BottomApprovalDockView(
                    approvals: [approval],
                    questions: [],
                    onRespondApproval: { _, _ in },
                    onApproveAndTrustSandbox: { _ in },
                    onApproveSessionLease: { _ in },
                    onSubmitQuestion: { _, _ in },
                    onOpenFullSheet: {}
                )
            }.background(DS.Color.canvas))
            try await capture(content, name: "bottom-approval-dock-390-\(appearance == .dark ? "dark" : "light")", width: 390, appearance: appearance, typeSize: .large)
        }
    }

    @MainActor
    func testSpotlightPaletteNoClippingSnapshots() async throws {
        let ctx = ChatSessionMenu.Context(
            isPrivate: false, isGroup: false, sessionBusy: false, botBusy: false,
            hasHistory: true, hasUserTurn: true, hasDraft: false, planEnabled: false,
            canPickPhotos: true, canUseClipboard: true
        )
        let groups = ChatSessionMenu.spotlightGroups(input: "/", category: .all, in: ctx)
        for appearance in [ColorScheme.light, .dark] {
            let content = AnyView(VStack {
                Spacer()
                ChatSessionQuickPalette(
                    groups: groups,
                    onDismiss: {},
                    onSelect: { _ in },
                    availableHeight: 150,
                    permissionMode: "autoReview",
                    permissionModeLabel: "沙盒免打扰",
                    planEnabled: false,
                    toolCount: 3,
                    stepCount: 14,
                    recentWorkspaceFiles: ["files/migu_live.py"]
                )
                Color.clear.frame(height: 290) // Simulated iOS keyboard height
            }.background(DS.Color.canvas))
            try await capture(content, name: "spotlight-keyboard-390-\(appearance == .dark ? "dark" : "light")", width: 390, appearance: appearance, typeSize: .large)
            try await capture(content, name: "spotlight-keyboard-320-AX-\(appearance == .dark ? "dark" : "light")", width: 320, appearance: appearance, typeSize: .accessibility2)
        }
    }

    @MainActor
    func testIPadThreeColumnWorkstationSplitViewSnapshots() async throws {
        let host = LocalAgentHost()
        let bot = BotProfile(id: "ipad-bot", name: "iPad 协作 Bot", roleLabel: "工程助手")
        host.bots = [bot]
        try await capture(AnyView(UnifiedConversationsTabView(host: host)), name: "ipad-split-conversations-900", width: 900, appearance: .light, typeSize: .large)
        try await capture(AnyView(UnifiedConversationsTabView(host: host)), name: "ipad-split-conversations-1180", width: 1180, appearance: .dark, typeSize: .large)
        try await capture(AnyView(UnifiedConversationsTabView(host: host)), name: "ipad-split-conversations-1180-AX5", width: 1180, appearance: .light, typeSize: .accessibility5)
        try await capture(AnyView(SettingsAndExploreTabView(host: host)), name: "ipad-split-settings-1180", width: 1180, appearance: .light, typeSize: .large)
        try await capture(AnyView(ToolsHubTabView(host: host)), name: "ipad-split-workbench-1180", width: 1180, appearance: .light, typeSize: .large)
        try await capture(AnyView(NavigationStack { TerminalWorkspaceView(host: host) }), name: "terminal-shortcut-bar-390", width: 390, appearance: .dark, typeSize: .large)
    }
}
