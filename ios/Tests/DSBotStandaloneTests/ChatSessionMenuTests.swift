import XCTest
@testable import DSBotStandalone

final class ChatSessionMenuTests: XCTestCase {
    @MainActor
    func testAutomaticTitleSkipsPathsAndFencedCode() {
        XCTAssertEqual(BotThreadStore.synthesizedThreadTitle(from: "/usr/bin/env python3\n请修复缓存重复行"), "修复缓存重复行")
        XCTAssertEqual(BotThreadStore.synthesizedThreadTitle(from: "```python\nprint('hello')\n```\n检查缓存逻辑"), "检查缓存逻辑")
        XCTAssertNil(BotThreadStore.synthesizedThreadTitle(from: "```sh\necho hello\n```"))
        XCTAssertEqual(BotThreadStore.synthesizedThreadTitle(from: "````md\n```\ncode\n````\n请检查缓存"), "检查缓存")
        XCTAssertEqual(BotThreadStore.synthesizedThreadTitle(from: "~~~sh\n````\necho hello\n~~~\n修复任务"), "修复任务")
    }

    private func context(privateChat: Bool = false, group: Bool = false, busy: Bool = false,
                         streaming: Bool = false, botBusy: Bool = false, hasHistory: Bool = true,
                         draft: Bool = false, plan: Bool = false) -> ChatSessionMenu.Context {
        .init(isPrivate: privateChat, isGroup: group, sessionBusy: busy, botBusy: botBusy,
              hasHistory: hasHistory, hasUserTurn: hasHistory, hasDraft: draft, planEnabled: plan,
              canPickPhotos: true, canUseClipboard: true, isStreaming: streaming)
    }

    func testOneDedicatedSurfaceForAttachmentsAndDestructiveHistory() {
        let current = context()
        let top = ChatSessionMenu.toolbar(in: current)
        let lower = ChatSessionMenu.composer(in: current)
        XCTAssertEqual(top.last?.title, "维护与历史")
        XCTAssertEqual(top.last?.entries.map(\.action), [.diagnostics, .rewind, .clear])
        XCTAssertEqual(top.first { $0.title == "任务与进度" }?.entries.map(\.action), [.trace, .tasks])
        let topActions = top.flatMap(\.entries).map(\.action)
        let lowerActions = lower.flatMap(\.entries).map(\.action)
        XCTAssertEqual(Set(topActions).count, topActions.count)
        XCTAssertTrue(Set(topActions).isDisjoint(with: lowerActions))
        XCTAssertTrue(topActions.contains(.topics))
        XCTAssertTrue(topActions.contains(.capabilities))
        XCTAssertTrue(topActions.contains(.typography))
        XCTAssertFalse(topActions.contains(.model))
        XCTAssertEqual(lower.first?.entries.map(\.action), [.attachFile, .attachPhoto, .attachClipboard, .quote])
    }

    func testPrivacyAndActivityNeverGrowWorkspaceAccess() {
        let privateChat = context(privateChat: true, group: true)
        for action in [ChatSessionAction.attachFile, .attachPhoto, .attachClipboard, .quote, .files, .browser, .terminal, .memory, .connectors, .plugins, .workbench, .goal] {
            XCTAssertNil(ChatSessionMenu.entry(action, in: privateChat))
        }
        XCTAssertEqual(ChatSessionMenu.entry(.export, in: privateChat)?.subtitle, "导出前需再次确认")
        XCTAssertNotNil(ChatSessionMenu.entry(.lock, in: privateChat))
        let busy = context(busy: true)
        for action in [ChatSessionAction.attachFile, .compact, .clear, .rewind] {
            XCTAssertEqual(ChatSessionMenu.entry(action, in: busy)?.enabled, false)
        }
        XCTAssertEqual(ChatSessionMenu.entry(.editBot, in: context(botBusy: true))?.enabled, false)
    }

