import SwiftUI

@MainActor
public struct DSBotTeamHubView: View {
    @ObservedObject private var host = LocalAgentHost.shared
    @StateObject private var team: DSBotTeamModel

    public init() {
        _team = StateObject(wrappedValue: DSBotTeamModel(host: .shared))
    }

    public var body: some View {
        List {
            Section {
                NavigationLink {
                    DSBotTeamApprovalsView(team: team)
                } label: {
                    Label("审批中心", systemImage: "checkmark.shield")
                }
            }
            switch team.state {
            case .idle, .loading:
                ProgressView("正在读取团队…")
            case .failed(let error):
                TeamRetryRow(message: error) { await team.refresh() }
            case .ready(let snapshot):
                if let reason = snapshot.readOnly {
                    Label(reason, systemImage: "lock").font(.footnote)
                }
                Section("群聊房间") {
                    if snapshot.rooms.isEmpty { Text("暂无群聊房间").foregroundStyle(.secondary) }
                    ForEach(snapshot.rooms) { room in
                        NavigationLink {
                            DSBotRoomView(team: team, roomId: room.id)
                        } label: {
                            summary(room.name, preview: room.preview, icon: "person.3")
                        }
                    }
                }
                Section("团队 Bot") {
                    if snapshot.bots.isEmpty { Text("暂无团队 Bot").foregroundStyle(.secondary) }
                    ForEach(snapshot.bots) { bot in
                        NavigationLink {
                            TeamBotRoom(team: team, botId: bot.id)
                        } label: {
                            summary(bot.name, preview: bot.preview ?? bot.role, icon: "person.crop.circle")
                        }
                    }
                }
            }
        }
        .navigationTitle("团队群聊与审批")
        .refreshable { await team.refresh() }
        .task(id: host.runtimeGeneration) {
            team.invalidate()
            await team.refresh()
        }
    }

    private func summary(_ title: String, preview: String?, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                if let preview, !preview.isEmpty {
                    Text(preview).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        } icon: { Image(systemName: icon) }
    }
}

struct TeamRetryRow: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("重新加载") { Task { await retry() } }
                .buttonStyle(.borderless)
        }
    }
}

private struct TeamPollingKey: Equatable {
    let runtime: UUID
    let isActive: Bool
}

