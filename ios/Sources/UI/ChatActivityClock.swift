import SwiftUI

/// One clock for visible elapsed-time labels. Only the small label views observe it;
/// transcript rows and markdown do not subscribe to periodic invalidations.
@MainActor
private final class ChatActivityClock: ObservableObject {
    static let shared = ChatActivityClock()
    @Published private(set) var now = Date()
    private var readers = Set<UUID>()
    private var timer: Timer?

    func subscribe(_ id: UUID) {
        guard readers.insert(id).inserted else { return }
        guard timer == nil else { return }
        now = Date()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.now = Date() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func unsubscribe(_ id: UUID) {
        readers.remove(id)
        if readers.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }
}

struct ChatActivityClockView<Content: View>: View {
    @ObservedObject private var clock = ChatActivityClock.shared
    @Environment(\.scenePhase) private var phase
    @State private var readerID = UUID()
    @State private var visible = false
    let content: (Date) -> Content

    init(@ViewBuilder content: @escaping (Date) -> Content) {
        self.content = content
    }

    var body: some View {
        ZStack {
            content(clock.now)
        }
        .onAppear {
            visible = true
            if phase == .active { clock.subscribe(readerID) }
        }
            .onDisappear {
                visible = false
                clock.unsubscribe(readerID)
            }
            .onChange(of: phase) { next in
                if visible && next == .active { clock.subscribe(readerID) }
                else { clock.unsubscribe(readerID) }
            }
    }
}