    func testLiteralPathsAndOrdinaryProseAreNotConsumedAsLocalCommands() {
        XCTAssertNil(ChatSessionMenu.exactCommand("  /MODEL "), "Model selection is a composer control, not a slash command")
        XCTAssertEqual(ChatSessionMenu.commandToken("/"), "/")
        XCTAssertTrue(ChatSessionMenu.matches("/mo", in: context()).isEmpty)
        for input in ["/tmp/image.png", "/plan ask", "text /plan", "/model\n", "/\(String(repeating: "a", count: 49))"] {
            XCTAssertNil(ChatSessionMenu.commandToken(input))
            XCTAssertNil(ChatSessionMenu.exactCommand(input))
        }
        XCTAssertNil(ChatSessionMenu.exactCommand("/notlocal"))
        XCTAssertEqual(ChatSessionMenu.exactCommand("/files"), .files)
        XCTAssertTrue(ChatSessionMenu.matches("/files", in: context(privateChat: true)).isEmpty)
    }

    func testDraftAndEmptyHistoryDisableDestructiveOrOverwritingShortcuts() {
        XCTAssertEqual(ChatSessionMenu.entry(.rewind, in: context(draft: true))?.enabled, false)
        XCTAssertEqual(ChatSessionMenu.entry(.showCommands, in: context(draft: true))?.enabled, false)
        XCTAssertEqual(ChatSessionMenu.entry(.clear, in: context(hasHistory: false))?.enabled, false)
        XCTAssertFalse(ChatSessionMenu.entry(.plan, in: context(plan: true))?.destructive ?? true)
        XCTAssertEqual(ChatSessionMenu.entry(.plan, in: context(plan: true))?.title, "关闭计划模式")
    }

    func testQuickPaletteGroupsUseExistingActionsAndKeepDestructiveEntriesOut() {
        let groups = ChatSessionMenu.palette("/", in: context())
        XCTAssertEqual(groups.map(\.title), ["模式与审批", "文件与上下文", "AI 功能"])
        XCTAssertEqual(groups[0].entries.map(\.action), [.plan, .settings])
        XCTAssertEqual(groups[1].entries.map(\.action), [.attachFile, .quote, .skills])
        XCTAssertEqual(groups[2].entries.map(\.action), [.summarize])
        XCTAssertTrue(ChatSessionMenu.palette("/cle", in: context()).isEmpty)
        XCTAssertTrue(ChatSessionMenu.palette("/rew", in: context()).isEmpty)
        XCTAssertEqual(ChatSessionMenu.exactCommand("/clear"), .clear)
        XCTAssertEqual(ChatSessionMenu.matches("/files", in: context()).map(\.action), [.files])
    }

    func testSummaryIsAnEditableLocalActionAndDoesNotReplaceExistingContext() {
        XCTAssertTrue(ChatSessionMenu.isPaletteTrigger(" / "))
        XCTAssertFalse(ChatSessionMenu.isPaletteTrigger("/usr/bin"))
        XCTAssertFalse(ChatSessionMenu.isPaletteTrigger("/summarize"))
        XCTAssertEqual(ChatSessionMenu.exactCommand("/summarize"), .summarize)
        XCTAssertEqual(ChatSessionMenu.matches("/sum", in: context()).first?.subtitle,
                       "填入输入框，不自动发送")
        XCTAssertEqual(ChatSessionMenu.matches("/sum", in: context(busy: true)).first?.enabled, false)
        XCTAssertEqual(ChatSessionMenu.matches("/sum", in: context(hasHistory: false)).first?.enabled, false)
        XCTAssertEqual(ChatSessionMenu.matches("/sum", in: context(draft: true)).first?.enabled, false)
        XCTAssertNil(ChatSessionMenu.exactCommand(ChatSessionMenu.summaryPrompt))
        XCTAssertEqual(ChatSessionMenu.palette("/", in: context(privateChat: true)).map(\.title),
                       ["模式与审批", "AI 功能"])
    }
    func testNewDestinationsKeepScopeAndDoNotExpandPrivateWorkspaceAccess() {
        XCTAssertNotNil(ChatSessionMenu.entry(.capabilities, in: context(privateChat: true)))
        XCTAssertNil(ChatSessionMenu.entry(.tasks, in: context(privateChat: true)))
        XCTAssertEqual(ChatSessionMenu.entry(.tasks, in: context())?.scope, "当前 Bot")
        XCTAssertEqual(ChatSessionMenu.entry(.search, in: context())?.scope, "当前话题")
        XCTAssertNil(ChatSessionMenu.entry(.model, in: context(busy: true))?.disabledReason)
        XCTAssertEqual(ChatSessionMenu.entry(.model, in: context(busy: true))?.enabled, true)
        XCTAssertNil(ChatSessionMenu.entry(.model, in: context())?.disabledReason)
        XCTAssertEqual(ChatSessionMenu.entry(.editBot, in: context())?.scope, "此 Bot 默认")
        XCTAssertEqual(ChatSessionMenu.entry(.search, in: context(hasHistory: false))?.enabled, true,
                       "Public topic search must be able to find unloaded history")
        XCTAssertEqual(ChatSessionMenu.entry(.search, in: context(privateChat: true, hasHistory: false))?.enabled, false,
                       "Private search stays limited to loaded local messages")
    }