@MainActor
struct DSBotRoomView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var team: DSBotTeamModel
    @ObservedObject private var host = LocalAgentHost.shared
    let roomId: String

    @State private var phase: TeamLoad<TeamRoomPage> = .idle
    @State private var history = TeamRoomHistory()
    @State private var cadence = TeamPollCadence()
    @State private var historyLimitReached = false
    @State private var confirmHistoryReset = false
    @State private var loadedRuntime: UUID?
    @State private var paging: TeamRoomHistory.Gap?
    @State private var refreshing = false
    @State private var refreshError: String?
    @State private var pageError: (gap: TeamRoomHistory.Gap, message: String)?
    @State private var generation = UUID()
    @State private var action: Task<Void, Never>?
    @State private var actionId = UUID()
    @State private var draft = ""
    @State private var actionNotice: String?
    @State private var confirmStop = false
    @State private var scroller: ScrollRequest?
    @State private var rowCoordinates: [String: CGRect] = [:]
    private let latestAnchor = "team-room-tail"
    private let timelineSpace = "team-room-timeline"

    private struct ScrollRequest: Equatable {
        let token = UUID()
        let id: String
        let toBottom: Bool
    }

    private var room: TeamRoom? {
        if case .ready(let snapshot) = team.state { return snapshot.rooms.first { $0.id == roomId } }
        return nil
    }

    private var readOnly: Bool {
        if case .ready(let snapshot) = team.state { return snapshot.readOnly != nil || room == nil }
        return true
    }

    var body: some View {
        ScrollViewReader { scroll in
            timeline
                .refreshable { await loadLatest() }
                .coordinateSpace(name: timelineSpace)
                .onPreferenceChange(RoomRowFrames.self) { rowCoordinates = $0 }
                .onChange(of: scroller) { request in
                    guard let request else { return }
                    scroll.scrollTo(request.id, anchor: request.toBottom ? .bottom : .top)
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            let canSubmit = !readOnly && action == nil && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            VStack(spacing: 4) {
                if let actionNotice {
                    Text(actionNotice)
                        .font(.caption)
                        .foregroundStyle(DS.Color.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(DS.Color.hairline.opacity(0.8), lineWidth: DS.Border.hairline)
                        )
                        .padding(.horizontal, DS.Space.sm)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("发消息到这个房间…", text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .frame(minHeight: 34, alignment: .leading)
                        .padding(.leading, 4)
                        .accessibilityLabel("群聊消息")
                    Button {
                        DSHaptics.impact(.light)
                        submit()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(canSubmit ? DS.Color.onAccent : DS.Color.inkTertiary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(canSubmit ? DS.Color.accent : DS.Color.hairline))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DSPressableButtonStyle(scale: 0.93))
                    .disabled(!canSubmit)
                    .accessibilityLabel("发送群聊消息")
                }
                .padding(.horizontal, DS.Space.s12)
                .padding(.vertical, 6)
                .background {
                    RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                                .fill(ChatSurface.composer.opacity(0.68))
                        )
                }
                .overlay(
                    RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                        .strokeBorder(DS.Color.hairline.opacity(0.85), lineWidth: DS.Border.hairline)
                )
                .dsElevation(.card)
                .padding(.horizontal, DS.Space.sm)
                .padding(.top, 4)
                .padding(.bottom, 4)
            }
            .background(Color.clear)
        }
        .navigationTitle(room?.name ?? "团队房间")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    showLatest()
                } label: {
                    Label("跳到最新消息", systemImage: "arrow.down.to.line")
                }
                if case .ready(let page) = phase, page.running {
                    Button("停止房间任务") { confirmStop = true }
                        .disabled(readOnly || action != nil)
                }
            }
        }
        .confirmationDialog("停止这间房间正在运行的任务？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止房间任务", role: .destructive) {
                startAction { try await team.stop(roomId: roomId) }
            }
        }
        .confirmationDialog("从最新消息重新加载？", isPresented: $confirmHistoryReset, titleVisibility: .visible) {
            Button("重新加载") { resetHistory() }
        } message: {
            Text("只清空本页已加载的记录，不会删除任何消息。之后仍可加载更早的记录。")
        }
        .task(id: TeamPollingKey(runtime: host.runtimeGeneration, isActive: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            generation = UUID()
            let scope = generation
            let runtime = host.runtimeGeneration
            if loadedRuntime != runtime {
                loadedRuntime = runtime
                history = TeamRoomHistory()
                historyLimitReached = false
                cadence = TeamPollCadence()
                actionId = UUID()
                action?.cancel()
                action = nil
                pageError = nil
                rowCoordinates = [:]
                phase = .idle
            }
            paging = nil
            refreshing = false
            refreshError = nil
            while !Task.isCancelled, scope == generation {
                if !historyLimitReached { await loadLatest() }
                let active = history.latest?.running == true && !historyLimitReached
                do { try await Task.sleep(nanoseconds: cadence.intervalNanoseconds(activeWork: active)) } catch { return }
            }
        }
        .onDisappear {
            generation = UUID()
            refreshing = false
            paging = nil
            // An explicit send/stop is not replayed. A server may already have
            // accepted it if the screen disappears before its receipt arrives.
            actionId = UUID()
            action?.cancel()
            action = nil
        }
    }

    private var timeline: some View {
        List {
            if let notice = room?.notice, !notice.isEmpty {
                Section("房间公告") { Text(notice) }
            }
            if historyLimitReached { TeamHistoryLimitRow { confirmHistoryReset = true } }
            switch phase {
            case .idle, .loading:
                if !historyLimitReached { ProgressView("正在加载群聊…") }
            case .failed(let error): TeamRetryRow(message: error) { await loadLatest() }
            case .ready(let page):
                if let refreshError {
                    TeamRetryRow(message: refreshError) { await loadLatest() }
                }
                let entries = history.entries
                if entries.isEmpty {
                    Text("这间房间还没有消息").foregroundStyle(.secondary)
                }
                ForEach(entries) { entry in
                    switch entry {
                    case .load(let gap):
                        if let pageError, pageError.gap == gap {
                            TeamRetryRow(message: pageError.message) { await loadOlder(at: gap) }
                        } else {
                            Button(paging == gap ? "正在加载…" : "加载更早的消息") {
                                Task { await loadOlder(at: gap) }
                            }
                            .disabled(paging != nil || refreshing || historyLimitReached)
                        }
                    case .message(let item):
                        MeasuredTeamRow(item: item, rowID: entry.id, space: timelineSpace)
                    }
                }
                if page.running {
                    Label(page.speaking.map { "\(name(for: $0)) 正在回复" } ?? "团队正在处理", systemImage: "ellipsis.bubble")
                        .font(.footnote)
                }
                Color.clear.frame(height: 1).accessibilityHidden(true).id(latestAnchor)
            }
        }
        .listStyle(.plain)
    }

    private func startAction(jumpOnSuccess: Bool = false, _ work: @escaping () async throws -> Void) {
        guard action == nil, !readOnly else { return }
        let token = UUID()
        actionId = token
        let runtime = host.runtimeGeneration
        actionNotice = nil
        action = Task {
            defer { if token == actionId { action = nil } }
            do {
                try await work()
                guard token == actionId, runtime == host.runtimeGeneration else { return }
                await loadLatest()
                if jumpOnSuccess, token == actionId {
                    if historyLimitReached {
                        actionNotice = "消息已提交。请从最新消息重新加载，查看后续回复。"
                    } else { showLatest() }
                }
            } catch {
                guard !Task.isCancelled, token == actionId, runtime == host.runtimeGeneration else { return }
                actionNotice = "未能确认操作结果。请刷新核对后再试。\n\(error.localizedDescription)"
            }
        }
    }

    private func submit() {
        let original = draft
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        startAction(jumpOnSuccess: true) {
            try await team.send(text, to: roomId)
            if !Task.isCancelled, draft == original { draft = "" }
        }
    }

    private func loadLatest() async {
        guard !refreshing, paging == nil, !historyLimitReached else { return }
        refreshing = true
        let scope = generation
        let runtime = host.runtimeGeneration
        defer { if scope == generation { refreshing = false } }
        if case .idle = phase { phase = .loading }
        do {
            let page = try await team.roomPage(roomId)
            guard !Task.isCancelled, scope == generation, runtime == host.runtimeGeneration else { return }
            let hadMessages = history.entries.contains { $0.messageId != nil }
            guard preserveReadingAnchor({ $0.acceptLatest(page) }) else { return }
            cadence.succeeded()
            phase = .ready(page)
            refreshError = nil
            if !hadMessages, page.items.isEmpty == false { showLatest() }
        } catch {
            guard !Task.isCancelled, scope == generation, runtime == host.runtimeGeneration else { return }
            cadence.failed()
            if case .ready = phase {
                refreshError = error.localizedDescription
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func loadOlder(at gap: TeamRoomHistory.Gap) async {
        guard paging == nil, !refreshing, !historyLimitReached else { return }
        let scope = generation
        let runtime = host.runtimeGeneration
        paging = gap
        pageError = nil
        defer { if scope == generation { paging = nil } }
        do {
            let page = try await team.roomPage(roomId, cursor: gap.cursor)
            guard !Task.isCancelled, scope == generation, runtime == host.runtimeGeneration else { return }
            _ = preserveReadingAnchor { $0.acceptOlder(page, at: gap) }
        } catch {
            guard !Task.isCancelled, scope == generation, runtime == host.runtimeGeneration else { return }
            pageError = (gap, error.localizedDescription)
        }
    }

    private func preserveReadingAnchor(_ move: (inout TeamRoomHistory) -> Bool) -> Bool {
        let update = moveTranscript(&history, coordinates: rowCoordinates, move)
        guard update.accepted else { historyLimitReached = true; return false }
        if let target = update.anchor { scroller = .init(id: target, toBottom: false) }
        return true
    }

    private func resetHistory() {
        guard paging == nil, !refreshing else { return }
        history = TeamRoomHistory()
        historyLimitReached = false
        cadence.succeeded()
        pageError = nil
        rowCoordinates = [:]
        phase = .idle
        Task { await loadLatest() }
    }

    private func showLatest() {
        scroller = .init(id: latestAnchor, toBottom: true)
    }

    private func name(for id: String) -> String {
        if case .ready(let snapshot) = team.state, let name = snapshot.bots.first(where: { $0.id == id })?.name { return name }
        return "团队成员"
    }

}

private struct RoomRowFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

private struct MeasuredTeamRow: View {
    let item: TeamRoomItem
    let rowID: String
    let space: String

    var body: some View {
        TeamRoomRow(item: item)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(key: RoomRowFrames.self,
                                           value: [rowID: geometry.frame(in: .named(space))])
                }
            }
            .id(rowID)
    }
}

