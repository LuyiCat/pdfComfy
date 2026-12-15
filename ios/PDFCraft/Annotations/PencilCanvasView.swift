import UIKit
import PencilKit

/// A transparent per-page overlay. Pencil drawing is restricted by PencilKit;
/// non-Pencil touches are forwarded to the PDFView so finger scrolling and zooming
/// remain available. Text views remain interactive for editing with either input.
final class PencilCanvasView: PKCanvasView, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
    override var accessibilityElements: [Any]? {
        get { Array(textViews.values) }
        set { super.accessibilityElements = newValue }
    }
    private(set) var pageIndex: Int
    var pageBindingIndex: Int {
        get { pageIndex }
        set { pageIndex = newValue }
    }
    private(set) var mapper: PageCoordinateMapper
    var texts: [TextAnnotation] = [] {
        didSet { if oldValue != texts { rebuildTextViews() } }
    }
    var onDrawingChanged: ((PKDrawing, Int, Bool) -> Void)?
    var onDrawingBegan: ((Int) -> Void)?
    var onDrawingEnded: ((PKDrawing, Int) -> Void)?
    var onTextTap: ((UUID?, CGPoint) -> Void)?
    var onTextMoved: ((UUID, CGPoint) -> Void)?
    var onTextMoveBegan: ((UUID, Int) -> Void)?
    var onTextMoveEnded: ((UUID, Int) -> Void)?

    private var toolMode: EditorMode = .browse
    private var textViews: [UUID: TextAnnotationView] = [:]
    private var lastCommittedData: Data?
    private var isRestoringDrawing = false

    init(pageIndex: Int, mapper: PageCoordinateMapper) {
        self.pageIndex = pageIndex
        self.mapper = mapper
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isAccessibilityElement = false
        accessibilityIdentifier = "annotation.page"
        accessibilityLabel = "PDF 页面批注层"
        delegate = self
        drawingPolicy = .pencilOnly
        isScrollEnabled = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInset = .zero
        contentOffset = .zero
        alwaysBounceVertical = false
        alwaysBounceHorizontal = false
        bounces = false
        drawingGestureRecognizer.cancelsTouchesInView = false
        drawingGestureRecognizer.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackgroundTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // PDFKit applies the page zoom transform to the overlay itself. The
        // internal scroll view must not introduce a second zoomable canvas.
        contentSize = bounds.size
        contentOffset = .zero
        rebuildTextFrames()
    }

    func configure(tool mode: EditorMode, settings: DrawingSettings) {
        toolMode = mode
        // This assignment is intentionally unconditional: no system setting or mode
        // may relax the Pencil-only drawing requirement.
        drawingPolicy = .pencilOnly
        isUserInteractionEnabled = true

        switch mode {
        case .pen:
            tool = PKInkingTool(.pen, color: settings.color.uiColor, width: settings.penWidth)
            drawingGestureRecognizer.isEnabled = true
        case .highlighter:
            tool = PKInkingTool(.marker, color: settings.color.uiColor.withAlphaComponent(0.42), width: settings.highlighterWidth)
            drawingGestureRecognizer.isEnabled = true
        case .eraser:
            tool = PKEraserTool(.vector)
            drawingGestureRecognizer.isEnabled = true
        case .browse, .text:
            drawingGestureRecognizer.isEnabled = false
            tool = PKInkingTool(.pen, color: .clear, width: 0.1)
        }

        for view in textViews.values {
            view.isUserInteractionEnabled = mode == .text || mode == .browse
            view.configure(mode: mode)
        }
    }

    func reloadTexts(_ newTexts: [TextAnnotation], mapper: PageCoordinateMapper) {
        self.mapper = mapper
        texts = newTexts
    }

    func restoreDrawing(_ newDrawing: PKDrawing) {
        isRestoringDrawing = true
        drawing = newDrawing
        lastCommittedData = newDrawing.strokes.isEmpty ? nil : newDrawing.dataRepresentation()
        isRestoringDrawing = false
    }

    func commitDrawing() {
        let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
        guard data != lastCommittedData else { return }
        lastCommittedData = data
        onDrawingChanged?(drawing, pageIndex, true)
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !isRestoringDrawing else { return }
        let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
        // Intermediate changes keep autosave current but only a completed tool
        // interaction creates a distinct undo snapshot.
        onDrawingChanged?(drawing, pageIndex, false)
        if let data { lastCommittedData = data }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        onDrawingBegan?(pageIndex)
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        commitDrawing()
        onDrawingEnded?(drawing, pageIndex)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        for view in textViews.values where view.isUserInteractionEnabled && view.frame.contains(point) {
            return true
        }
        if toolMode == .text { return true }
        guard toolMode == .pen || toolMode == .highlighter || toolMode == .eraser else { return false }
        // Pencil touches belong to the canvas. Finger touches outside an actual
        // text object return false so PDFKit can scroll/zoom the page.
        if let event {
            let touches = event.allTouches ?? []
            if !touches.isEmpty && !touches.contains(where: { $0.type == .pencil }) {
                return false
            }
        }
        return super.point(inside: point, with: event)
    }

    @objc private func handleBackgroundTap(_ recognizer: UITapGestureRecognizer) {
        guard toolMode == .text else { return }
        let point = recognizer.location(in: self)
        var hit = hitTest(point, with: nil)
        while let current = hit {
            if current.tag == 864_213 { return } // An existing text view handles its own tap.
            hit = current.superview
        }
        onTextTap?(nil, point)
    }

    private func rebuildTextViews() {
        let ids = Set(texts.map(\.id))
        for (id, view) in textViews where !ids.contains(id) {
            view.removeFromSuperview()
            textViews.removeValue(forKey: id)
        }
        for text in texts {
            let view: TextAnnotationView
            if let existing = textViews[text.id] {
                view = existing
            } else {
                view = TextAnnotationView(text: text)
                view.removeFromSuperview()
            }
            view.tag = 864_213
            view.text = text
            view.onTap = { [weak self] in
                guard let self else { return }
                let center = view.center
                self.onTextTap?(text.id, center)
            }
            view.onMoveBegan = { [weak self] in
                self?.onTextMoveBegan?(text.id, self?.pageIndex ?? 0)
            }
            view.onMove = { [weak self] center in
                guard let self else { return }
                let normalized = self.mapper.normalizedPoint(fromOverlayPoint: center)
                self.onTextMoved?(text.id, normalized)
            }
            view.onMoveEnded = { [weak self] in
                self?.onTextMoveEnded?(text.id, self?.pageIndex ?? 0)
            }
            if view.superview == nil { addSubview(view) }
            textViews[text.id] = view
        }
        rebuildTextFrames()
    }

    private func rebuildTextFrames() {
        for text in texts {
            guard let view = textViews[text.id] else { continue }
            let origin = mapper.overlayPoint(fromNormalized: CGPoint(x: text.x, y: text.y))
            let size = CGSize(width: text.width * bounds.width, height: text.height * bounds.height)
            view.frame = CGRect(origin: origin, size: size)
            view.updateFontScale(pageHeight: mapper.height)
        }
    }
}