    func testSpotlightChineseAndPinyinFuzzySearch() {
        let ctx = context()
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/审批", in: ctx).flatMap(\.entries).map(\.action).contains(.settings))
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/压缩", in: ctx).flatMap(\.entries).map(\.action).contains(.compact))
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/总结", in: ctx).flatMap(\.entries).map(\.action).contains(.summarize))
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/sp", in: ctx).flatMap(\.entries).map(\.action).contains(.settings))
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/ys", in: ctx).flatMap(\.entries).map(\.action).contains(.compact))
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/终端", in: ctx).flatMap(\.entries).map(\.action).contains(.terminal))
        XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: "/轨迹", in: ctx).flatMap(\.entries).map(\.action).contains(.trace))
        // Paths, spaces, and multiline remain non-commands
        for nonCommand in ["/tmp/a.py", "/plan ask", "hello /模型", "/模型\n"] {
            XCTAssertNil(ChatSessionMenu.spotlightQueryToken(nonCommand))
            XCTAssertTrue(ChatSessionMenu.spotlightGroups(input: nonCommand, in: ctx).isEmpty)
        }
    }

    func testSpotlightNewCommandsAndEditableTemplatesKeepDestructiveOut() {
        let ctx = context()
        let allActions = ChatSessionMenu.spotlightGroups(input: "/", category: .all, in: ctx).flatMap(\.entries).map(\.action)
        XCTAssertFalse(allActions.contains(.clear))
        XCTAssertFalse(allActions.contains(.rewind))
        XCTAssertTrue(allActions.contains(.tools))
        XCTAssertTrue(allActions.contains(.terminal))
        XCTAssertTrue(allActions.contains(.trace))
        XCTAssertTrue(allActions.contains(.statistics))
        XCTAssertTrue(allActions.contains(.reviewTemplate))
        XCTAssertTrue(allActions.contains(.fixTemplate))
        XCTAssertTrue(allActions.contains(.explainTemplate))
        XCTAssertEqual(ChatSessionMenu.exactCommand("/term"), .terminal)
        XCTAssertEqual(ChatSessionMenu.exactCommand("/trace"), .trace)
        XCTAssertEqual(ChatSessionMenu.exactCommand("/review"), .reviewTemplate)
        XCTAssertEqual(ChatSessionMenu.entry(.reviewTemplate, in: context(draft: true))?.enabled, false)
        XCTAssertFalse(ChatSessionMenu.inlineDrilldownSupported(for: .model))
        XCTAssertTrue(ChatSessionMenu.inlineDrilldownSupported(for: .settings))
        XCTAssertTrue(ChatSessionMenu.inlineDrilldownSupported(for: .attachFile))
    }

    func testStreamingAllowsQueueableAttachmentsAndBlocksHistoryMutations() {
        let streaming = context(streaming: true)
        for action in [ChatSessionAction.attachFile, .attachPhoto, .attachClipboard, .quote, .plan, .reviewTemplate] {
            XCTAssertEqual(ChatSessionMenu.entry(action, in: streaming)?.enabled, true)
        }
        for action in [ChatSessionAction.rules, .compact, .export, .rewind, .clear] {
            XCTAssertEqual(ChatSessionMenu.entry(action, in: streaming)?.enabled, false)
        }
    }
}
