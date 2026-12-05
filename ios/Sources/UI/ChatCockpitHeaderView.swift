import SwiftUI
import UniformTypeIdentifiers
#if DEBUG
import os
#endif
#if canImport(PhotosUI)
import PhotosUI
#endif
#if canImport(UIKit)
import UIKit
#endif

/// A-3: Extracted ChatView cockpit header and session action dispatcher.
extension ChatView {
    var sessionNavigationHeader: some View {
        let isRunning = host.isSessionStreaming(activeSessionId)
        return VStack(spacing: 1) {
            HStack(spacing: 5) {
                if isRunning {
                    Button {
                        withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                            showsLiveTelemetry.toggle()
                        }
                        DSHaptics.impact(.soft)
                        if showsLiveTelemetry {
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 3_500_000_000)
                                withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                                    showsLiveTelemetry = false
                                }
                            }
                        }
                    } label: {
                        Circle()
                            .fill(DS.Color.statusRunning)
                            .frame(width: 6, height: 6)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看实时流式遥测")
                }
                Button { dispatchSessionAction(.topics) } label: {
                    HStack(spacing: 3) {
                        Text(activeThread.isDefault ? liveBot.name : activeThread.title)
                            .font(DS.Font.navTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(DS.Color.inkTertiary)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .accessibilityLabel("切换或新建话题")
                .accessibilityValue(activeThread.title)
            }
            if !dynamicType.isAccessibilitySize {
                HStack(spacing: 3) {
                    Text(ToolIntentPresenter.shortModelName(selectedModel))
                    Text("·")
                    Text(liveBot.permissionModeLabel)
                }
                .font(DS.Font.navMeta)
                .foregroundStyle(DS.Color.inkSecondary)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("当前模型与审批档位")
            }
        }
        .frame(minHeight: DS.Space.minTap)
    }

    @ViewBuilder
    func sessionActionGroups(_ groups: [ChatSessionMenu.Group]) -> some View {
        ForEach(groups) { group in
            if let icon = group.submenuIcon {
                Menu {
                    sessionActionButtons(group.entries)
                } label: {
                    Label(group.title, systemImage: icon)
                }
            } else {
                Section(group.title) { sessionActionButtons(group.entries) }
            }
        }
    }

    @ViewBuilder
    func sessionActionButtons(_ entries: [ChatSessionMenu.Entry]) -> some View {
        ForEach(entries) { item in
            Button(role: item.destructive ? .destructive : nil) {
                dispatchSessionAction(item.action)
            } label: {
                Label(item.title, systemImage: item.icon)
            }
            .disabled(!item.enabled)
            .accessibilityHint(item.disabledReason ?? item.subtitle ?? item.scope)
        }
    }

    func dispatchSessionAction(_ action: ChatSessionAction, fromCommand: Bool = false) {
        guard !isLocked,
              let entry = ChatSessionMenu.entry(action, in: sessionMenuContext(ignoringCommand: fromCommand)), entry.enabled else {
            actionStatus = "当前话题状态下不可使用此操作。"
            return
        }
        if fromCommand {
            guard ChatSessionMenu.spotlightQueryToken(input) != nil else { return }
            input = ""
        }
        let session = activeSessionId
        let generation = composerGeneration
        switch action {
        case .topics: activeSheet = .threads
        case .model: activeSheet = .modelPicker
        case .branches: activeSheet = .branches
        case .sideChat: activeSheet = .sideChat
        case .settings: activeSheet = .sessionConfig
        case .search: activeSheet = .topicSearch
        case .tools: activeSheet = .tools
        case .capabilities: activeSheet = .capabilities
        case .tasks: activeSheet = .tasks
        case .files: activeSheet = .workspaceFiles
        case .browser: activeSheet = .agentBrowser
        case .plugins: activeSheet = .pluginManager
        case .schedules: activeSheet = .scheduleManager
        case .rules: activeSheet = .rulesEditor
        case .skills: activeSheet = .skillsManager
        case .profile: activeSheet = .botProfile
        case .editBot: activeSheet = .editBot
        case .diagnostics: activeSheet = .diagnostics
        case .statistics: activeSheet = .statistics
        case .compact: runCompactCommand()
        case .export:
            if liveBot.isPrivate {
                requestHistoryChange(.privateExport)
            } else {
                activeSheet = .history(.export)
            }
        case .clear: requestHistoryChange(.clear)
        case .rewind: requestHistoryChange(.rewind)
        case .lock: requestLockPrivateConversation()
        case .attachFile: presentAttachmentPicker()
        case .attachPhoto:
            #if canImport(PhotosUI)
            photoPickerOwner = (session, generation)
            showComposerPhotos = true
            #endif
        case .attachClipboard: attachClipboardText()
        case .quote: activeSheet = .referenceChatPicker
        case .plan:
            withAnimation(reduceScrollMotion ? nil : .easeInOut(duration: 0.16)) { isPlanMode.toggle() }
            DSHaptics.impact(.light)
        case .summarize:
            input = ChatSessionMenu.summaryPrompt
            composerFocused = true
        case .showCommands:
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { input = "/" }
            composerFocused = true
        case .goal:
            if liveBot.isGroup {
                activeSheet = .groupWorkspace
            } else if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                input = "请帮我制定并跟踪以下长期目标：\n"
                composerFocused = true
            }
        case .workbench:
            let title = activeThread.isDefault ? liveBot.name : "\(liveBot.name) · \(activeThread.title)"
            Task {
                await host.ensureSessionWebReady(sessionId: session, title: title)
                guard activeSessionId == session, composerGeneration == generation, !isLocked, !liveBot.isPrivate else { return }
                activeSheet = .webWorkbench
            }
        case .terminal:
            activeSheet = .terminal
        case .trace:
            showsTrajectory = true
        case .reviewTemplate:
            let fileNote = attachedFiles.last.map { "（文件：\($0.fileName)）" } ?? ""
            input = ChatSessionMenu.reviewPrompt + fileNote
            composerFocused = true
        case .fixTemplate:
            input = ChatSessionMenu.fixPrompt
            composerFocused = true
        case .explainTemplate:
            let fileNote = attachedFiles.last.map { "（文件：\($0.fileName)）" } ?? ""
            input = ChatSessionMenu.explainPrompt + fileNote
            composerFocused = true
        }
    }

}
