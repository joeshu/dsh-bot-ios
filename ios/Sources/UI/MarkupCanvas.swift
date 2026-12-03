#if canImport(PencilKit) && canImport(UIKit)
import PencilKit
import SwiftUI
import UIKit

/// Draws over a fixed image coordinate space. Layout changes scale the UIKit
/// stage rather than changing stroke coordinates or the exported resolution.
@MainActor
public struct MarkupCanvas: View {
    private let picture: UIImage?
    private let fileURL: URL?
    private let onDone: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var edits = MarkupEdits()
    @State private var instrument: Instrument = .pen
    @State private var color: Swatch = .red
    @State private var width: CGFloat = 8
    @State private var confirmClear = false
    @State private var editablePicture: UIImage?
    @State private var loadFailure: String?

    public init(picture: UIImage, onDone: @escaping (UIImage) -> Void) {
        self.picture = picture
        self.fileURL = nil
        self.onDone = onDone
    }

    public init(fileURL: URL, onDone: @escaping (UIImage) -> Void) {
        self.picture = nil
        self.fileURL = fileURL
        self.onDone = onDone
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let editablePicture {
                    MarkupStage(picture: editablePicture, tool: currentTool, edits: edits)
                        .padding(10)
                        .background(Color(uiColor: .secondarySystemBackground))
                    Divider()
                    controls.padding(.vertical, 6)
                } else if let loadFailure {
                    Text(loadFailure)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView("正在准备图片…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("图片标注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        guard let editablePicture else { return }
                        do {
                            let result = try edits.render(editablePicture)
                            dismiss()
                            onDone(result)
                        } catch {
                            loadFailure = error.localizedDescription
                            self.editablePicture = nil
                        }
                    }
                    .disabled(!edits.canExport || editablePicture == nil)
                }
            }
            .task(id: fileURL) { await loadPicture() }
            .confirmationDialog("清除全部标注？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清除", role: .destructive) { edits.clear() }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func loadPicture() async {
        if fileURL == nil && editablePicture != nil { return }
        editablePicture = nil
        loadFailure = nil
        do {
            if let fileURL {
                let worker = Task.detached(priority: .userInitiated) { try DSPreviewImage.read(fileURL) }
                let loaded = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                editablePicture = loaded
            } else if let picture {
                editablePicture = try MarkupGeometry.bounded(picture)
            }
        } catch is CancellationError {
            // The editor closed before the read finished.
        } catch {
            if !Task.isCancelled { loadFailure = error.localizedDescription }
        }
    }

    private var currentTool: PKTool {
        switch instrument {
        case .pen: return PKInkingTool(.pen, color: color.uiColor, width: width)
        case .marker: return PKInkingTool(.marker, color: color.uiColor, width: width * 2.5)
        case .eraser: return PKEraserTool(.vector)
        }
    }

