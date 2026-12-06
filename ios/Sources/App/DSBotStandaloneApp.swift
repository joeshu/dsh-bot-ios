import SwiftUI
import UIKit

@main
public struct DSBotStandaloneApp: App {
    @StateObject private var host = LocalAgentHost.shared
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            MainTabView(host: host)
                .tint(DS.Color.accent)
                .overlay {
                    if scenePhase != .active {
                        Color(uiColor: .systemBackground).ignoresSafeArea().accessibilityHidden(true)
                    }
                }
                .alert(item: Binding(
                    get: { host.pendingProvisionApproval },
                    set: { next in
                        if next == nil, let pending = host.pendingProvisionApproval {
                            host.resolveProvisionApproval(id: pending.id, approved: false)
                        }
                    }
                )) { req in
                    let digestNote = req.digest.map { "\nSHA-256: \($0.prefix(16))…" } ?? ""
                    let signerNote = req.signer.map { "\n签名键: \($0)" } ?? ""
                    return Alert(
                        title: Text("高风险 \(req.riskTier) 装配审批"),
                        message: Text("\(req.summary)\(digestNote)\(signerNote)"),
                        primaryButton: .destructive(Text("批准装配")) {
                            host.resolveProvisionApproval(id: req.id, approved: true)
                        },
                        secondaryButton: .cancel(Text("拒绝")) {
                            host.resolveProvisionApproval(id: req.id, approved: false)
                        }
                    )
                }
                .task {
                    MemoryGovernor.shared.startMonitoring()
                    if host.state == .idle {
                        await host.boot()
                    }
                }
                .onChange(of: scenePhase) { newPhase in
                    switch newPhase {
                    case .background:
                        performGuardedBackgroundSuspend()
                    case .active:
                        Task { await host.resumeFromBackground() }
                    default:
                        break
                    }
                }
        }

        // P1: iPadOS Multi-Window Support — Independent Chat Session Window
        WindowGroup("会话窗口", id: "chat-session", for: SessionAddress.self) { $address in
            NavigationStack {
                if let address, let bot = host.bot(for: address) {
                    ChatView(bot: bot, host: host, initialAddress: address)
                } else if let firstBot = host.bots.first {
                    ChatView(bot: firstBot, host: host)
                } else {
                    DSEmptyStateView(
                        icon: "bubble.left.and.bubble.right",
                        title: "未找到对应会话",
                        subtitle: "请从主窗口选择一个智能体或话题打开。"
                    )
                }
            }
            .tint(DS.Color.accent)
        }

        // P1: iPadOS Multi-Window Support — Independent Terminal Workspace Window
        WindowGroup("终端工作区", id: "terminal") {
            NavigationStack {
                TerminalWorkspaceView(host: host)
            }
            .tint(DS.Color.accent)
        }
    }

    @MainActor
    private final class BackgroundSuspendLease {
        var taskID: UIBackgroundTaskIdentifier = .invalid
        func end() {
            if taskID != .invalid {
                let id = taskID
                taskID = .invalid
                UIApplication.shared.endBackgroundTask(id)
            }
        }
    }

    @MainActor
    private func performGuardedBackgroundSuspend() {
        let lease = BackgroundSuspendLease()
        lease.taskID = UIApplication.shared.beginBackgroundTask(withName: "DSBotSQLiteWALFlush") {
            Task { @MainActor in
                host.cancelBackgroundGraceSuspend()
                await host.suspendForBackground()
                lease.end()
            }
        }
        host.enterBackgroundWithGrace(
            remainingTime: { UIApplication.shared.backgroundTimeRemaining },
            onComplete: { lease.end() }
        )
    }
}