private func moveTranscript(_ history: inout TeamRoomHistory, coordinates: [String: CGRect],
                            _ move: (inout TeamRoomHistory) -> Bool) -> (accepted: Bool, anchor: String?) {
    let before = history.entries.compactMap(\.messageId)
    let anchor = coordinates.filter { $0.value.maxY > 0 && $0.value.minY.isFinite }
        .min {
            if $0.value.minY == $1.value.minY { return $0.key < $1.key }
            return $0.value.minY < $1.value.minY
        }?.key
    guard move(&history) else { return (false, nil) }
    guard let anchor else { return (true, nil) }
    return (true, TeamRoomHistory.readingTarget(anchor: anchor, before: before,
                                                after: history.entries.compactMap(\.messageId)))
}

private struct TeamHistoryLimitRow: View {
    let reset: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("本页已达到消息数量或内容大小上限，暂停自动刷新。已加载的消息仍可阅读；若重新加载后仍达上限，请到 DSH 工作台查看。")
                .font(.footnote).foregroundStyle(.secondary)
            Button("从最新消息重新加载", action: reset).buttonStyle(.borderless)
        }
    }
}

private struct TeamRoomRow: View {
    let item: TeamRoomItem

    private var heading: String {
        if item.kind == "user" { return "你" }
        if let name = item.name, !name.isEmpty { return name }
        return item.kind == "event" ? "房间事件" : "团队成员"
    }

