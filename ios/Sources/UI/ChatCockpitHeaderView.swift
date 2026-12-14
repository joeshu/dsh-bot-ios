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
        let model = host.turnModel(for: activeSessionId)
        return HStack(spacing: 5) {
            if isRunning && horizontalSize != .compact {
                Button {
                    withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                        showsLiveTelemetry.toggle()
                    }
                    DSHaptics.impact(.soft)
                } label: {
                    StreamPhaseIndicatorDot(streamMetrics: host.liveStream(for: activeSessionId).liveMetrics)
                        .scaleEffect(1.15)
                        .frame(width: DS.Space.minTap, height: DS.Space.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看实时流式遥测")
                .task(id: showsLiveTelemetry) {
                    guard showsLiveTelemetry else { return }
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    guard !Task.isCancelled, showsLiveTelemetry else { return }
                    withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                        showsLiveTelemetry = false
                    }
                }
            }
            Button { dispatchSessionAction(.topics) } label: {
                let phaseTint = headerPhaseColor(isRunning: isRunning)
                HStack(spacing: 4) {
                    if isRunning && horizontalSize == .compact {
                        Circle()
                            .fill(phaseTint)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                    }
                    VStack(spacing: 0.5) {
                        Text(activeThread.isDefault ? liveBot.name : activeThread.title)
                            .font(DS.Font.navTitle)
                            .foregroundStyle(DS.Color.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if isRunning, horizontalSize != .compact, let routed = model.routed {
                            Text("本轮 · \(ToolIntentPresenter.shortModelName(routed))")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(DS.Color.inkSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } else if let subtitle = headerCompactSubtitle(isRunning: isRunning, routedModel: model.routed) {
                            Text(subtitle)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(isRunning ? phaseTint : DS.Color.inkTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DS.Color.inkTertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(DS.Color.surface.opacity(0.78), in: Capsule())
                .overlay(Capsule().strokeBorder(DS.Color.hairline.opacity(0.75), lineWidth: DS.Border.hairline))
            }
            .buttonStyle(.plain)
            .frame(height: DS.Space.minTap)
            .accessibilityLabel("切换或新建话题")
            .accessibilityValue(activeThread.title + (model.routed.map { "，本轮路由模型 \($0)" } ?? ""))
        }
        .frame(height: DS.Space.minTap)
    }

    private func headerPhaseColor(isRunning: Bool) -> Color {
        guard isRunning else { return DS.Color.inkTertiary }
        switch host.liveStream(for: activeSessionId).phase {
        case .thinking: return DS.Color.statusThinking
        case .awaitingApproval, .cancelling: return DS.Color.statusWarning
        case .connecting, .preparingTool, .toolRunning, .generating: return DS.Color.statusRunning
        }
    }

    private func headerCompactSubtitle(isRunning: Bool, routedModel: String?) -> String? {
        let modelName = (routedModel?.isEmpty == false ? routedModel : nil) ?? selectedModel
        let shortModel = ToolIntentPresenter.shortModelName(modelName)
        if isRunning {
            let phaseText: String
            switch host.liveStream(for: activeSessionId).phase {
            case .thinking: phaseText = "思考中"
            case .preparingTool, .toolRunning: phaseText = "调用工具"
            case .awaitingApproval: phaseText = "待审批"
            case .cancelling: phaseText = "停止中"
            case .connecting: phaseText = "连接中"
            case .generating: phaseText = "生成中"
            }
            return shortModel.isEmpty ? phaseText : "\(phaseText) · \(shortModel)"
        }
        return shortModel.isEmpty ? nil : shortModel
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
        case .typography: activeSheet = .typography
        case .memory: activeSheet = .memory
        case .connectors: activeSheet = .connectors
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
