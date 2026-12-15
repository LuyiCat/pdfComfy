import SwiftUI
import PDFKit

struct PDFKitReaderView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPageIndex: Int
    @Binding var scaleFactor: CGFloat
    var coordinator: ReaderCoordinator?
    var onPDFViewReady: ((PDFView) -> Void)?
    var onPDFViewMounted: ((PDFView) -> Void)?
    var onScaleChanged: ((CGFloat) -> Void)?
    var onTapPage: ((Int, CGPoint) -> Void)?

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.document = document
        // Page-controller layout is required for reliable PDFKit overlay
        // lifecycle callbacks on the supported simulator/iOS versions.
        pdfView.displayMode = .singlePage
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.pageBreakMargins = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        pdfView.autoScales = true
        pdfView.minScaleFactor = 0.25
        pdfView.maxScaleFactor = 8
        pdfView.displayBox = .cropBox
        pdfView.isInMarkupMode = true
        pdfView.backgroundColor = UIColor.systemGroupedBackground
        pdfView.usePageViewController(true)
        pdfView.delegate = context.coordinator
        context.coordinator.attach(pdfView: pdfView)
        DispatchQueue.main.async {
            onPDFViewReady?(pdfView)
        }
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        context.coordinator.parent = self
        onPDFViewMounted?(pdfView)
        if pdfView.document !== document { pdfView.document = document }
        if scaleFactor > 0, abs(pdfView.scaleFactor - scaleFactor) > 0.01 {
            // Don't fight scroll-view zoom callbacks on every SwiftUI update.
            if !context.coordinator.isUserZooming {
                pdfView.scaleFactor = scaleFactor
            }
        }
        if let page = document.page(at: currentPageIndex),
           pdfView.currentPage !== page,
           !context.coordinator.isNavigatingFromNotification {
            pdfView.go(to: page)
        }
    }

    func makeCoordinator() -> ReaderCoordinator {
        ReaderCoordinator(parent: self)
    }

    static func dismantleUIView(_ uiView: PDFView, coordinator: ReaderCoordinator) {
        coordinator.detach()
    }
}

@MainActor
final class ReaderCoordinator: NSObject, PDFViewDelegate {
    var parent: PDFKitReaderView
    private weak var pdfView: PDFView?
    private var observers: [NSObjectProtocol] = []
    private var lastReportedPage: Int?
    fileprivate var isUserZooming = false
    fileprivate var isNavigatingFromNotification = false

    init(parent: PDFKitReaderView) { self.parent = parent }

    func attach(pdfView: PDFView) {
        self.pdfView = pdfView
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .PDFViewPageChanged,
            object: pdfView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.pageChanged() }
        })
        observers.append(center.addObserver(
            forName: .PDFViewVisiblePagesChanged,
            object: pdfView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.visiblePagesChanged() }
        })
        observers.append(center.addObserver(
            forName: .PDFViewScaleChanged,
            object: pdfView,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scaleChanged() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.parent.onPDFViewReady?(pdfView) }
        })
    }

    func detach() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func pageChanged() {
        guard let pdfView, let page = pdfView.currentPage else { return }
        let index = pdfView.document?.index(for: page) ?? 0
        guard index != lastReportedPage else { return }
        lastReportedPage = index
        isNavigatingFromNotification = true
        parent.currentPageIndex = index
        DispatchQueue.main.async { self.isNavigatingFromNotification = false }
    }

    private func scaleChanged() {
        guard let pdfView else { return }
        parent.scaleFactor = pdfView.scaleFactor
        parent.onScaleChanged?(pdfView.scaleFactor)
    }

    private func visiblePagesChanged() {
        guard let pdfView, let page = pdfView.currentPage else { return }
        let index = pdfView.document?.index(for: page) ?? 0
        parent.currentPageIndex = index
    }
}

extension Notification.Name {
    static let pdfcraftNavigateToSelection = Notification.Name("pdfcraftNavigateToSelection")
}
