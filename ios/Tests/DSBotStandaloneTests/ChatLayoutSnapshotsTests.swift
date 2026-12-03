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
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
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
}
