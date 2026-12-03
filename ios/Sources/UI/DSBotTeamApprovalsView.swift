import SwiftUI

@MainActor
struct DSBotTeamApprovalsView: View {
    @ObservedObject var team: DSBotTeamModel
    @ObservedObject private var host = LocalAgentHost.shared
    @State private var selected: ReviewPresentation?

    private struct ReviewPresentation: Identifiable {
        let review: TeamReview
        let generation: UUID
        var id: String { review.id }
    }

    var body: some View {
        List {
            Section {
                Text("选择请求查看详情。打开页面或刷新不会替你批准、连接服务或发送邮件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            switch team.state {
            case .idle, .loading:
                ProgressView("正在读取待审批请求…")
            case .failed(let error):
                TeamRetryRow(message: error) { await team.refresh() }
            case .ready(let snapshot):
                if let reason = snapshot.readOnly {
                    Label(reason, systemImage: "lock").font(.footnote)
                }
                if snapshot.pending.isEmpty {
                    Label("暂无待审批请求", systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                } else {
                    Section("待处理") {
                        ForEach(snapshot.pending) { review in
                            Button {
                                selected = .init(review: review, generation: host.runtimeGeneration)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(review.heading, systemImage: review.symbol).font(.headline)
                                    Text(snapshot.bots.first { $0.id == review.owner }?.name ?? review.owner)
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .navigationTitle("团队审批")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: host.runtimeGeneration) { await team.refresh() }
        .refreshable { await team.refresh() }
        .sheet(item: $selected) { value in
            NavigationStack {
                TeamReviewDetail(team: team, review: value.review, runtime: value.generation)
            }
        }
    }
}

private extension TeamReview {
    var heading: String {
        switch kind {
        case .secret: return "密钥 · \(record.name ?? "未命名")"
        case .connector: return "连接器 · \(record.name ?? "未命名")"
        case .mail: return "邮件 · \(record.subject ?? "无主题")"
        case .tool: return "工具 · \(record.tool ?? "未命名")"
        }
    }

    var symbol: String {
        switch kind {
        case .secret: return "key"
        case .connector: return "link"
        case .mail: return "envelope"
        case .tool: return "checkmark.shield"
        }
    }
}

@MainActor
private struct TeamReviewDetail: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var team: DSBotTeamModel
    @ObservedObject private var host = LocalAgentHost.shared
    let review: TeamReview
    let runtime: UUID

    @State private var credential = ""
    @State private var submitting = false
    @State private var submitted = false
    @State private var notice: String?
    @State private var intent: Intent?
    @State private var operation: Task<Void, Never>?
    @State private var sheetEpoch = UUID()

    private struct Intent: Equatable {
        let label: String
        let decision: Choice
    }

    private enum Choice: Equatable { case approve, decline, credential }

    private var snapshot: TeamSnapshot? {
        if case .ready(let snapshot) = team.state { return snapshot }
        return nil
    }

    private var connector: TeamConnector? {
        snapshot?.connectors?.connectors?.first { $0.id == review.record.connectorId }
    }

    private var canAct: Bool {
        runtime == host.runtimeGeneration && !submitting && !submitted && team.busyReview == nil &&
        snapshot?.readOnly == nil && snapshot?.pending.contains(review) == true
    }

    var body: some View {
        Form {
            Section("核对请求") {
                field("请求方", snapshot?.bots.first { $0.id == review.owner }?.name ?? review.owner)
                if let roomId = review.record.roomId {
                    field("房间", snapshot?.rooms.first { $0.id == roomId }?.name ?? roomId)
                }
                field("用途", review.record.purpose)
                switch review.kind {
                case .secret:
                    field("密钥名", review.record.name)
                    if review.record.kind == "allow" {
                        Text("允许后，此 Bot 以后也可使用这项已保存的密钥。")
                    } else if review.record.kind == "fill" {
                        Text("新密钥仅授权给这个请求方。")
                    }
                case .connector:
                    field("连接器", review.record.name)
                    field("当前状态", connector?.state)
                case .mail:
                    field("发件账户", snapshot?.connectors?.mail?.accounts?.first {
                        $0.id == review.record.account
                    }?.address ?? review.record.account)
                    field("收件人", review.record.to)
                    field("抄送", review.record.cc)
                    field("密送", review.record.bcc)
                    field("主题", review.record.subject ?? "无主题")
                    field("正文", review.record.body ?? "无正文")
                    if review.record.hasMailAttachments {
                        let names = review.record.attachments ?? review.record.attachmentDetails?.compactMap(\.name) ?? []
                        field("附件", names.joined(separator: "\n"))
                        Text("原生审批不能发送含附件的邮件。请在 DSH 工作台打开并核对附件，再决定是否发送。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                case .tool:
                    field("工具", review.record.tool)
                    field("理由", review.record.reason)
                    field("详情", review.record.detail?.text)
                    field("参数", review.record.detail?.code)
                }
            }
            if let connector, let pending = connector.pending {
                Section("完成连接器登录") {
                    field("设备验证码", pending.userCode)
                    if let input = pending.url ?? pending.verificationUri,
                       let url = URL(string: input), url.scheme?.lowercased() == "https", url.host != nil,
                       url.user == nil, url.password == nil {
                        Link("打开服务商登录页", destination: url)
                        field("登录网站", url.host)
                    }
                    Button("刷新连接状态") { Task { await team.refresh() } }
                }
            }
            if let notice {
                Section { Text(notice).font(.footnote).textSelection(.enabled) }
            }
            if submitting {
                ProgressView("正在提交…")
            } else if !submitted {
                if canAct {
                    Section("处理此请求") {
                        actions
                    }
                } else {
                    Section { Text("当前请求不可处理。请刷新并重新核对。").foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle(review.heading)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("关闭") { dismiss() }.disabled(submitting)
            }
        }
        .interactiveDismissDisabled(submitting)
        .confirmationDialog(intent?.label ?? "确认处理", isPresented: Binding(
            get: { intent != nil },
            set: { if !$0 { intent = nil } }
        ), titleVisibility: .visible, presenting: intent) { action in
            Button(action.label, role: action.decision == .decline ? .destructive : nil) {
                submit(action.decision)
            }
            Button("返回核对", role: .cancel) { intent = nil }
        } message: { action in
            Text(confirmationScope(for: action.decision))
        }
        .onDisappear {
            sheetEpoch = UUID()
            operation?.cancel()
            operation = nil
            credential = ""
            intent = nil
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch review.kind {
        case .secret:
            if review.record.kind == "allow" {
                action("允许此 Bot 使用", .approve)
            } else if review.record.kind == "fill" {
                SecureField("输入密钥", text: $credential).textInputAutocapitalization(.never).autocorrectionDisabled()
                action("保存并仅授权此 Bot", .credential)
                    .disabled(credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            action("拒绝此请求", .decline)
        case .connector:
            if let connector {
                if connector.auth.kind == "none" {
                    action("连接服务", .approve)
                } else if connector.auth.kind == "oauth", connector.pending == nil {
                    action("发起服务商授权", .approve)
                    SecureField("或输入访问令牌", text: $credential).textInputAutocapitalization(.never).autocorrectionDisabled()
                    action("使用令牌连接", .credential)
                        .disabled(credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else if connector.auth.kind == "key" {
                    SecureField("输入连接密钥", text: $credential).textInputAutocapitalization(.never).autocorrectionDisabled()
                    action("使用密钥连接", .credential)
                        .disabled(credential.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Text("此连接器无法在这里配置，请使用 DSH 工作台。").font(.footnote)
            }
            action("拒绝此请求", .decline)
        case .mail:
            if !review.record.hasMailAttachments {
                action("按上述内容发送邮件", .approve)
                    .disabled((review.record.to ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            action("取消发送", .decline)
        case .tool:
            if review.record.answerable == true {
                action("仅允许本次", .approve)
                action("拒绝此请求", .decline)
            } else {
                Text("请在发起此请求的会话内处理。").font(.footnote)
            }
        }
    }

    private func action(_ label: String, _ choice: Choice) -> some View {
        Button(label, role: choice == .decline ? .destructive : nil) {
            intent = .init(label: label, decision: choice)
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder
    private func field(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }

    private func confirmationScope(for choice: Choice) -> String {
        switch (review.kind, choice) {
        case (.mail, .approve):
            let recipients = [review.record.to, review.record.cc, review.record.bcc]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "、")
            return "确认仅发送这封邮件给：\(recipients)。不会保存自动发送规则。"
        case (.mail, .decline):
            return "仅取消这一封邮件，不会发送。"
        case (.secret, .approve):
            return "授予发起请求的 Bot 后续使用此已保存密钥的权限。"
        case (.secret, .credential):
            return "保存这个密钥，仅发起请求的 Bot 可用。"
        case (.connector, .approve), (.connector, .credential):
            return "仅按这次选择请求连接此服务。服务商可能仍要求你完成登录或授权。"
        case (.tool, .approve):
            return "仅允许本次工具调用，不更改默认审批策略。"
        default:
            return "仅拒绝这一条请求，不会改变其他权限。"
        }
    }

    private func submit(_ choice: Choice) {
        guard canAct else { return }
        let answer: TeamDecision
        switch choice {
        case .approve: answer = .approve
        case .decline: answer = .decline
        case .credential: answer = .credential(credential)
        }
        let displayedConnector = connector
        let ticket = sheetEpoch
        credential = ""
        intent = nil
        submitting = true
        notice = nil
        operation = Task {
            defer {
                if ticket == sheetEpoch {
                    submitting = false
                    operation = nil
                }
            }
            do {
                let receipt = try await team.decide(review, decision: answer, displayedConnector: displayedConnector, generation: runtime)
                guard !Task.isCancelled, ticket == sheetEpoch, runtime == host.runtimeGeneration else { return }
                notice = receipt.message
                submitted = true
            } catch {
                guard !Task.isCancelled, ticket == sheetEpoch, runtime == host.runtimeGeneration else { return }
                if let failure = error as? TeamApprovalFailure, case .notSubmitted = failure {
                    notice = failure.localizedDescription
                } else {
                    notice = TeamApprovalFailure.outcomeUnknown.localizedDescription
                    submitted = true
                }
            }
            await team.refresh()
        }
    }
}