private final class TextAnnotationView: UIView {
    var text: TextAnnotation {
        didSet { updateLabel() }
    }
    var onTap: (() -> Void)?
    var onMoveBegan: (() -> Void)?
    var onMove: ((CGPoint) -> Void)?
    var onMoveEnded: (() -> Void)?

    private let label = UILabel()
    private let borderLayer = CAShapeLayer()
    private var panStart: CGPoint = .zero

    init(text: TextAnnotation) {
        self.text = text
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        label.numberOfLines = 0
        label.backgroundColor = .clear
        label.isUserInteractionEnabled = false
        addSubview(label)
        layer.addSublayer(borderLayer)
        borderLayer.fillColor = UIColor.clear.cgColor
        borderLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.55).cgColor
        borderLayer.lineWidth = 1
        borderLayer.lineDashPattern = [4, 3]
        borderLayer.isHidden = true

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        updateLabel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: 4, dy: 3)
        borderLayer.frame = bounds
        borderLayer.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4).cgPath
    }

    func configure(mode: EditorMode) {
        borderLayer.isHidden = mode != .text
    }

    func updateFontScale(pageHeight: CGFloat) {
        // Overlay points equal PDF points before PDFKit's zoom transform.
        label.font = .systemFont(ofSize: text.fontSize)
        setNeedsLayout()
    }

    private func updateLabel() {
        label.text = text.text
        label.textColor = text.color.uiColor
        label.font = .systemFont(ofSize: text.fontSize)
        accessibilityLabel = text.text
        accessibilityIdentifier = "textAnnotation.\(text.id.uuidString)"
        isAccessibilityElement = true
        accessibilityTraits = [.staticText, .allowsDirectInteraction]
    }

    @objc private func tapped() { onTap?() }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        guard let superview else { return }
        switch recognizer.state {
        case .began:
            panStart = center
            onMoveBegan?()
        case .changed:
            let translation = recognizer.translation(in: superview)
            center = CGPoint(x: panStart.x + translation.x, y: panStart.y + translation.y)
            onMove?(center)
        case .ended, .cancelled, .failed:
            onMove?(center)
            onMoveEnded?()
        default:
            break
        }
    }
}
