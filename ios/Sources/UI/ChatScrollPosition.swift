import SwiftUI
#if canImport(UIKit)
import UIKit

/// Accesses only the containing chat scroll view. It never changes a delegate.
@MainActor
final class ChatScrollPositionController: ObservableObject {
    weak var scrollView: UIScrollView?
    func correct(by delta: CGFloat) {
        guard delta.isFinite, abs(delta) > 0.5, let scrollView,
              !scrollView.isDragging, !scrollView.isDecelerating else { return }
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
                if let scroll = candidate as? UIScrollView { controller?.scrollView = scroll; return }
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
@MainActor final class ChatScrollPositionController: ObservableObject { func correct(by delta: CGFloat) {} }
struct ChatScrollPositionProbe: View {
    let controller: ChatScrollPositionController
    var body: some View { EmptyView() }
}
#endif
