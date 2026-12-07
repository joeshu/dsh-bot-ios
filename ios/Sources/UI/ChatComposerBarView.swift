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

/// A-3: Extracted ChatView floating precision composer bar, attachment pickers, and live status helpers.
extension ChatView {
    private var visionAttachmentPaths: [String] {
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
        return attachedFiles.compactMap { file in
            imageExts.contains(URL(fileURLWithPath: file.relativePath).pathExtension.lowercased())
                ? file.relativePath : nil
        }
    }

    private var composerModelButton: some View {
        let modelName = selectedModel.isEmpty ? liveBot.model : selectedModel
        let shortName = ToolIntentPresenter.shortModelName(modelName)
        return Button {
            DSHaptics.impact(.soft)
            dispatchSessionAction(.model)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "cpu")
                    .font(.system(size: 10.5, weight: .semibold))
                if !dynamicType.isAccessibilitySize {
                    Text(shortName.isEmpty ? "模型" : shortName)
                        .dsFont(.microBadge)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .foregroundStyle(DS.Color.inkSecondary)
            .padding(.horizontal, 6)
            .frame(minHeight: 28)
            .background(DS.Color.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressableButtonStyle())
        .layoutPriority(1)
        .disabled(historyChangeInFlight.contains(activeSessionId))
        .accessibilityLabel("选择会话模型")
        .accessibilityValue(modelName)
        .accessibilityHint("运行中也可选择，下次发送和待发送队列生效；本轮重试保持原模型")
    }

    private var composerPermissionButton: some View {
        let mode = liveBot.permissionMode
        let iconName: String = mode == "autoReview"
            ? "bolt.shield.fill"
            : (mode == "readOnly" ? "lock.shield" : "checkmark.shield")
        let shortLabel: String = mode == "autoReview"
            ? "自动"
            : (mode == "readOnly" ? "只读" : "审批")
        return Button {
            DSHaptics.impact(.soft)
            dispatchSessionAction(.settings)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: iconName)
                    .font(.system(size: 10.5, weight: .semibold))
                if !dynamicType.isAccessibilitySize {
                    Text(shortLabel)
                        .dsFont(.microBadge)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(DS.Color.inkSecondary)
            .padding(.horizontal, 6)
            .frame(minHeight: 28)
            .background(DS.Color.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressableButtonStyle())
        .fixedSize(horizontal: !dynamicType.isAccessibilitySize, vertical: false)
        .accessibilityLabel("审批档位：\(liveBot.permissionModeLabel)")
        .accessibilityHint("打开会话设置以调整工具审批策略")
    }

    func attachClipboardText() {
        #if canImport(UIKit)
        guard !liveBot.isPrivate, !host.isSessionStreaming(activeSessionId) else { return }
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { actionStatus = "剪贴板里没有可附加的文字。"; return }
        guard text.utf8.prefix(262_145).count <= 262_144 else {
            actionStatus = "剪贴板文字超过 256 KiB，请先保存为文件后附加。"
            return
        }
        do {
            let stamp = Int(Date().timeIntervalSince1970)
            let imported = try host.importRawDataToWorkspace(Data(text.utf8), suggestedName: "clipboard_\(stamp).txt")
            attachedFiles.append(imported)
            actionStatus = "已添加剪贴板文本附件。"
            DSHaptics.notify(.success)
        } catch {
            actionStatus = "附加剪贴板失败：\(error.localizedDescription)"
        }
        #endif
    }


    var composerBar: some View {
        VStack(spacing: 0) {
            Divider()
            if !liveBot.isPrivate, ChatSessionMenu.spotlightQueryToken(input) == nil, let atRange = input.range(of: "@[^\\s@]*$", options: .regularExpression) {
                let mentionQuery = String(input[atRange].dropFirst())
                ChatAtMentionPalette(
                    query: mentionQuery,
                    workspace: host.workspace,
                    bots: host.bots,
                    currentBotId: liveBot.id,
                    onSelectFile: { relPath in
                        guard let current = input.range(of: "@[^\\s@]*$", options: .regularExpression),
                              String(input[current].dropFirst()) == mentionQuery else { return }
                        input.replaceSubrange(current, with: "\(relPath) ")
                    },
                    onSelectBot: { targetBot in
                        guard let current = input.range(of: "@[^\\s@]*$", options: .regularExpression),
                              String(input[current].dropFirst()) == mentionQuery,
                              !isLocked, !liveBot.isPrivate, !targetBot.isPrivate else { return }
                        if liveBot.isGroup {
                            input.replaceSubrange(current, with: "@\(targetBot.name) ")
                        } else {
                            input.removeSubrange(current)
                            let targetSid = threadStore.activeSessionId(for: targetBot.id)
                            referencesBySession[activeSessionId] = ChatReference(bot: targetBot, sourceSessionID: targetSid)
                            if host.messages(for: targetSid).isEmpty {
                                Task { try? await host.loadSessionHistory(targetSid) }
                            }
                        }
                    }
                )
            }
            let queuedRows = host.queuedSubmissions(for: activeSessionId)
            let queueBusy = host.isQueueDispatchInFlight(activeSessionId)
            let headUnconfirmed = queuedRows.first.map { host.isQueueSubmissionUnconfirmed($0.id) } ?? false
            if !queuedRows.isEmpty {
                let showRows = queuedRows.count == 1 || queueExpanded
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            guard queuedRows.count > 1 else { return }
                            DSHaptics.impact(.soft)
                            withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                                queueExpanded.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                                    .font(.caption)
                                    .foregroundColor(DS.Color.accent)
                                Text(headUnconfirmed
                                     ? "待发送队列（\(queuedRows.count)）· 请先核对首条"
                                     : (host.isSessionStreaming(activeSessionId)
                                        ? "待发送队列（\(queuedRows.count)）· 本轮完成后发送"
                                        : "待发送队列（\(queuedRows.count)）· 已暂停"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if queuedRows.count > 1 {
                                    Image(systemName: queueExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(DS.Color.inkTertiary)
                                }
                            }
                            .frame(minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(queuedRows.count <= 1)
                        Spacer()
                        if !host.isSessionStreaming(activeSessionId) {
                            Button("发送首条") {
                                let sessionId = activeSessionId
                                followsLiveOutput = true
                                Task { await host.sendNextQueuedSubmission(sessionId: sessionId) }
                            }
                            .font(.caption.weight(.semibold))
                            .disabled(queueBusy || headUnconfirmed || !host.canSendChat || submittingSessionIDs.contains(activeSessionId))
                        }
                    }
                    if showRows {
                        ForEach(queuedRows) { row in
                            let position = (queuedRows.firstIndex { $0.id == row.id } ?? 0) + 1
                            let needsReview = host.isQueueSubmissionUnconfirmed(row.id)
                            HStack(spacing: 8) {
                                Text("\(position). \(row.preview)")
                                    .font(.caption)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if needsReview {
                                    Text("未收回执")
                                        .font(.caption2)
                                        .foregroundStyle(DS.Color.statusWarning)
                                }
                                if !row.attachments.isEmpty {
                                    Text("📎\(row.attachments.count)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Button("插话") {
                                    let sessionId = activeSessionId
                                    Task { await host.steerQueuedSubmission(sessionId: sessionId, id: row.id) }
                                }
                                .disabled(queueBusy || needsReview || !host.isSessionStreaming(activeSessionId) || !row.canSteer)
                                .font(.caption2.weight(.semibold))
                                .frame(minHeight: DS.Space.minTap)
                                .contentShape(Rectangle())
                                .buttonStyle(.bordered)
                                .tint(DS.Color.statusWarning)
                                Button {
                                    if let withdrawn = host.cancelQueuedSubmission(sessionId: activeSessionId, id: row.id) {
                                        input = withdrawn.restoringComposerText(input)
                                        if needsReview {
                                            actionStatus = "插话收件情况未确认。已退回输入框，请核对会话后再发送。"
                                        }
                                        let restoredFiles = withdrawn.attachmentPaths.compactMap { path in
                                            host.resolveWorkspaceDocumentURL(from: host.workspaceFileURL(relativePath: path))
                                        }
                                        for file in restoredFiles where !attachedFiles.contains(where: { $0.relativePath == file.relativePath }) {
                                            attachedFiles.append(file)
                                        }
                                        if restoredFiles.count < withdrawn.attachmentPaths.count {
                                            actionStatus = "部分附件已移出工作区，未能恢复。"
                                        }
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(DS.Color.inkSecondary)
                                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(DSPressableButtonStyle())
                                .accessibilityLabel("取消排队并退回输入框：\(row.preview)")
                            }
                            .transition(reduceScrollMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(DS.Color.canvas)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(DS.Color.accent.opacity(0.06))
            }
            if !attachedFiles.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(attachedFiles) { file in
                            HStack(spacing: 6) {
                                Button {
                                    previewAttachment = file
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: Self.attachmentIcon(for: file.fileName))
                                            .font(.caption)
                                            .foregroundColor(DS.Color.accent)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(file.fileName)
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                                                .dsFont(.microBadge)
                                                .foregroundStyle(DS.Color.inkSecondary)
                                        }
                                    }
                                    .frame(minHeight: DS.Space.minTap)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(DSPressableButtonStyle(scale: 0.97))
                                .help("点击预览文件")
                                .accessibilityLabel("预览附件：\(file.fileName)")

                                #if canImport(PencilKit) && canImport(UIKit)
                                if DSBotFileRenderer.isPicture(file.fileName) {
                                    Button {
                                        DSHaptics.impact(.soft)
                                        markupAttachment = file
                                    } label: {
                                        Image(systemName: "pencil.tip.crop.circle")
                                            .font(.caption)
                                            .foregroundStyle(DS.Color.accent)
                                            .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(DSPressableButtonStyle())
                                    .accessibilityLabel("标注图片：\(file.fileName)")
                                    .help("圈图标注")
                                }
                                #endif

                                Button {
                                    DSHaptics.impact(.soft)
                                    withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                                        attachedFiles.removeAll { $0.id == file.id }
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(DS.Color.inkSecondary)
                                        .frame(minWidth: DS.Space.minTap, minHeight: DS.Space.minTap)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(DSPressableButtonStyle())
                                .accessibilityLabel("移除附件：\(file.fileName)")
                            }
                            .padding(.horizontal, DS.Space.sm)
                            .padding(.vertical, DS.Space.xs)
                            .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                    .strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline)
                            )
                            .dsElevation(.card)
                            .transition(reduceScrollMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                        }
                    }
                    .animation(reduceScrollMotion ? nil : DS.Motion.micro, value: attachedFiles.map(\.id))
                    .padding(.horizontal, DS.Space.s12)
                    .padding(.vertical, DS.Space.xs)
                }
                .background(DS.Color.surface.opacity(0.75))
            }
            if let ref = referencedBot {
                HStack(spacing: 8) {
                    Image(systemName: "quote.bubble.fill")
                        .font(.caption)
                        .foregroundStyle(DS.Color.statusThinking)
                    Text("引用会话：\(ref.name)")
                        .font(.caption)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        DSHaptics.impact(.soft)
                        withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) {
                            referencedBot = nil
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DS.Color.inkSecondary)
                    }
                    .buttonStyle(DSPressableButtonStyle())
                }
                .padding(.horizontal, DS.Space.md)
                .padding(.vertical, DS.Space.xs)
                .background(DS.Color.statusThinking.opacity(0.08))
                .transition(reduceScrollMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            VStack(spacing: 4) {
                TextField(
                    isPlanMode
                        ? "计划模式：描述目标，模型将先给出方案…"
                        : (host.isSessionStreaming(activeSessionId) ? "可排队或插话…" : "给 \(liveBot.name) 发消息…"),
                    text: $input,
                    axis: .vertical
                )
                .focused($composerFocused)
                .font(typography.composerFont)
                .lineLimit(1...5)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.top, 2)

                if ChatSessionMenu.spotlightQueryToken(input) == nil {
                let isBusyDrafting = host.isSessionStreaming(activeSessionId)
                    && (!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachedFiles.isEmpty)
                HStack(spacing: 2) {
                    Menu {
                        sessionActionGroups(ChatSessionMenu.composer(in: menuContext))
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(DS.Color.accent)
                            .frame(minWidth: 36, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .menuOrder(.fixed)
                    .accessibilityLabel("添加附件或引用")
                    if !isBusyDrafting {
                    Button {
                        guard !isLocked else { return }
                        if ChatSessionMenu.spotlightQueryToken(input) != nil {
                            if composerFocused { input = "" }
                            else { composerFocused = true }
                        } else if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            input = "/"
                            composerFocused = true
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text("/").font(.system(size: 13, weight: .semibold, design: .rounded).monospaced())
                            Text("命令").dsFont(.microBadge)
                        }
                        .foregroundStyle(DS.Color.accent)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 28)
                        .background(DS.Color.accent.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.accent.opacity(0.18), lineWidth: DS.Border.hairline))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressableButtonStyle())
                    .fixedSize(horizontal: !dynamicType.isAccessibilitySize, vertical: false)
                    .accessibilityLabel("打开会话指令")
                    .accessibilityHint("显示并筛选斜杠命令")
                    .disabled(!input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              && ChatSessionMenu.spotlightQueryToken(input) == nil)
                    // 2026-11-30 临时移除聊天输入框麦克风按钮，避免误触系统授权；
                    // 语音朗读等独立入口不受影响。

                    composerPermissionButton

                    // Task #5 & #3: Compact quick-action chips wired strictly to existing capabilities
                    Button {
                        guard !isLocked else { return }
                        withAnimation(reduceScrollMotion ? nil : DS.Motion.micro) { isPlanMode.toggle() }
                        DSHaptics.impact(.soft)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: isPlanMode ? "list.bullet.clipboard.fill" : "list.bullet.clipboard")
                                .font(.system(size: 11, weight: .semibold))
                            Text("计划").dsFont(.microBadge)
                        }
                        .foregroundStyle(isPlanMode ? DS.Color.onAccent : DS.Color.inkSecondary)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 28)
                        .background(isPlanMode ? DS.Color.accent : DS.Color.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressableButtonStyle())
                    .fixedSize(horizontal: !dynamicType.isAccessibilitySize, vertical: false)
                    .accessibilityLabel(isPlanMode ? "关闭计划模式" : "开启计划模式")
                    }

                    if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if let retryReqId = host.retryRequests[activeSessionId],
                           !host.submittingRetryIDs.contains(retryReqId) {
                            Button {
                                DSHaptics.impact(.light)
                                let sid = activeSessionId
                                Task { await host.retryModelStep(sessionId: sid, requestId: retryReqId) }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("重试")
                                        .dsFont(.microBadge)
                                }
                                .foregroundStyle(DS.Color.statusWarning)
                                .padding(.horizontal, 7)
                                .frame(minHeight: 28)
                                .background(DS.Color.statusWarning.opacity(0.12), in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(DSPressableButtonStyle())
                            .accessibilityLabel("重试中断的模型步骤")
                        } else if !host.isSessionStreaming(activeSessionId),
                                  let interrupted = sessionMessages.last,
                                  interrupted.role == "assistant",
                                  interrupted.incomplete == true {
                            Button {
                                DSHaptics.impact(.soft)
                                fillContinuationPrompt(after: interrupted)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "text.append")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("续写")
                                        .dsFont(.microBadge)
                                }
                                .foregroundStyle(DS.Color.accent)
                                .padding(.horizontal, 7)
                                .frame(minHeight: 28)
                                .background(DS.Color.accentSoft, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(DSPressableButtonStyle())
                            .accessibilityLabel("从检查点填入续写提示")
                        }
                    }

                    Spacer(minLength: 4)

                    composerModelButton

                    if host.isSessionStreaming(activeSessionId) {
                        let busyText = input.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !submittingSessionIDs.contains(activeSessionId),
                           ChatSessionMenu.exactCommand(input) == nil, !ChatSessionMenu.isPaletteTrigger(input),
                           !busyText.isEmpty || !attachedFiles.isEmpty {
                            Button {
                                let rawText = busyText
                                let queuedReference = referencesBySession[activeSessionId]?.sourceSessionID
                                let imagePaths = visionAttachmentPaths
                                guard imagePaths.count <= 6 else {
                                    actionStatus = "一条消息最多发送 6 张图片；请先移除多余图片。"
                                    return
                                }
                                let names = attachedFiles.map { $0.fileName }
                                let paths = attachedFiles.map(\.relativePath)
                                let payload = outgoingMessageText(rawText)
                                if host.enqueueMessage(
                                    sessionId: activeSessionId,
                                    text: payload,
                                    rawInputText: input,
                                    model: selectedModel,
                                    imagePaths: imagePaths,
                                    attachmentPaths: paths,
                                    attachments: names
                                ) != nil {
                                    input = ""
                                    actionStatus = ""
                                    attachedFiles.removeAll()
                                    if referencesBySession[activeSessionId]?.sourceSessionID == queuedReference { referencedBot = nil }
                                    DSHaptics.impact(.light)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("排队").dsFont(.microBadge)
                                }
                                .foregroundStyle(DS.Color.accent)
                                .padding(.horizontal, 7)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(DSPressableButtonStyle())
                            .accessibilityLabel("排队发送")
                            .accessibilityHint("当前回合成功后发送；可以取消排队")

                            if !busyText.isEmpty, attachedFiles.isEmpty, referencedBot == nil, !isPlanMode {
                                Button {
                                    DSHaptics.impact(.light)
                                    let sessionId = activeSessionId
                                    let owner = composerGeneration
                                    let raw = input
                                    let steerText = busyText
                                    Task {
                                        let steered = await host.steerActiveTurn(sessionId: sessionId, text: steerText)
                                        guard activeSessionId == sessionId, owner == composerGeneration else { return }
                                        if steered {
                                            if input == raw { input = "" }
                                        } else {
                                            actionStatus = "未确认插话，原回合仍在继续。请查看进度后再操作。"
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.turn.up.right")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text("插话").dsFont(.microBadge)
                                    }
                                    .foregroundStyle(DS.Color.statusWarning)
                                    .padding(.horizontal, 7)
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(DSPressableButtonStyle())
                                .accessibilityLabel("插话引导当前回合")
                                .accessibilityHint("把当前输入作为引导发送给正在运行的模型")
                            }
                        }
                        let session = activeSessionId
                        ChatStopButton(streamMetrics: host.liveStream(for: session).liveMetrics) {
                            Task { await host.abortActiveTurn(sessionId: session) }
                        }
                    } else {
                        let command = ChatSessionMenu.exactCommand(input)
                        let canSend = command.map {
                            ChatSessionMenu.entry($0, in: sessionMenuContext(ignoringCommand: true))?.enabled == true
                        } ?? (host.canSendChat && !ChatSessionMenu.isPaletteTrigger(input)
                            && !submittingSessionIDs.contains(activeSessionId)
                            && !(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachedFiles.isEmpty))
                        Button {
                            speechInput.stop()
                            let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !ChatSessionMenu.isPaletteTrigger(input),
                                  !text.isEmpty || !attachedFiles.isEmpty else { return }
                            if let action = ChatSessionMenu.exactCommand(input) {
                                dispatchSessionAction(action, fromCommand: true)
                                return
                            }
                            let imagePaths = visionAttachmentPaths
                            guard imagePaths.count <= 6 else {
                                actionStatus = "一条消息最多发送 6 张图片；请先移除多余图片。"
                                return
                            }
                            let payload = outgoingMessageText(text)
                            let sessionId = activeSessionId
                            let generation = composerGeneration
                            let raw = input
                            let sentAttachmentIDs = Set(attachedFiles.map(\.id))
                            let referenceID = referencesBySession[sessionId]?.sourceSessionID
                            let model = selectedModel
                            guard submittingSessionIDs.insert(sessionId).inserted else { return }
                            actionStatus = ""
                            DSHaptics.impact(.light)
                            followsLiveOutput = true
                            Task {
                                defer { submittingSessionIDs.remove(sessionId) }
                                guard await host.sendMessage(sessionId: sessionId, text: payload, model: model, imagePaths: imagePaths) else {
                                    if activeSessionId == sessionId, composerGeneration == generation {
                                        if let reason = host.streamErrorsBySession[sessionId], !reason.isEmpty {
                                            actionStatus = "未提交：\(reason)"
                                        } else {
                                            actionStatus = "消息未提交，文字和附件仍在当前输入框。"
                                        }
                                    }
                                    return
                                }
                                guard activeSessionId == sessionId, composerGeneration == generation else { return }
                                if input == raw { input = "" }
                                attachmentsBySession[sessionId]?.removeAll { sentAttachmentIDs.contains($0.id) }
                                if referencesBySession[sessionId]?.sourceSessionID == referenceID {
                                    referencesBySession.removeValue(forKey: sessionId)
                                }
                            }
                        } label: {
                            Image(systemName: command == nil ? "arrow.up" : "return")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(canSend ? DS.Color.onAccent : DS.Color.inkTertiary)
                                .frame(width: 30, height: 30)
                                .background(
                                    Circle()
                                        .fill(canSend ? DS.Color.accent : DS.Color.hairline)
                                )
                                .scaleEffect(canSend ? 1.0 : 0.94)
                                .animation(reduceScrollMotion ? nil : DS.Motion.micro, value: canSend)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(DSPressableButtonStyle(scale: 0.93))
                        .disabled(host.isSessionStreaming(activeSessionId) || historyChangeInFlight.contains(activeSessionId) || !canSend)
                        .accessibilityLabel(command == nil ? "发送消息" : "执行会话指令")
                    }
                }
                }
            }
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, 9)
            .background(composerFocused ? DS.Color.surfaceElevated : DS.Color.surface)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .strokeBorder(
                        composerFocused ? DS.Color.accent.opacity(0.48) : DS.Color.hairline,
                        lineWidth: composerFocused ? 1.0 : DS.Border.hairline
                    )
                    .animation(reduceScrollMotion ? nil : DS.Motion.micro, value: composerFocused)
            )
            .dsElevation(composerFocused ? .floating : .card)
            .padding(.horizontal, DS.Space.sm)
            .padding(.top, DS.Space.xs)
            .padding(.bottom, 2)
            .background(DS.Color.canvas)

            ChatSessionMetricsButton(
                streamMetrics: host.liveStream(for: activeSessionId).liveMetrics,
                metrics: host.telemetryBySession[activeSessionId],
                running: host.isSessionStreaming(activeSessionId),
                onOpen: { activeSheet = .statistics }
            )
            .padding(.bottom, DS.Space.s4)
            .background(DS.Color.canvas)
        }
    }

    func outgoingMessageText(_ text: String) -> String {
        let plan = isPlanMode ? "[计划模式：请先给出清晰的分步执行计划，待我确认后再执行任何修改操作]\n\n" : ""
        var reference = ""
        if !liveBot.isPrivate, let selected = referencesBySession[activeSessionId],
           let bot = host.bots.first(where: { $0.id == selected.bot.id && !$0.isPrivate }),
           host.resolveAddress(selected.sourceSessionID)?.botID == bot.id {
            let snippet = host.messages(for: selected.sourceSessionID).suffix(6).map { msg in
                "\(msg.role == "user" ? "用户" : bot.name): \(String(msg.content.prefix(600)))"
            }.joined(separator: "\n")
            if !snippet.isEmpty { reference = "[引用历史会话「\(bot.name)」]\n\(snippet)\n\n" }
        }
        let files = attachedFiles.map { $0.promptPrefix() }.joined()
        return plan + reference + files + (text.isEmpty ? "请查看我刚附加的工作区文件。" : text)
    }


    #if canImport(UIKit)
    func attachMarkedImage(_ marked: UIImage, sourceName: String) {
        let stem = (sourceName as NSString).deletingPathExtension
        do {
            let imported = try host.importMarkedImage(marked, preferredStem: stem.isEmpty ? "marked" : stem)
            attachedFiles.append(imported)
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                input = "请把红圈标注的位置修改为："
            }
            actionStatus = "已附加圈图标注图片：files/\(imported.relativePath)"
            DSHaptics.notify(.success)
        } catch {
            actionStatus = "保存标注图片失败：\(error.localizedDescription)"
        }
    }
    #endif

    static func attachmentIcon(for fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "bmp", "tif", "tiff":
            return "photo"
        case "pdf":
            return "doc.richtext"
        case "zip", "tar", "gz", "7z", "rar":
            return "doc.zipper"
        case "swift", "py", "js", "ts", "mjs", "json", "yaml", "yml", "xml", "html", "css", "sh", "sql", "c", "cpp", "go", "rs":
            return "chevron.left.forwardslash.chevron.right"
        case "doc", "docx", "pages", "rtf", "txt", "md", "csv", "xlsx", "pptx":
            return "doc.text"
        default:
            return "paperclip"
        }
    }

    func presentAttachmentPicker() {
        #if canImport(UIKit)
        guard !isLocked, !liveBot.isPrivate, !host.isSessionStreaming(activeSessionId) else { return }
        composerFocused = false
        let sessionId = activeSessionId
        let generation = composerGeneration
        NativeDocumentPicker.present(allowsMultipleSelection: true) { urls in
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                await Task.yield()
                guard !isLocked, composerGeneration == generation, activeSessionId == sessionId else { return }
                var addedCount = 0
                var lastError: String?
                for url in urls {
                    guard !isLocked, composerGeneration == generation, activeSessionId == sessionId else { return }
                    do {
                        let imported = try host.importFileToWorkspace(from: url)
                        if attachmentsBySession[sessionId]?.contains(where: { $0.relativePath == imported.relativePath }) != true {
                            attachmentsBySession[sessionId, default: []].append(imported)
                        }
                        addedCount += 1
                    } catch {
                        lastError = error.localizedDescription
                    }
                    await Task.yield()
                }
                guard !isLocked, composerGeneration == generation, activeSessionId == sessionId else { return }
                if addedCount > 0 {
                    actionStatus = addedCount == 1
                        ? "已附加：files/\(attachedFiles.last?.relativePath ?? "")"
                        : "已附加 \(addedCount) 个文件到工作区"
                    DSHaptics.notify(.success)
                } else if let lastError {
                    actionStatus = "附加失败：\(lastError)"
                    DSHaptics.notify(.error)
                }
            }
        }
        #else
        showFileImporter = true
        #endif
    }
}

struct LiveChatMetricsRow: View {
    @ObservedObject var stream: StreamingTurnState
    @ObservedObject private var liveMetrics: StreamingTurnState.LiveMetrics

