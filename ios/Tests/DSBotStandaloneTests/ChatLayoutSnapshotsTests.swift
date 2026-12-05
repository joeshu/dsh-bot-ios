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
                    ChatParallelToolClusterView(activities: [read1, read2, edit], sessionID: "snap", isCurrentTurn: true, onOpen: { _ in }, onOpenFile: { _ in })
                    DSMarkdownText("文件已完整读完（2190 行），已完成基线验证并修复 `_build_danmaku_context`。")
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.sm)
            }.background(DS.Color.canvas))
            try await capture(content, name: "intent-stream-390-\(appearance == .dark ? "dark" : "light")", width: 390, appearance: appearance, typeSize: .large)
        }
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
