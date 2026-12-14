import SwiftUI

enum WorkbenchDestination: String, CaseIterable, Identifiable {
    case capabilities, files, jobs, schedules, skills, memory, plugins, connections, terminal, python, git
    var id: String { rawValue }
    var title: String {
        switch self {
        case .capabilities: return "能力中心"
        case .files: return "工作区文件"
        case .jobs: return "运行任务"
        case .schedules: return "定时任务"
        case .skills: return "本地技能"
        case .memory: return "记忆管理"
        case .plugins: return "插件管理"
        case .connections: return "外部连接器"
        case .terminal: return "终端工作区"
        case .python: return "Python 沙盒"
        case .git: return "Git 变更与 PR"
        }
    }
}

/// Remembers only public feature identifiers, never Bot names, paths or content.
@MainActor
final class WorkbenchRecentDestinations: ObservableObject {
    static let shared = WorkbenchRecentDestinations()
    @Published private(set) var items: [WorkbenchDestination]
    private let defaults: UserDefaults
    private static let key = "dsbot.workbench.recentDestinations"
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var seen = Set<WorkbenchDestination>()
        items = Array((defaults.stringArray(forKey: Self.key) ?? []).compactMap(WorkbenchDestination.init(rawValue:))
            .filter { seen.insert($0).inserted }.prefix(6))
    }
    func record(_ item: WorkbenchDestination) {
        items = [item] + Array(items.filter { $0 != item }.prefix(5))
        defaults.set(items.map(\.rawValue), forKey: Self.key)
    }
    func clear() { items = []; defaults.removeObject(forKey: Self.key) }
}

struct WorkbenchDestinationView: View {
    @ObservedObject var host: LocalAgentHost
    let destination: WorkbenchDestination
    var body: some View {
        Group {
            switch destination {
            case .capabilities: CapabilityCenterView(host: host)
            case .files: WorkspaceFilesView(host: host)
            case .jobs: JobsBotPickerView(host: host)
            case .schedules: ScheduleBotPickerView(host: host)
            case .skills: SkillsManagerView(host: host)
            case .memory: MemoryVaultView(host: host, botId: host.bots.first(where: { !$0.isPrivate })?.id ?? "main", allowsSwitchingBot: true)
            case .plugins: PluginManagerView(host: host)
            case .connections: ConnectorMarketplaceView(host: host)
            case .terminal: TerminalWorkspaceView(host: host)
            case .python: PythonWorkspaceView(host: host)
            case .git: GitWorktreeTrackerView(host: host)
            }
        }.onAppear { WorkbenchRecentDestinations.shared.record(destination) }
    }
}