    init(stream: StreamingTurnState) {
        self.stream = stream
        self._liveMetrics = ObservedObject(wrappedValue: stream.liveMetrics)
    }

    var body: some View {
        let activeThroughput = liveMetrics.phase == .generating || liveMetrics.phase == .thinking
        StreamingTurnTelemetry(startedAt: stream.startedAt, firstResponseMs: liveMetrics.firstTokenMs,
                               outputBytes: stream.contentByteCount, reasoningBytes: stream.reasoningByteCount,
                               bytesPerSecond: activeThroughput ? liveMetrics.bytesPerSecond : 0,
                               phase: liveMetrics.phase)
    }
}

struct StreamPhaseIndicatorDot: View {
    @ObservedObject var streamMetrics: StreamingTurnState.LiveMetrics

    private var color: Color {
        switch streamMetrics.phase {
        case .thinking: return DS.Color.statusThinking
        case .awaitingApproval, .cancelling: return DS.Color.statusWarning
        case .connecting, .preparingTool, .toolRunning, .generating: return DS.Color.statusRunning
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 5, height: 5)
            .accessibilityHidden(true)
    }
}

struct ChatStopButton: View {
    @ObservedObject var streamMetrics: StreamingTurnState.LiveMetrics
    let stop: () -> Void

    var body: some View {
        let stopping = streamMetrics.isCancelling
        Button {
            DSHaptics.impact(.medium)
            stop()
        } label: {
            ZStack {
                Circle()
                    .fill(stopping ? DS.Color.hairline : DS.Color.statusDanger.opacity(0.14))
                    .frame(width: 30, height: 30)
                    .overlay(
                        Circle()
                            .strokeBorder(stopping ? DS.Color.hairline : DS.Color.statusDanger.opacity(0.34), lineWidth: DS.Border.hairline)
                    )
                if stopping {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(DS.Color.inkTertiary)
                } else {
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(DS.Color.statusDanger)
                        .frame(width: 10, height: 10)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(DSPressableButtonStyle(scale: 0.93))
        .accessibilityLabel(stopping ? "正在停止" : "停止生成")
        .disabled(stopping)
    }
}
