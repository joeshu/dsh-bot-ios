import SwiftUI

public enum TerminalThemeMode: String, CaseIterable, Identifiable, Sendable {
    case dark = "深色"
    case light = "浅色"
    case highContrast = "高对比"
    public var id: String { rawValue }

    var backgroundColor: Color {
        switch self {
        case .dark: return Color(red: 0.055, green: 0.075, blue: 0.118)
        case .light: return Color(red: 0.976, green: 0.980, blue: 0.988)
        case .highContrast: return .black
        }
    }

    var foregroundColor: Color {
        switch self {
        case .dark: return Color(red: 0.89, green: 0.93, blue: 0.98)
        case .light: return Color(red: 0.06, green: 0.09, blue: 0.16)
        case .highContrast: return Color(red: 0.0, green: 1.0, blue: 0.52)
        }
    }
}

public struct TerminalTabSession: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var cwd: String
    public var outputLines: [String]
}

public struct TerminalHistoryItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let command: String
    public let cwd: String
    public var isFavorite: Bool
}

public enum TerminalViewMode: String, CaseIterable, Identifiable, Sendable {
    case command = "命令模式"
    case interactivePTY = "交互 PTY"
    public var id: String { rawValue }
}

/// Batch 2 — Feature 1: Full-screen multi-tab iSH ARM64 Terminal Workspace
/// with theme/font customization, command history & favorites, inline SwiftTerm interactive PTY switch,
/// live streaming output, real Ctrl+C cancellation, and bidirectional WorkspaceFilesView linkage.
public struct TerminalWorkspaceView: View {
    public static let maxScrollbackLines = 2_000

    @ObservedObject var host: LocalAgentHost
    let initialDirectory: String?

    @State private var viewMode: TerminalViewMode = .command
    @State private var tabs: [TerminalTabSession] = [
        TerminalTabSession(id: "ish-1", title: "iSH #1", cwd: "/workspace", outputLines: ["Alpine Linux aarch64 · /workspace 就绪"])
    ]
    @State private var activeTabId = "ish-1"
    @State private var previousCwdByTab: [String: String] = [:]
    @State private var commandInput = ""
    @State private var theme: TerminalThemeMode = .dark
    @State private var fontSize: CGFloat = 13
    @State private var history: [TerminalHistoryItem] = []
    @State private var historyIndex: Int = -1
    @State private var historySearch = ""
    @State private var showHistorySheet = false
    @State private var showThemeSheet = false
    @State private var detectedFiles: [String] = []
    @State private var openFileBrowserPath: String?
    @State private var ptyActiveCount: Int = 0
    @State private var ptyMaxCount: Int = MemoryGovernor.recommendedTriEngineBudget().ishMaxSessions
    @State private var isInstallingToolbox = false
    @State private var activeRunTasks: [String: Task<Void, Never>] = [:]
    @State private var activeTurnIDs: [String: String] = [:]

    public init(host: LocalAgentHost, initialDirectory: String? = nil) {
        self.host = host
        self.initialDirectory = initialDirectory
    }

    /// Normalizes `cd` arguments relative to `current` inside `/workspace`, clamping escapes to `/workspace`.
    public static func resolveWorkspaceCwd(
        current: String,
        target rawTarget: String,
        previous: String? = nil
    ) -> (cwd: String, clamped: Bool) {
        let trimmed = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "~" || trimmed == "/workspace" {
            return ("/workspace", false)
        }
        if trimmed == "-" {
            if let prev = previous, prev.hasPrefix("/workspace") {
                return (prev, false)
            }
            return (current.hasPrefix("/workspace") ? current : "/workspace", false)
        }
        let base = current.hasPrefix("/workspace") ? current : "/workspace"
        let combined: String
        if trimmed.hasPrefix("~/") {
            combined = "/workspace/" + String(trimmed.dropFirst(2))
        } else if trimmed.hasPrefix("/") {
            combined = trimmed
        } else {
            combined = base == "/workspace" ? "/workspace/\(trimmed)" : "\(base)/\(trimmed)"
        }
        let normalized = (combined as NSString).standardizingPath
        if normalized == "/workspace" || normalized.hasPrefix("/workspace/") {
            return (normalized, false)
        }
        return ("/workspace", true)
    }

