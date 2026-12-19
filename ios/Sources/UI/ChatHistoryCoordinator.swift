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

/// A-3: Extracted ChatView history mutation confirmations, markdown export, compact, and continuation coordinator.
struct ChatHistoryChange {
    enum Kind {
        case clear, rewind, regenerate, deleteMessage(String), editMessage(String), privateExport
    }

    let kind: Kind
    let sessionID: String
    let lastMessageID: String?
    let topic: String

    var title: String {
        switch kind {
        case .clear: return "清空「\(topic)」？"
        case .rewind: return "撤回「\(topic)」的上一轮？"
        case .regenerate: return "重新生成最新回复？"
        case .deleteMessage: return "删除此处及后续对话？"
        case .editMessage: return "从这里重写？"
        case .privateExport: return "导出私密记录？"
        }
    }

    var explanation: String {
        switch kind {
        case .clear: return "删除当前话题的全部会话记录，其他话题不受影响。"
        case .rewind: return "截断上一轮，将原问题放回输入框，不会自动发送。"
        case .regenerate: return "截断上一轮后重新发送原问题。若只想继续中断的模型步骤，请使用「文字重试」（不会调用工具）。"
        case .deleteMessage: return "从这条消息起截断会话记录，无法撤销。"
        case .editMessage: return "删除从这条消息开始的历史，把原文放回输入框，不会自动发送。"
        case .privateExport: return "把当前已加载的私密记录交给系统分享表单。取消不会写入文件。"
        }
    }

    var confirmLabel: String {
        switch kind {
        case .clear: return "清空话题"
        case .rewind: return "撤回并回填"
        case .regenerate: return "确认重新生成"
        case .deleteMessage: return "删除此处及后续"
        case .editMessage: return "截断并回填"
        case .privateExport: return "确认导出私密内容"
        }
    }
}

extension ChatView {
    func requestHistoryChange(_ kind: ChatHistoryChange.Kind) {
        guard !isLocked, !host.isSessionStreaming(activeSessionId),
              !historyChangeInFlight.contains(activeSessionId) else { return }
        pendingHistoryChange = .init(kind: kind, sessionID: activeSessionId,
                                    lastMessageID: sessionMessages.last?.id, topic: activeThread.title)
    }

    func confirmHistoryChange(_ request: ChatHistoryChange) {
        pendingHistoryChange = nil
        let session = request.sessionID
        guard session == activeSessionId, !isLocked, !host.isSessionStreaming(session),
              sessionMessages.last?.id == request.lastMessageID else {
            actionStatus = "会话状态已经变化，请重新核对后操作。"
            return
        }
        let generation = composerGeneration
        let model = selectedModel
        Task {
            guard activeSessionId == session, composerGeneration == generation, !isLocked,
                  !host.isSessionStreaming(session), sessionMessages.last?.id == request.lastMessageID,
                  historyChangeInFlight.insert(session).inserted else { return }
            defer { historyChangeInFlight.remove(session) }
            switch request.kind {
            case .privateExport:
                performSessionMarkdownExport()
            case .clear:
                let cleared = await host.clearSession(session)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                actionStatus = cleared ? "已清空当前话题。" : "未确认清空记录，请刷新核对后再试。"
            case .rewind:
                guard !menuContext.hasDraft else {
                    actionStatus = "输入框还有内容，请先发送或清空，再撤回上一轮。"
                    return
                }
                let draftBefore = input
                let previous = await host.rewindLastTurn(sessionId: session)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                if let previous {
                    if input == draftBefore {
                        input = previous
                        actionStatus = "已撤回上一轮并回填原问题，未发送。"
                    } else {
                        // Preserve edits typed while the operation was in flight.
                        input = previous + "\n" + input
                        actionStatus = "已撤回上一轮。原问题放在现有输入内容之前，未发送。"
                    }
                    composerFocused = true
                } else {
                    actionStatus = "未撤回，可能没有可撤回的记录。"
                }
            case .regenerate:
                await host.regenerateLastReply(sessionId: session, model: model)
            case .deleteMessage(let id):
                let removed = await host.deleteMessage(sessionId: session, messageId: id)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                if !removed { actionStatus = "未确认删除记录，请刷新并核对后再试。" }
            case .editMessage(let id):
                guard !menuContext.hasDraft,
                      let original = sessionMessages.first(where: { $0.id == id && $0.role == "user" }),
                      original.historyPreview != true else { return }
                let draftBefore = input
                let removed = await host.deleteMessage(sessionId: session, messageId: id)
                guard activeSessionId == session, composerGeneration == generation, !isLocked else { return }
                guard removed else {
                    actionStatus = "没有收到截断回执，输入框未改变。"
                    return
                }
                input = input == draftBefore ? original.content : original.content + "\n" + input
                composerFocused = true
                actionStatus = "原消息已回填，未发送。"
            }
        }
    }


    func clearThreadSession(_ session: String) async -> Bool {
        guard historyChangeInFlight.insert(session).inserted else { return false }
        defer { historyChangeInFlight.remove(session) }
        return await host.clearSession(session)
    }


