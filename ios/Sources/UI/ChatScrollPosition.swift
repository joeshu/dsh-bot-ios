import SwiftUI
#if canImport(UIKit)
import UIKit

/// Accesses only the containing chat scroll view. It never changes a delegate.
@MainActor
final class ChatScrollPositionController: ObservableObject {
    weak var scrollView: UIScrollView?
    var onUserScrollUp: (() -> Void)?
    private var attachedScrollViewIdentifier: ObjectIdentifier?

    var isUserInteracting: Bool {
        guard let scrollView else { return false }
        return scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
    }

    func attachPanObserverIfNeeded(to scrollView: UIScrollView) {
        if let previous = self.scrollView, previous !== scrollView {
            previous.panGestureRecognizer.removeTarget(self, action: #selector(handleScrollPan(_:)))
            attachedScrollViewIdentifier = nil
        }
        self.scrollView = scrollView
        let identifier = ObjectIdentifier(scrollView)
        guard attachedScrollViewIdentifier != identifier else { return }
        attachedScrollViewIdentifier = identifier
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handleScrollPan(_:)))
    }

    @objc private func handleScrollPan(_ recognizer: UIPanGestureRecognizer) {
        guard let scrollView, recognizer.view === scrollView else { return }
        switch recognizer.state {
        case .began, .changed:
            let translation = recognizer.translation(in: scrollView)
            if translation.y > 6, abs(translation.y) > abs(translation.x) {
                onUserScrollUp?()
            }
        default:
            break
        }
    }

    func correct(by delta: CGFloat) {
        guard delta.isFinite, abs(delta) > 0.5, let scrollView,
              !scrollView.isTracking, !scrollView.isDragging, !scrollView.isDecelerating else { return }
        let minimum = -scrollView.adjustedContentInset.top
        let maximum = max(minimum, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let offset = min(maximum, max(minimum, scrollView.contentOffset.y + delta))
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: offset), animated: false)
    }
}
struct ChatScrollPositionProbe: UIViewRepresentable {
    let controller: ChatScrollPositionController
    final class Probe: UIView {
        weak var controller: ChatScrollPositionController?
        func connect() {
            var ancestor = superview
            while let candidate = ancestor {
                if let scroll = candidate as? UIScrollView {
                    controller?.attachPanObserverIfNeeded(to: scroll)
                    return
                }
                ancestor = candidate.superview
            }
        }
        override func didMoveToSuperview() { super.didMoveToSuperview(); connect() }
        override func didMoveToWindow() { super.didMoveToWindow(); connect() }
    }
    func makeUIView(context: Context) -> Probe {
        let view = Probe(frame: .zero)
        view.controller = controller
        return view
    }
    func updateUIView(_ view: Probe, context: Context) {
        view.controller = controller
        view.connect()
    }
}

#else
@MainActor final class ChatScrollPositionController: ObservableObject {
    var onUserScrollUp: (() -> Void)?
    var isUserInteracting: Bool { false }
    func correct(by delta: CGFloat) {}
}
struct ChatScrollPositionProbe: View {
    let controller: ChatScrollPositionController
    var body: some View { EmptyView() }
}
#endif