    private var controls: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                toolButton(.pen, label: "画笔", icon: "pencil")
                toolButton(.marker, label: "荧光笔", icon: "highlighter")
                toolButton(.eraser, label: "橡皮擦", icon: "eraser")
                Divider().frame(height: 24)
                Menu {
                    ForEach(Swatch.allCases, id: \.self) { next in
                        Button {
                            color = next
                            if instrument == .eraser { instrument = .pen }
                        } label: {
                            Label(next.title, systemImage: color == next ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    Image(systemName: "circle.fill")
                        .foregroundStyle(Color(uiColor: color.uiColor))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("颜色")
                .accessibilityValue(color.title)

                Menu {
                    Button("细") { width = 4 }
                    Button("中") { width = 8 }
                    Button("粗") { width = 15 }
                } label: {
                    Image(systemName: "lineweight")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("笔画粗细")
                .accessibilityValue(width == 4 ? "细" : width == 8 ? "中" : "粗")
                .disabled(instrument == .eraser)

                Divider().frame(height: 24)
                action("撤销", icon: "arrow.uturn.backward", enabled: edits.canUndo) { edits.undo() }
                action("重做", icon: "arrow.uturn.forward", enabled: edits.canRedo) { edits.redo() }
                action("清除标注", icon: "trash", enabled: edits.hasStrokes) { confirmClear = true }
            }
            .padding(.horizontal, 10)
        }
    }

    private func action(_ label: String, icon: String, enabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: icon).frame(width: 44, height: 44)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func toolButton(_ tool: Instrument, label: String, icon: String) -> some View {
        Button {
            instrument = tool
        } label: {
            Image(systemName: icon)
                .frame(width: 44, height: 44)
                .background(instrument == tool ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 9))
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(instrument == tool ? .isSelected : [])
    }

    private enum Instrument: Equatable { case pen, marker, eraser }

    private enum Swatch: CaseIterable, Hashable {
        case red, amber, blue, white, black
        var uiColor: UIColor {
            switch self {
            case .red: return .systemRed
            case .amber: return .systemYellow
            case .blue: return .systemBlue
            case .white: return .white
            case .black: return .black
            }
        }
        var title: String {
            switch self {
            case .red: return "红色"
            case .amber: return "黄色"
            case .blue: return "蓝色"
            case .white: return "白色"
            case .black: return "黑色"
            }
        }
    }
}

@MainActor
enum MarkupGeometry {
    static func orientedPixelSize(_ image: UIImage) -> CGSize {
        if let raw = image.cgImage {
            let width = CGFloat(raw.width)
            let height = CGFloat(raw.height)
            switch image.imageOrientation {
            case .left, .leftMirrored, .right, .rightMirrored:
                return CGSize(width: height, height: width)
            default:
                return CGSize(width: width, height: height)
            }
        }
        return CGSize(width: (image.size.width * image.scale).rounded(),
                      height: (image.size.height * image.scale).rounded())
    }

    static func stageSize(for pixels: CGSize) -> CGSize {
        let edge = max(pixels.width, pixels.height)
        guard edge.isFinite, edge > 0, pixels.width > 0, pixels.height > 0 else { return .zero }
        let scale = 768 / edge
        return CGSize(width: pixels.width * scale, height: pixels.height * scale)
    }

    static func fittedScale(stage: CGSize, viewport: CGSize) -> CGFloat? {
        guard stage.width > 0, stage.height > 0, viewport.width > 0, viewport.height > 0 else { return nil }
        let scale = min(viewport.width / stage.width, viewport.height / stage.height)
        return scale.isFinite && scale > 0 ? scale : nil
    }

    static func outputSize(for pixels: CGSize) -> CGSize {
        let limit = CGFloat(DSPreviewImage.maxSide)
        guard pixels.width.isFinite, pixels.height.isFinite, pixels.width > 0, pixels.height > 0 else { return .zero }
        let scale = min(1, limit / max(pixels.width, pixels.height))
        return CGSize(width: max(1, (pixels.width * scale).rounded()),
                      height: max(1, (pixels.height * scale).rounded()))
    }

    static func bounded(_ image: UIImage) throws -> UIImage {
        let pixels = orientedPixelSize(image)
        let output = outputSize(for: pixels)
        guard output != .zero else { throw DSPreviewLoadError.imageUnreadable }
        guard pixels.width <= CGFloat(DSPreviewImage.maxSourcePixels) / pixels.height else {
            throw DSPreviewLoadError.imageTooLarge
        }
        if output == pixels, let raw = image.cgImage, DSPreviewImage.fitsRasterBudget(raw) { return image }
        return renderer(size: output).image { _ in
            image.draw(in: CGRect(origin: .zero, size: output))
        }
    }

    private static func renderer(size: CGSize) -> UIGraphicsImageRenderer {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format)
    }

    static func composite(_ image: UIImage, drawing: PKDrawing, canvasBounds: CGRect) throws -> UIImage {
        let picture = try bounded(image)
        let pixels = orientedPixelSize(picture)
        guard !drawing.strokes.isEmpty, canvasBounds.width > 0, canvasBounds.height > 0 else { return picture }
        let bounds = CGRect(origin: .zero, size: pixels)
        // Use the smaller ratio so rounding an extreme aspect ratio cannot create a
        // disproportionately tall or wide intermediate layer in PencilKit.
        let scale = min(pixels.width / canvasBounds.width, pixels.height / canvasBounds.height)
        return renderer(size: pixels).image { _ in
            picture.draw(in: bounds)
            let ink = drawing.image(from: canvasBounds, scale: scale)
            ink.draw(in: bounds)
        }
    }
}

@MainActor
private final class MarkupEdits: NSObject, ObservableObject, PKCanvasViewDelegate {
    weak var canvas: PKCanvasView?
    @Published private(set) var canExport = false
    private var hasLayout = false
    private var isDrawing = false
    @Published private(set) var hasStrokes = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    func bind(_ canvas: PKCanvasView) {
        self.canvas = canvas
        hasLayout = false
        isDrawing = false
        canvas.delegate = self
        Task { @MainActor [weak self] in self?.refresh() }
    }

