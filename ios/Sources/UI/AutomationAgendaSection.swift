import SwiftUI

public struct AutomationTaskRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let prompt: String
    public let repeatRule: String
    public let nextRunAt: Int64
    public var enabled: Bool
}

public struct AutomationExecutionRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let taskId: String
    public let status: String // "success" | "failed" | "missed" | "unconfirmed"
    public let outputSummary: String
    public let errorMessage: String?
    public let executedAt: Int64

    var displayStatus: String {
        // Earlier versions wrote these fixed messages without a confirmed execution.
        if status == "success" &&
            (outputSummary.hasPrefix("Triggered scheduled task \"") || outputSummary == "手动重试已重新投递执行") {
            return "unconfirmed"
        }
        return status
    }

    var displayLabel: String {
        switch displayStatus {
        case "success": return "执行成功"
        case "failed": return "执行失败"
        case "missed": return "到期未执行"
        default: return "执行结果未确认"
        }
    }
}

/// Scheduled task creation, agenda, execution records, and acknowledgment.
public struct AutomationAgendaSection: View {
    @ObservedObject var host: LocalAgentHost
    @Environment(\.scenePhase) private var scenePhase
    let botId: String

    @State private var agendaScope = "today"
    @State private var tasks: [AutomationTaskRecord] = []
    @State private var executions: [AutomationExecutionRecord] = []
    @State private var unreadFailures: [AutomationExecutionRecord] = []
    @State private var showCreateSheet = false
    @State private var newTitle = ""
    @State private var newPrompt = ""
    @State private var newRepeat = "daily"
    @State private var newRunDate = Date().addingTimeInterval(3600)
    @State private var statusBanner: String?
    @State private var creationError: String?
    @State private var isCreating = false

    public init(host: LocalAgentHost, botId: String) {
        self.host = host
        self.botId = botId
    }

    public var body: some View {
        Group {
            // Unread failure alert banner
            if !unreadFailures.isEmpty {
                Section("执行异常提醒（\(unreadFailures.count)）") {
                    ForEach(unreadFailures) { fail in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(DSTheme3.dangerCrimson)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(fail.displayLabel).font(.caption.weight(.semibold))
                                    if let message = fail.errorMessage {
                                        Text(message).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                            }
                            HStack(spacing: DSTheme3.s8) {
                                DSActionButton("知道了", variant: .ghost) {
                                    Task {
                                        await host.acknowledgeAutomationFailure(execId: fail.id)
                                        await reload()
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Today / This Week Agenda
            Section {
                Picker("日程范围", selection: $agendaScope) {
                    Text("今天待执行").tag("today")
                    Text("本周待执行").tag("week")
                }
                .pickerStyle(.segmented)
                .onChange(of: agendaScope) { _ in
                    Task { await reload() }
                }

                if tasks.isEmpty {
                    Text("当前时间窗内暂无待执行定时任务")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tasks) { task in
                        HStack(spacing: DSTheme3.s12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(task.title).font(.subheadline.weight(.semibold))
                                Text(task.prompt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                Text("重复：\(task.repeatRule) · 下次 \(Date(timeIntervalSince1970: Double(task.nextRunAt) / 1000.0).formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(DSTheme3.brandAdaptive)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { task.enabled },
                                set: { next in
                                    DSHaptics.impact(.soft)
                                    Task {
                                        await host.toggleAutomationTask(taskId: task.id, enabled: next)
                                        await reload()
                                    }
                                }
                            ))
                            .labelsHidden()
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task {
                                    await host.deleteAutomationTask(taskId: task.id)
                                    await reload()
                                }
                            } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                }

                DSActionButton("新建定时任务", icon: "calendar.badge.plus", variant: .prominent) {
                    creationError = nil
                    showCreateSheet = true
                }
                DSActionButton("刷新日程", icon: "arrow.clockwise", variant: .ghost) {
                    Task { await reload() }
                }
            } header: {
                Text("自动化日程视图")
            } footer: {
                Text("此议程记录任务到期状态，不会自行发送 Agent 请求。应用挂起时不会持续检查；恢复后可查看记录。")
            }

            // A due slot is not a confirmed run, especially while iOS suspends the app.
            Section("最近执行记录（\(executions.count)）") {
                if executions.isEmpty {
                    Text("暂无执行记录").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(executions.prefix(15)) { rec in
                        HStack(spacing: DSTheme3.s8) {
                            Image(systemName: rec.displayStatus == "success" ? "checkmark.circle.fill" :
                                    (rec.displayStatus == "failed" ? "xmark.circle.fill" : "clock.badge.exclamationmark"))
                                .foregroundStyle(rec.displayStatus == "success" ? DSTheme3.activeTeal : DSTheme3.dangerCrimson)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.displayLabel).font(.caption.weight(.semibold))
                                let detail = rec.displayStatus == "unconfirmed"
                                    ? (rec.errorMessage ?? "旧版记录没有实际执行回执。")
                                    : (rec.errorMessage ?? rec.outputSummary)
                                if !detail.isEmpty {
                                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Text(Date(timeIntervalSince1970: Double(rec.executedAt) / 1000.0).formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }
            }

            if let statusBanner {
                Section { Text(statusBanner).font(.caption).foregroundStyle(DSTheme3.activeTeal) }
            }
        }
        .sheet(isPresented: $showCreateSheet) {
            NavigationStack {
                Form {
                    TextField("任务名称（如：每日晨报汇总）", text: $newTitle)
                    TextField("任务计划内容", text: $newPrompt, axis: .vertical)
                        .lineLimit(3...5)
                    Picker("重复规则", selection: $newRepeat) {
                        Text("仅一次").tag("once")
                        Text("每天").tag("daily")
                        Text("工作日").tag("weekdays")
                        Text("每周").tag("weekly")
                    }
                    DatePicker("首次到期时间", selection: $newRunDate)
                    if let creationError {
                        Text(creationError)
                            .font(.caption)
                            .foregroundStyle(DSTheme3.dangerCrimson)
                    }
                }
                .navigationTitle("新建定时任务")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showCreateSheet = false }
                            .disabled(isCreating)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isCreating ? "提交中…" : "创建") {
                            let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            let p = newPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !isCreating, !t.isEmpty, !p.isEmpty else { return }
                            isCreating = true
                            creationError = nil
                            Task {
                                defer { isCreating = false }
                                guard await host.createAutomationTask(
                                    botId: botId,
                                    title: t,
                                    prompt: p,
                                    repeatRule: newRepeat,
                                    nextRunAtMs: Int64(newRunDate.timeIntervalSince1970 * 1000.0)
                                ) else {
                                    creationError = "未收到创建回执，输入已保留。请先刷新议程，确认是否已创建后再重试。"
                                    DSHaptics.notify(.error)
                                    return
                                }
                                newTitle = ""; newPrompt = ""
                                showCreateSheet = false
                                await reload()
                                statusBanner = "已保存计划「\(t)」"
                                DSHaptics.notify(.success)
                            }
                        }
                        .disabled(isCreating)
                    }
                }
            }
            .interactiveDismissDisabled(isCreating)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await reload() }
        }
    }

    private func reload() async {
        let scope = agendaScope
        let agenda = await host.fetchAutomationAgenda(scope: scope, botId: botId)
        let history = await host.listAutomationExecutions()
        let alerts = await host.listUnreadAutomationFailures()
        guard !Task.isCancelled, scope == agendaScope else { return }
        tasks = agenda
        executions = history
        unreadFailures = alerts
    }
}