    func fillContinuationPrompt(after message: ChatMessageItem?) {
        guard input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            actionStatus = "输入框已有文字，不会覆盖。"
            return
        }
        guard let message, message.sessionId == activeSessionId,
              message.role == "assistant" || message.role == "user" else { return }
        let timeline = currentTimelineSnapshot
        let toolIDs = ChatContinuationCheckpoint.toolIDs(for: message.checkpointTurn, in: timeline.sessionActivities)
        let sessionActs = ChatTimelineOrdering.ordered(timeline.sessionActivities.filter { toolIDs.contains($0.id) }) {
            .init(id: $0.id, sequence: $0.callSequence ?? $0.sequence, timestamp: $0.timestamp)
        }
        let completedSteps = sessionActs.filter { $0.phase == "completed" }.suffix(8)
        let failedStep = sessionActs.last { ($0.phase == "error" || $0.phase == "failed") && !$0.wasBlockedByTextOnlyRetry }
        let notExecutedStep = sessionActs.last(where: \.wasBlockedByTextOnlyRetry)
        var checkpointLines: [String] = []
        if !completedSteps.isEmpty {
            checkpointLines.append("本轮工具回执（仅表示工具返回成功，不能单独证明目标已验证）：")
            for act in completedSteps {
                let target = act.fileSummary.map { " (\($0))" } ?? ""
                let dur = act.formattedDuration.map { " · \($0)" } ?? ""
                checkpointLines.append("- \(act.displayLabel)\(target)\(dur)")
            }
        }
        let unknownSteps = sessionActs.filter { $0.phase == "unknown" }
        if !unknownSteps.isEmpty {
            let names = unknownSteps.suffix(3).map { $0.displayLabel }.joined(separator: "、")
            checkpointLines.append("本轮有 \(unknownSteps.count) 项未收到执行回执（\(names)），请先只读核验，避免重复执行。")
        }
        if let failedStep {
            let target = failedStep.fileSummary.map { " (\($0))" } ?? ""
            checkpointLines.append("本轮曾失败的步骤（请核实是否已恢复）：\(failedStep.displayLabel)\(target)")
        }
        if let notExecutedStep {
            let target = notExecutedStep.fileSummary.map { " (\($0))" } ?? ""
            checkpointLines.append("本轮有工具被安全文字重试拦截、没有执行：\(notExecutedStep.displayLabel)\(target)")
        }
        let checkpointBlock = checkpointLines.isEmpty ? "" : "\n" + checkpointLines.joined(separator: "\n") + "\n"
        let checkpointInstruction = "请先按需核对工具回执与实际状态；不要把成功回执等同于目标已验证，也不要重复已确认的副作用。"

        if message.role == "assistant" {
            let hasReasoningOnly = message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !message.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasReasoningOnly {
                input = "上一轮有思考但未生成正文。请基于当前会话上下文，直接给出精简答复；如需操作，先列明待核实事项。\(checkpointBlock)\(checkpointInstruction)"
            } else {
                input = "手动续写（新回合，不恢复原执行）。请根据当前会话上下文，从最近进度继续回答；先核实未确认结果，避免重复副作用。\(checkpointBlock)\(checkpointInstruction)"
            }
        } else {
            input = "手动续写（新回合，不恢复原执行）。请根据当前会话上下文继续处理原问题；先核实未确认结果，避免重复副作用。\(checkpointBlock)\(checkpointInstruction)"
        }
        composerFocused = true
        actionStatus = "请核对续写提示和已执行的操作，再手动发送。"
    }


    func performSessionMarkdownExport() {
        let threadSuffix = activeThread.isDefault ? "" : "（\(activeThread.title)）"
        var lines: [String] = ["# \(liveBot.name)\(threadSuffix) · 会话日志导出", ""]
        for msg in sessionMessages {
            let roleTitle = msg.role == "user" ? "用户" : liveBot.name
            lines.append("## \(roleTitle)")
            if !msg.reasoning.isEmpty {
                lines.append("<details><summary>思考过程</summary>\n\n\(msg.reasoning)\n\n</details>")
            }
            lines.append(msg.content)
            lines.append("")
        }
        let sessionActivities = host.dshToolActivities.filter { $0.sessionId == activeSessionId }
        if !sessionActivities.isEmpty {
            lines.append("## 执行轨迹（\(sessionActivities.count) 步）")
            for (idx, act) in sessionActivities.enumerated() {
                let dur = act.formattedDuration ?? "—"
                lines.append("- **#\(idx + 1) \(act.displayLabel)** (`\(act.phase)`, \(dur)) \(act.fileSummary ?? "")")
            }
        }
        let body = lines.joined(separator: "\n")
        let safeName = liveBot.name.replacingOccurrences(of: "/", with: "_")
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName)-session-\(Int(Date().timeIntervalSince1970)).md")
        guard (try? body.write(to: dest, atomically: true, encoding: .utf8)) != nil else { return }
        #if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.first(where: { $0.activationState == .foregroundActive })?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var presenter = root
        while let next = presenter?.presentedViewController { presenter = next }
        guard let presenter else {
            try? FileManager.default.removeItem(at: dest)
            return
        }
        let sheet = UIActivityViewController(activityItems: [dest], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = presenter.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY - 60, width: 1, height: 1)
        sheet.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: dest)
        }
        presenter.present(sheet, animated: true)
        #else
        try? FileManager.default.removeItem(at: dest)
        #endif
    }

    func runCompactCommand() {
        guard !isLocked, !host.isSessionStreaming(activeSessionId), !sessionMessages.isEmpty else { return }
        let targetId = activeSessionId
        let generation = composerGeneration
        actionStatus = "正在执行 DSH 上下文压缩 (/compact)…"
        Task {
            do {
                let output = try await host.executeSlashCommand(sessionId: targetId, commandLine: "/compact")
                guard activeSessionId == targetId, composerGeneration == generation else { return }
                actionStatus = output.isEmpty ? "上下文压缩完成。" : output
                DSHaptics.notify(.success)
            } catch {
                guard activeSessionId == targetId, composerGeneration == generation, !isLocked else { return }
                actionStatus = "上下文压缩失败：\(error.localizedDescription)"
                DSHaptics.notify(.error)
            }
        }
    }

}