    func setLayoutUsable(_ usable: Bool, for view: PKCanvasView) {
        guard view === canvas else { return }
        hasLayout = usable
        refresh()
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        if canvasView === canvas { refresh() }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        guard canvasView === canvas else { return }
        isDrawing = true
        refresh()
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard canvasView === canvas else { return }
        isDrawing = false
        Task { @MainActor [weak self] in self?.refresh() }
    }

    private func refresh() {
        let strokes = canvas?.drawing.strokes.isEmpty == false
        let undo = canvas?.undoManager?.canUndo == true
        let redo = canvas?.undoManager?.canRedo == true
        let exportable = canvas != nil && hasLayout && !isDrawing
        if canExport != exportable { canExport = exportable }
        if hasStrokes != strokes { hasStrokes = strokes }
        if canUndo != undo { canUndo = undo }
        if canRedo != redo { canRedo = redo }
    }

    func undo() { canvas?.undoManager?.undo(); refresh() }
    func redo() { canvas?.undoManager?.redo(); refresh() }

    private func replaceDrawing(_ drawing: PKDrawing) {
        guard let canvas else { return }
        let previous = canvas.drawing
        canvas.undoManager?.registerUndo(withTarget: self) { target in
            target.replaceDrawing(previous)
        }
        canvas.drawing = drawing
        refresh()
    }

    func clear() { replaceDrawing(PKDrawing()) }

    func render(_ picture: UIImage) throws -> UIImage {
        guard canExport, let canvas else { throw DSPreviewLoadError.imageUnreadable }
        return try MarkupGeometry.composite(picture, drawing: canvas.drawing, canvasBounds: canvas.bounds)
    }
}

@MainActor
private struct MarkupStage: UIViewRepresentable {
    let picture: UIImage
    let tool: PKTool
    let edits: MarkupEdits

    func makeUIView(context: Context) -> MarkupStageView {
        let view = MarkupStageView(picture: picture)
        edits.bind(view.canvas)
        view.onLayoutChange = { [weak edits, weak canvas = view.canvas] usable in
            guard let canvas else { return }
            edits?.setLayoutUsable(usable, for: canvas)
        }
        view.canvas.tool = tool
        return view
    }

    func updateUIView(_ view: MarkupStageView, context: Context) {
        view.canvas.tool = tool
    }
}

private final class MarkupStageView: UIView {
    let canvas = PKCanvasView()
    private let stage = UIView()
    private let coordinateSize: CGSize
    private var lastLayoutUsable: Bool?
    var onLayoutChange: ((Bool) -> Void)?

    init(picture: UIImage) {
        let pixels = MarkupGeometry.orientedPixelSize(picture)
        coordinateSize = MarkupGeometry.stageSize(for: pixels)
        super.init(frame: .zero)

        stage.bounds = CGRect(origin: .zero, size: coordinateSize)
        stage.clipsToBounds = true
        addSubview(stage)

        let image = UIImageView(image: picture)
        image.contentMode = .scaleToFill
        image.frame = stage.bounds
        stage.addSubview(image)

        canvas.frame = stage.bounds
        canvas.drawingPolicy = .anyInput
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.accessibilityLabel = "在图片上绘制标注"
        stage.addSubview(canvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(picture:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let fit = MarkupGeometry.fittedScale(stage: coordinateSize, viewport: bounds.size)
        if let fit {
            stage.center = CGPoint(x: bounds.midX, y: bounds.midY)
            stage.transform = CGAffineTransform(scaleX: fit, y: fit)
        }
        let usable = fit != nil
        if usable != lastLayoutUsable {
            lastLayoutUsable = usable
            // SwiftUI observers must not publish during UIViewRepresentable layout.
            Task { @MainActor [weak self] in
                guard let self, self.lastLayoutUsable == usable else { return }
                self.onLayoutChange?(usable)
            }
        }
    }
}
#endif