    private var activeTabIndex: Int {
        tabs.firstIndex(where: { $0.id == activeTabId }) ?? 0
    }

    private var isActiveTabRunning: Bool {
        activeRunTasks[activeTabId] != nil
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Mode switch + Multi-tab Liquid Glass strip + live PTY telemetry & offline toolbox controls
            DSGlassContainer(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Picker("终端模式", selection: $viewMode) {
                            ForEach(TerminalViewMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 158)
                        .accessibilityLabel("切换命令模式或交互式 SwiftTerm PTY")

                        if viewMode == .command {
                            ForEach(tabs) { tab in
                                HStack(spacing: 4) {
                                    Button {
                                        DSHaptics.impact(.light)
                                        activeTabId = tab.id
                                    } label: {
                                        HStack(spacing: 4) {
                                            if activeRunTasks[tab.id] != nil {
                                                ProgressView()
                                                    .controlSize(.mini)
                                                    .tint(tab.id == activeTabId ? DS.Color.onAccent : DS.Color.accent)
                                            }
                                            Text("\(tab.title)")
                                                .font(.caption.weight(tab.id == activeTabId ? .bold : .medium))
                                                .foregroundStyle(tab.id == activeTabId ? DS.Color.onAccent : .primary)
                                        }
                                        .padding(.horizontal, 10)
                                        .frame(height: 30)
                                        .background(tab.id == activeTabId ? DS.Color.accent : Color.clear, in: Capsule())
                                        .frame(minHeight: DS.Space.minTap)
                                    }
                                    if tabs.count > 1 {
                                        Button {
                                            closeTab(tab.id)
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.secondary)
                                        }
                                        .accessibilityLabel("关闭终端标签 \(tab.title)")
                                    }
                                }
                                .padding(.trailing, tabs.count > 1 ? 8 : 0)
                                .dsLiquidGlass(in: Capsule())
                            }
                            Button {
                                addTab()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption.weight(.bold))
                                    .frame(width: 30, height: 30)
                            }
                            .dsLiquidGlass(in: Circle())
                            .accessibilityLabel("新建并行 iSH 终端标签")
                        }

                        // Live PTY slot telemetry + 1-tap reclaim
#if DSBOT_ISH_RUNTIME_ENABLED
                        Button {
                            Task {
                                let closed = await ARM64GuestPTYAgentSessions.shared.closeAll()
                                let slots = await ISHLinuxPTYRuntime.shared.activeSessionTelemetry()
                                ptyActiveCount = slots.active
                                ptyMaxCount = slots.max
                                appendOutputLines(["[iSH] 已回收 \(closed) 个持久化 PTY，当前槽位 \(slots.active)/\(slots.max)"], to: activeTabId)
                            }
                        } label: {
                            Label("PTY \(ptyActiveCount)/\(ptyMaxCount)", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption2.monospaced().weight(.semibold))
                                .foregroundStyle(ptyActiveCount >= ptyMaxCount ? DS.Color.statusDanger : .secondary)
                                .padding(.horizontal, 9)
                                .frame(height: 30)
                        }
                        .dsLiquidGlass(in: Capsule())
                        .accessibilityLabel("查看并回收 iSH PTY 槽位")

                        // 1-tap host-proxied offline Alpine CLI toolbox installer
                        Button {
                            guard !isInstallingToolbox else { return }
                            isInstallingToolbox = true
                            Task {
                                defer { isInstallingToolbox = false }
                                appendOutputLines(["[工具箱] 宿主正在代下离线 Alpine CLI（jq/rg/sqlite/file/patch/diff）…"], to: activeTabId)
                                do {
                                    let wsFiles = host.workspace.appendingPathComponent("files", isDirectory: true)
                                    let res = try await HostAlpineAPKInstaller.install(
                                        packages: HostAlpineAPKInstaller.defaultToolboxPackages,
                                        workspaceFilesURL: wsFiles
                                    )
                                    var lines = ["[工具箱] 已缓存 \(res.cachedFiles.count) 个 APK 并完成离线安装"]
                                    if !res.output.isEmpty { lines.append(res.output) }
                                    appendOutputLines(lines, to: activeTabId)
                                } catch {
                                    appendOutputLines(["[工具箱] 安装失败：\(error.localizedDescription)"], to: activeTabId)
                                }
                                let slots = await ISHLinuxPTYRuntime.shared.activeSessionTelemetry()
                                ptyActiveCount = slots.active
                                ptyMaxCount = slots.max
                            }
                        } label: {
                            Label(isInstallingToolbox ? "安装中…" : "离线工具箱", systemImage: "shippingbox.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(DS.Color.accent)
                                .padding(.horizontal, 9)
                                .frame(height: 30)
                        }
                        .disabled(isInstallingToolbox)
                        .dsLiquidGlass(in: Capsule())
                        .accessibilityLabel("通过宿主代下并离线安装 Alpine CLI 工具箱")
#endif
                    }
                    .padding(.horizontal, DS.Space.s12)
                    .padding(.vertical, DS.Space.s8)
                }
            }
            .task {
                await refreshPTYTelemetry()
            }

            if viewMode == .interactivePTY {
                VirtualTerminalFeatureView(host: host, embedded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Full-screen terminal content layer (strictly opaque high-contrast, never glass)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            if tabs.indices.contains(activeTabIndex) {
                                ForEach(Array(tabs[activeTabIndex].outputLines.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: fontSize, design: .monospaced))
                                        .foregroundStyle(theme.foregroundColor)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("terminal-bottom-anchor")
                        }
                        .padding(DS.Space.s12)
                    }
                    .background(theme.backgroundColor)
                    .onChange(of: tabs.indices.contains(activeTabIndex) ? tabs[activeTabIndex].outputLines.count : 0) { _ in
                        proxy.scrollTo("terminal-bottom-anchor", anchor: .bottom)
                    }
                }

                // Detected workspace output files strip (1-tap open in file browser)
                if !detectedFiles.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.s8) {
                            ForEach(detectedFiles, id: \.self) { rel in
                                DSActionButton("打开 \(rel)", icon: "doc.text.magnifyingglass", variant: .chip) {
                                    openFileBrowserPath = rel
                                }
                            }
                        }
                        .padding(.horizontal, DS.Space.s12)
                        .padding(.vertical, 6)
                    }
                    .background(DS.Color.surface)
                }

                // P2: 32 pt Custom Terminal Shortcut Key Bar (Esc / Tab / Ctrl+C / Arrows / Symbols)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.xs) {
                        let keys: [(String, () -> Void)] = [
                            ("Esc", { commandInput = "" }),
                            ("Tab", { commandInput += "    " }),
                            ("Ctrl+C", { interruptActiveTab() }),
                            ("↑", { stepHistory(direction: 1) }),
                            ("↓", { stepHistory(direction: -1) }),
                            ("|", { commandInput += " | " }),
                            ("/", { commandInput += "/" }),
                            ("~", { commandInput += "~" }),
                            ("-", { commandInput += "-" }),
                            ("ls", { commandInput = "ls -la" }),
                            ("clear", {
                                if tabs.indices.contains(activeTabIndex) {
                                    tabs[activeTabIndex].outputLines = ["[已清屏]"]
                                }
                            }),
                        ]
                        ForEach(Array(keys.enumerated()), id: \.offset) { _, item in
                            Button {
                                DSHaptics.impact(.soft)
                                item.1()
                            } label: {
                                Text(item.0)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(item.0 == "Ctrl+C" && isActiveTabRunning ? DS.Color.statusDanger : DS.Color.inkPrimary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .background(DS.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.xs, style: .continuous).strokeBorder(DS.Color.hairline, lineWidth: DS.Border.hairline))
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 32)
                    }
                }
                .padding(.horizontal, DS.Space.s12)
            }
            .frame(height: 32)
            .background(DS.Color.surface)
            .overlay(alignment: .top) {
                Rectangle().fill(DS.Color.hairline).frame(height: DS.Border.hairline)
            }

            // Floating Liquid Glass command input bar with up/down history
            HStack(spacing: DS.Space.s8) {
                Button { stepHistory(direction: 1) } label: {
                    Image(systemName: "chevron.up").frame(width: 32, height: 32)
                }
                .accessibilityLabel("上一条历史命令")

                Button { stepHistory(direction: -1) } label: {
                    Image(systemName: "chevron.down").frame(width: 32, height: 32)
                }
                .accessibilityLabel("下一条历史命令")

                TextField("输入 Alpine Linux 命令（如 ls /workspace）", text: $commandInput)
                    .font(.system(size: fontSize, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { runCommand() }

                if isActiveTabRunning {
                    DSActionButton("中断", icon: "stop.fill", variant: .dangerL2) {
                        interruptActiveTab()
                    }
                } else {
                    DSActionButton("执行", icon: "return", variant: .prominent) {
                        runCommand()
                    }
                }
            }
            .padding(.horizontal, DS.Space.s12)
            .padding(.vertical, DS.Space.s8)
            .dsLiquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, DS.Space.s8)
            .padding(.bottom, DS.Space.s8)
            }
        }
        .navigationTitle(viewMode == .interactivePTY ? "交互 PTY (SwiftTerm)" : (tabs.indices.contains(activeTabIndex) ? "终端 · \(tabs[activeTabIndex].cwd)" : "iSH 终端"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if viewMode == .command {
                    Button {
                        showHistorySheet = true
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .accessibilityLabel("命令历史与收藏")

                    Button {
                        showThemeSheet = true
                    } label: {
                        Image(systemName: "textformat.size")
                    }
                    .accessibilityLabel("终端主题与字号")
                }
            }
        }
        .sheet(isPresented: $showHistorySheet) {
            NavigationStack {
                List {
                    Section {
                        TextField("搜索历史命令…", text: $historySearch)
                            .textInputAutocapitalization(.never)
                    }
                    Section("常用收藏与命令历史") {
                        ForEach(history.filter {
                            historySearch.isEmpty || $0.command.localizedCaseInsensitiveContains(historySearch)
                        }) { item in
                            HStack {
                                Button {
                                    commandInput = item.command
                                    showHistorySheet = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.command).font(DS.Font.monoFootnote)
                                        Text(item.cwd).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                .foregroundStyle(.primary)
                                Spacer()
                                Button {
                                    Task {
                                        await host.toggleTerminalFavorite(id: item.id, isFavorite: !item.isFavorite)
                                        history = await host.searchTerminalHistory(query: "")
                                    }
                                } label: {
                                    Image(systemName: item.isFavorite ? "star.fill" : "star")
                                        .foregroundStyle(item.isFavorite ? DS.Color.statusWarning : .secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .navigationTitle("命令历史与收藏")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { showHistorySheet = false } }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showThemeSheet) {
            NavigationStack {
                Form {
                    Picker("终端主题", selection: $theme) {
                        ForEach(TerminalThemeMode.allCases) { m in Text(m.rawValue).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    Stepper("字体大小：\(Int(fontSize)) pt", value: $fontSize, in: 11...22, step: 1)
                }
                .navigationTitle("终端外观")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("完成") { showThemeSheet = false } }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: Binding(
            get: { openFileBrowserPath != nil },
            set: { if !$0 { openFileBrowserPath = nil } }
        )) {
            NavigationStack {
                let targetFileName = (openFileBrowserPath as NSString?)?.lastPathComponent ?? ""
                WorkspaceFilesView(host: host, initialSearchQuery: targetFileName)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { openFileBrowserPath = nil }
                        }
                    }
            }
        }
        .task {
            if let dir = initialDirectory, !dir.isEmpty, tabs.indices.contains(0) {
                let resolved = Self.resolveWorkspaceCwd(current: "/workspace", target: dir)
                tabs[0].cwd = resolved.cwd
                appendOutputLines(["$ cd \(resolved.cwd)"], to: tabs[0].id)
            }
            history = await host.searchTerminalHistory(query: "")
        }
        .onDisappear {
            for (tabId, task) in activeRunTasks {
                task.cancel()
                if let turnId = activeTurnIDs[tabId] {
                    Task { await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: "terminal-\(tabId)", turnID: turnId) }
                }
            }
            activeRunTasks.removeAll()
            activeTurnIDs.removeAll()
        }
    }

    @MainActor
    private func appendOutputLines(_ newLines: [String], to tabId: String) {
        guard !newLines.isEmpty, let liveIdx = tabs.firstIndex(where: { $0.id == tabId }) else { return }
        tabs[liveIdx].outputLines.append(contentsOf: newLines)
        if tabs[liveIdx].outputLines.count > Self.maxScrollbackLines {
            let overflow = tabs[liveIdx].outputLines.count - Self.maxScrollbackLines
            tabs[liveIdx].outputLines.removeFirst(overflow)
        }
    }

    @MainActor
    private func interruptActiveTab() {
        let tabId = activeTabId
        commandInput = ""
        if let task = activeRunTasks.removeValue(forKey: tabId) {
            task.cancel()
            let turnId = activeTurnIDs.removeValue(forKey: tabId)
            appendOutputLines(["^C（已中断当前命令）"], to: tabId)
            if let turnId {
                Task {
                    await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: "terminal-\(tabId)", turnID: turnId)
                    await refreshPTYTelemetry()
                }
            }
        } else {
            appendOutputLines(["^C"], to: tabId)
        }
    }

    private func refreshPTYTelemetry() async {
#if DSBOT_ISH_RUNTIME_ENABLED
        let slots = await ISHLinuxPTYRuntime.shared.activeSessionTelemetry()
        ptyActiveCount = slots.active
        ptyMaxCount = slots.max
#else
        ptyActiveCount = 0
        ptyMaxCount = 0
#endif
    }

    private func addTab() {
        let nextNum = tabs.count + 1
        let newId = "ish-\(UUID().uuidString.prefix(6))"
        let newTab = TerminalTabSession(
            id: newId,
            title: "iSH #\(nextNum)",
            cwd: "/workspace",
            outputLines: ["Alpine Linux aarch64 · 并行会话 #\(nextNum) 就绪"]
        )
        tabs.append(newTab)
        activeTabId = newId
        Task { await host.createTerminalTab(id: newId, title: newTab.title, cwd: newTab.cwd) }
    }

    private func closeTab(_ id: String) {
        if let task = activeRunTasks.removeValue(forKey: id) {
            task.cancel()
        }
        if let turnId = activeTurnIDs.removeValue(forKey: id) {
            Task { await ARM64GuestPTYCommandRunner.shared.cancel(sessionID: "terminal-\(id)", turnID: turnId) }
        }
        previousCwdByTab.removeValue(forKey: id)
        tabs.removeAll { $0.id == id }
        if activeTabId == id, let first = tabs.first { activeTabId = first.id }
        Task { await host.closeTerminalTab(id: id) }
    }

    private func stepHistory(direction: Int) {
        guard !history.isEmpty else { return }
        historyIndex = max(-1, min(history.count - 1, historyIndex + direction))
        commandInput = historyIndex >= 0 ? history[historyIndex].command : ""
        DSHaptics.impact(.soft)
    }

    private func runCommand() {
        let cmd = commandInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty, tabs.indices.contains(activeTabIndex) else { return }
        let idx = activeTabIndex
        let tabId = tabs[idx].id
        guard activeRunTasks[tabId] == nil else {
            appendOutputLines(["[提示] 当前标签页正在执行命令，请点击 Ctrl+C 中断或新建标签页。"], to: tabId)
            return
        }
        let cwd = tabs[idx].cwd
        appendOutputLines(["[\(cwd)]$ \(cmd)"], to: tabId)
        commandInput = ""
        historyIndex = -1

        if cmd == "clear" {
            tabs[idx].outputLines = []
            return
        }

        if cmd == "cd" || cmd.hasPrefix("cd ") {
            let target = cmd == "cd" ? "" : String(cmd.dropFirst(3))
            let resolved = Self.resolveWorkspaceCwd(current: cwd, target: target, previous: previousCwdByTab[tabId])
            if resolved.cwd != cwd {
                previousCwdByTab[tabId] = cwd
            }
            tabs[idx].cwd = resolved.cwd
            let note = resolved.clamped
                ? "已切换工作目录：\(resolved.cwd)（越界路径已自动限制在 /workspace 内）"
                : "已切换工作目录：\(resolved.cwd)"
            appendOutputLines([note], to: tabId)
            Task {
                await host.updateTerminalTabCwd(tabId: tabId, cwd: resolved.cwd)
                await host.recordTerminalCommand(tabId: tabId, command: cmd, cwd: cwd)
                history = await host.searchTerminalHistory(query: "")
            }
            return
        }

        let turnId = UUID().uuidString
        activeTurnIDs[tabId] = turnId
        let task = Task {
            await host.recordTerminalCommand(tabId: tabId, command: cmd, cwd: cwd)
            history = await host.searchTerminalHistory(query: "")

            var streamedAnyChunk = false
            do {
                let result = try await ARM64GuestPTYCommandRunner.shared.execute(
                    command: cmd,
                    sessionID: "terminal-\(tabId)",
                    turnID: turnId,
                    timeoutSeconds: 60,
                    cwd: cwd,
                    onOutputChunk: { chunk in
                        let normalized = chunk.replacingOccurrences(of: "\r\n", with: "\n")
                        let chunkLines = normalized.components(separatedBy: .newlines).filter { !$0.isEmpty }
                        guard !chunkLines.isEmpty else { return }
                        await MainActor.run {
                            streamedAnyChunk = true
                            appendOutputLines(chunkLines, to: tabId)
                        }
                    }
                )
                let lines = result.output
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: .newlines)
                    .filter { !$0.isEmpty }
                await MainActor.run {
                    if !streamedAnyChunk && !lines.isEmpty {
                        appendOutputLines(lines, to: tabId)
                    }
                    if result.truncated {
                        appendOutputLines(["…（输出过长已截断）"], to: tabId)
                    }
                    if result.exitCode != 0 {
                        appendOutputLines(["[退出码 \(result.exitCode)]"], to: tabId)
                    }
                }
                let files = await host.extractTerminalFileRefs(outputText: result.output)
                if !files.isEmpty {
                    await MainActor.run { detectedFiles = files }
                }
            } catch is CancellationError {
                // Already annotated by interruptActiveTab().
            } catch {
                await MainActor.run {
                    appendOutputLines(["[执行失败] \(error.localizedDescription)"], to: tabId)
                }
            }
            await MainActor.run {
                if activeTurnIDs[tabId] == turnId {
                    activeTurnIDs.removeValue(forKey: tabId)
                    activeRunTasks.removeValue(forKey: tabId)
                }
            }
            await refreshPTYTelemetry()
        }
        activeRunTasks[tabId] = task
    }
}