    private var eventName: String? {
        guard let event = item.event else { return nil }
        switch event {
        case "schedule": return "定时提醒"
        case "approval": return "等待审批"
        case "working": return "正在处理"
        case "failed", "helper-failed": return "处理失败"
        case "done": return "处理完成"
        case "paused": return "已暂停"
        case "missed": return "未回复"
        case "stopped": return "已停止"
        case "goal": return "目标更新"
        case "folder": return "工作目录更新"
        default: return event
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(heading).font(.subheadline.bold())
                if let eventName { Text(eventName).font(.caption).foregroundStyle(.secondary) }
                if item.live == true { Text("进行中").font(.caption).foregroundStyle(.secondary) }
                Spacer(minLength: 4)
                if let time = item.time, time.isFinite, time > 0 {
                    Text(Date(timeIntervalSince1970: time / 1000), style: .time)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if let text = item.text, !text.isEmpty {
                DSMarkdownText(text)
                    .textSelection(.enabled)
            }
            if let images = item.images, images > 0 {
                Label("\(images) 张图片（请在 DSH 工作台打开原图）", systemImage: "photo.on.rectangle")
                    .font(.footnote)
            }
            if let code = item.code, !code.isEmpty {
                Text(code).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

@MainActor
private struct TeamBotRoom: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var team: DSBotTeamModel
    @ObservedObject private var host = LocalAgentHost.shared
    let botId: String
    @State private var phase: TeamLoad<TeamRoomPage> = .idle
    @State private var history = TeamRoomHistory()
    @State private var cadence = TeamPollCadence()
    @State private var historyLimitReached = false
    @State private var confirmHistoryReset = false
    @State private var loadedRuntime: UUID?
    @State private var rowCoordinates: [String: CGRect] = [:]
    @State private var anchorChange: AnchorChange?
    @State private var gapError: (gap: TeamRoomHistory.Gap, message: String)?
    private let timelineSpace = "team-bot-timeline"

    private struct AnchorChange: Equatable {
        let id: String
        let token = UUID()
    }
    @State private var draft = ""
    @State private var notice: String?
    @State private var updating = false
    @State private var sendTask: Task<Void, Never>?
    @State private var sendTicket = UUID()
    private var busy: Bool { sendTask != nil }
    @State private var epoch = UUID()

    private var bot: TeamBot? {
        if case .ready(let snapshot) = team.state { return snapshot.bots.first { $0.id == botId } }
        return nil
    }

    private var canSend: Bool {
        if case .ready(let snapshot) = team.state { return bot != nil && snapshot.readOnly == nil }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                List {
                    if historyLimitReached { TeamHistoryLimitRow { confirmHistoryReset = true } }
                    switch phase {
                    case .idle, .loading:
                        if !historyLimitReached { ProgressView("正在读取 Bot 对话…") }
                    case .failed(let message): TeamRetryRow(message: message) { await load() }
                    case .ready:
                        let entries = history.entries
                        if entries.isEmpty { Text("还没有消息").foregroundStyle(.secondary) }
                        ForEach(entries) { entry in
                            switch entry {
                            case .load(let gap):
                                if let gapError, gapError.gap == gap {
                                    TeamRetryRow(message: gapError.message) { await load(gap) }
                                } else {
                                    Button("加载更早的消息") { Task { await load(gap) } }.disabled(updating || historyLimitReached)
                                }
                            case .message(let item):
                                MeasuredTeamRow(item: item, rowID: entry.id, space: timelineSpace)
                            }
                        }
                    }
                }
                .coordinateSpace(name: timelineSpace)
                .onPreferenceChange(RoomRowFrames.self) { rowCoordinates = $0 }
                .onChange(of: anchorChange) { change in
                    if let change { scroll.scrollTo(change.id, anchor: .top) }
                }
                .refreshable { await load() }
            }
            if let notice { Text(notice).font(.footnote).padding(6) }
            HStack {
                TextField("发消息给这个 Bot", text: $draft, axis: .vertical).lineLimit(1...5)
                Button("发送") { send() }.buttonStyle(.borderedProminent)
                    .disabled(!canSend || busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
        .navigationTitle(bot?.name ?? "团队 Bot")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("从最新消息重新加载？", isPresented: $confirmHistoryReset, titleVisibility: .visible) {
            Button("重新加载") { resetHistory() }
        } message: {
            Text("只清空本页已加载的记录，不会删除任何消息。之后仍可加载更早的记录。")
        }
        .task(id: TeamPollingKey(runtime: host.runtimeGeneration, isActive: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            epoch = UUID()
            updating = false
            let runtime = host.runtimeGeneration
            if loadedRuntime != runtime {
                loadedRuntime = runtime
                history = TeamRoomHistory()
                historyLimitReached = false
                cadence = TeamPollCadence()
                cancelSend()
                rowCoordinates = [:]
                gapError = nil
                notice = nil
                phase = .idle
            }
            let ticket = epoch
            while !Task.isCancelled, ticket == epoch {
                if !historyLimitReached { await load() }
                do { try await Task.sleep(nanoseconds: cadence.intervalNanoseconds(activeWork: busy)) } catch { return }
            }
        }
        .onDisappear {
            epoch = UUID()
            updating = false
            cancelSend()
        }
    }

    private func send() {
        guard canSend, !busy else { return }
        let original = draft
        let value = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let ticket = UUID()
        sendTicket = ticket
        let runtime = host.runtimeGeneration
        sendTask = Task {
            defer { if ticket == sendTicket { sendTask = nil } }
            do {
                guard !Task.isCancelled, ticket == sendTicket, runtime == host.runtimeGeneration else { return }
                try await team.send(value, to: botId)
                guard !Task.isCancelled, ticket == sendTicket, runtime == host.runtimeGeneration else { return }
                if draft == original { draft = "" }
                notice = nil
                await load()
                if !Task.isCancelled, ticket == sendTicket, runtime == host.runtimeGeneration, historyLimitReached {
                    notice = "消息已提交。请从最新消息重新加载，查看后续回复。"
                }
            } catch {
                guard !Task.isCancelled, ticket == sendTicket, runtime == host.runtimeGeneration else { return }
                notice = "未能确认发送结果。请刷新核对后再试。\n\(error.localizedDescription)"
            }
        }
    }

    private func cancelSend() {
        sendTicket = UUID()
        sendTask?.cancel()
        sendTask = nil
    }

    private func resetHistory() {
        guard !updating else { return }
        history = TeamRoomHistory()
        historyLimitReached = false
        cadence.succeeded()
        gapError = nil
        rowCoordinates = [:]
        phase = .idle
        Task { await load() }
    }

    private func load(_ gap: TeamRoomHistory.Gap? = nil) async {
        guard !updating, !historyLimitReached else { return }
        let ticket = epoch
        let runtime = host.runtimeGeneration
        updating = true
        if gap != nil { gapError = nil }
        defer { if ticket == epoch { updating = false } }
        if case .idle = phase { phase = .loading }
        do {
            let page = try await team.botPage(botId, cursor: gap?.cursor, botName: bot?.name)
            guard !Task.isCancelled, ticket == epoch, runtime == host.runtimeGeneration else { return }
            let update = moveTranscript(&history, coordinates: rowCoordinates, { updated in
                if let gap { return updated.acceptOlder(page, at: gap) }
                return updated.acceptLatest(page)
            })
            guard update.accepted else { historyLimitReached = true; return }
            if let target = update.anchor { anchorChange = .init(id: target) }
            if gap == nil {
                cadence.succeeded()
                phase = .ready(page)
            }
        } catch {
            guard !Task.isCancelled, ticket == epoch, runtime == host.runtimeGeneration else { return }
            if let gap { gapError = (gap, error.localizedDescription) }
            else {
                cadence.failed()
                if case .ready = phase { notice = error.localizedDescription }
                else { phase = .failed(error.localizedDescription) }
            }
        }
    }
}
