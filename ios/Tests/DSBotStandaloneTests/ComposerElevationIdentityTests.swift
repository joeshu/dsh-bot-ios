import XCTest
import SwiftUI
import UIKit
@testable import DSBotStandalone

/// A source-pattern check cannot detect SwiftUI destroying a text input when
/// an ancestor modifier changes branches. Exercise the hosted native input.
final class ComposerElevationIdentityTests: XCTestCase {
    @MainActor
    private final class Model: ObservableObject {
        @Published var level: DSElevationLevel = .card
        @Published var text = "未发送的草稿"
    }

    @MainActor
    private struct Harness: View {
        @ObservedObject var model: Model

        var body: some View {
            VStack {
                TextField("消息", text: $model.text, axis: .vertical)
                    .lineLimit(1...5)
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .dsElevation(model.level)
        }
    }

    @MainActor
    private func textInput(in view: UIView) -> UIView? {
        if view is UITextView || view is UITextField { return view }
        for child in view.subviews {
            if let input = textInput(in: child) { return input }
        }
        return nil
    }

    @MainActor
    func testElevationChangesPreserveNativeInputAndFirstResponder() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let previous = scene.windows.first(where: \.isKeyWindow)
        let model = Model()
        let controller = UIHostingController(rootView: Harness(model: model))
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previous?.makeKeyAndVisible()
        }
        try await Task.sleep(nanoseconds: 150_000_000)
        controller.view.layoutIfNeeded()
        let original = try XCTUnwrap(textInput(in: controller.view))
        XCTAssertTrue(original.becomeFirstResponder())

        // The first transition is exactly the composer's unfocused -> focused
        // elevation change. Also cover dismissal and the remaining public levels.
        for level in [DSElevationLevel.floating, .card, .flat, .dock, .card] {
            model.level = level
            try await Task.sleep(nanoseconds: 150_000_000)
            controller.view.layoutIfNeeded()
            let current = try XCTUnwrap(textInput(in: controller.view))
            XCTAssertTrue(current === original, "Changing a shadow must not replace the native text input")
            XCTAssertTrue(original.isFirstResponder, "Changing a shadow must retain keyboard focus")
            let nativeText = (current as? UITextView)?.text ?? (current as? UITextField)?.text
            XCTAssertEqual(nativeText, "未发送的草稿")
            XCTAssertEqual(model.text, "未发送的草稿")
        }
    }
}
