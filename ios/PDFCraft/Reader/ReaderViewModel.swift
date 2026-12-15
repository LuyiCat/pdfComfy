import Foundation
import PDFKit
import Combine

struct SearchResult: Identifiable, Equatable {
    let id: UUID
    let pageIndex: Int
    let text: String
    let selection: PDFSelection?

    init(selection: PDFSelection, document: PDFDocument) {
        id = UUID()
        let pages = selection.pages
        pageIndex = pages.first.flatMap { document.index(for: $0) } ?? 0
        text = selection.string ?? ""
        self.selection = selection
    }

    static func == (lhs: SearchResult, rhs: SearchResult) -> Bool {
        lhs.id == rhs.id
    }
}

struct OutlineItem: Identifiable {
    let id = UUID()
    let title: String
    let pageIndex: Int
    let children: [OutlineItem]?
}

@MainActor
final class ReaderViewModel: NSObject, ObservableObject {
    let record: DocumentRecord
    let document: PDFDocument
    let annotations: AnnotationStore

    @Published var currentPageIndex: Int
    @Published var scaleFactor: CGFloat = 1
    @Published var mode: EditorMode = .browse
    @Published var settings = DrawingSettings()
    @Published var searchText = ""
    @Published private(set) var searchResults: [SearchResult] = []
    @Published private(set) var isSearching = false
    @Published var errorMessage: String?
    @Published var showingInspector = false
    @Published var inspectorTab: InspectorTab = .thumbnails
    @Published var showingTextEditor: TextEditorDraft?
    @Published var selectedTextID: UUID?
    @Published var exportURL: URL?
    @Published var isExporting = false
    let didFailToOpen: Bool

    let fileURL: URL
    private weak var pdfView: PDFView?
    private var searchTask: Task<Void, Never>?
    private var didRestoreProgress = false
    private var cancellables = Set<AnyCancellable>()
    private var textMoveSnapshots: [Int: PageAnnotations] = [:]
    private weak var library: DocumentLibraryStore?
    private var lastProgressSave = Date.distantPast
    private var progressTailTask: Task<Void, Never>?
    private var canvasCache: [Int: PencilCanvasView] = [:]
    private var historyRevisionByPage: [Int: Int] = [:]
    private var historyRevision = 0
    private var loadedDrawingPages = Set<Int>()

    enum InspectorTab: String, CaseIterable, Identifiable {
        case thumbnails
        case outline
        case search
        case annotations
        var id: String { rawValue }
    }

    struct TextAnnotationListItem: Identifiable {
        let id: UUID
        let pageIndex: Int
        let text: TextAnnotation
    }

    var textAnnotationItems: [TextAnnotationListItem] {
        annotations.document.pages.values
            .sorted { $0.pageIndex < $1.pageIndex }
            .flatMap { page in page.texts.map { TextAnnotationListItem(id: $0.id, pageIndex: page.pageIndex, text: $0) } }
    }

    func openTextAnnotation(_ item: TextAnnotationListItem) {
        goToPage(item.pageIndex)
        showingInspector = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.edit(item.text, pageIndex: item.pageIndex)
        }
    }

    init(record: DocumentRecord, fileURL: URL, library: DocumentLibraryStore) {
        self.record = record
        self.fileURL = fileURL
        self.library = library
        let openedDocument = PDFDocument(url: fileURL)
        self.document = openedDocument ?? PDFDocument()
        self.didFailToOpen = openedDocument == nil
        currentPageIndex = record.clampedPageIndex
        annotations = AnnotationStore(
            documentID: record.id,
            pageCount: document.pageCount,
            fileURL: library.annotationsURL(for: record.id),
            backupURL: library.annotationBackupURL(for: record.id)
        )
        super.init()
        if didFailToOpen {
            errorMessage = String(localized: "无法打开这份 PDF。文件可能已被移动或损坏，请返回书库后重新导入。")
        }
        annotations.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func installOverlayProvider(pdfView: PDFView) {
        if self.pdfView !== pdfView { self.pdfView = pdfView }
        guard pdfView.pageOverlayViewProvider !== self else { return }
        pdfView.pageOverlayViewProvider = self
        let currentDocument = pdfView.document
        pdfView.document = nil
        pdfView.document = currentDocument
        pdfView.isInMarkupMode = true
        DispatchQueue.main.async {
            pdfView.layoutDocumentView()
            pdfView.setNeedsDisplay()
        }
    }

    func restoreReadingPosition(pdfView: PDFView) {
        self.pdfView = pdfView
        guard !didRestoreProgress else { return }
        didRestoreProgress = true
        let saved = library?.progress(for: record.id) ?? record
        let target = saved.clampedPageIndex
        let destination = saved.readingOffsetX.flatMap { x in
            saved.readingOffsetY.map { y in CGPoint(x: x, y: y) }
        }
        let savedScale = saved.readingScale
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak pdfView] in
            guard let self, let pdfView, let page = document.page(at: target) else { return }
            if let destination {
                pdfView.go(to: PDFDestination(page: page, at: destination))
            } else {
                pdfView.go(to: page)
            }
            if let savedScale, savedScale > 0 {
                pdfView.scaleFactor = min(max(savedScale, pdfView.minScaleFactor), pdfView.maxScaleFactor)
            }
        }
    }

    func goToPage(_ index: Int) {
        guard let page = document.page(at: index) else { return }
        currentPageIndex = index
        pdfView?.go(to: page)
    }

    func goToPreviousPage() { goToPage(currentPageIndex - 1) }
    func goToNextPage() { goToPage(currentPageIndex + 1) }

    func go(to selection: PDFSelection) {
        pdfView?.go(to: selection)
        if let page = selection.pages.first {
            currentPageIndex = document.index(for: page)
        }
    }

    func go(to outline: OutlineItem) {
        goToPage(outline.pageIndex)
    }

    func updatePage(index: Int, library: DocumentLibraryStore) {
        guard index >= 0, index < document.pageCount else { return }
        currentPageIndex = index
        scheduleProgressSave(library: library)
    }

    func scheduleProgressSave(library: DocumentLibraryStore) {
        let now = Date.now
        guard now.timeIntervalSince(lastProgressSave) > 1.2 else {
            scheduleProgressTailSave(library: library)
            return
        }
        lastProgressSave = now
        progressTailTask?.cancel()
        progressTailTask = nil
        library.updateProgress(
            documentID: record.id,
            pageIndex: currentPageIndex,
            destination: pdfView?.currentDestination,
            scale: pdfView?.scaleFactor
        )
    }

    private func scheduleProgressTailSave(library: DocumentLibraryStore) {
        guard progressTailTask == nil else { return }
        progressTailTask = Task { [weak self, weak library] in
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            guard !Task.isCancelled, let self, let library else { return }
            self.lastProgressSave = .now
            library.updateProgress(
                documentID: self.record.id,
                pageIndex: self.currentPageIndex,
                destination: self.pdfView?.currentDestination,
                scale: self.pdfView?.scaleFactor
            )
            self.progressTailTask = nil
        }
    }

    func saveProgressNow() {
        progressTailTask?.cancel()
        progressTailTask = nil
        lastProgressSave = .now
        library?.updateProgress(
            documentID: record.id,
            pageIndex: currentPageIndex,
            destination: pdfView?.currentDestination,
            scale: pdfView?.scaleFactor
        )
    }

    func outlineItems() -> [OutlineItem] {
        guard let root = document.outlineRoot else { return [] }
        return (0..<root.numberOfChildren).compactMap { index in
            guard let item = root.child(at: index) else { return nil }
            return makeOutlineItem(item)
        }
    }

    private func makeOutlineItem(_ item: PDFOutline) -> OutlineItem {
        let page = item.destination?.page
        let pageIndex = page.map { document.index(for: $0) } ?? 0
        let children = (0..<item.numberOfChildren).compactMap { item.child(at: $0) }.map(makeOutlineItem)
        return OutlineItem(title: item.label ?? "第 \(pageIndex + 1) 页", pageIndex: pageIndex, children: children.isEmpty ? nil : children)
    }

    func search() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, let self else { return }
            let results = self.document.findString(query, withOptions: [.caseInsensitive, .literal])
            guard !Task.isCancelled else { return }
            self.searchResults = results.prefix(300).map { SearchResult(selection: $0, document: self.document) }
            self.isSearching = false
        }
    }

    func cancelSearch() {
        searchTask?.cancel()
        document.cancelFindString()
        searchResults = []
        isSearching = false
    }

    func selectMode(_ newMode: EditorMode) {
        let newMode = annotations.isWriteLocked ? .browse : newMode
        mode = newMode
        pdfView?.isInMarkupMode = newMode != .browse
        selectedTextID = nil
        for canvas in allCanvasViews() {
            canvas.configure(tool: newMode, settings: settings)
        }
        if newMode == .text {
            // Tap-to-add is handled by the transparent text interaction layer.
        }
    }

    func updateToolSettings() {
        for canvas in allCanvasViews() {
            canvas.configure(tool: mode, settings: settings)
        }
    }

    func canvas(for pageIndex: Int) -> PencilCanvasView? {
        allCanvasViews().first { $0.pageIndex == pageIndex }
    }

    private func allCanvasViews() -> [PencilCanvasView] {
        guard let pdfView else { return [] }
        var result: [PencilCanvasView] = []
        func visit(_ view: UIView) {
            if let canvas = view as? PencilCanvasView { result.append(canvas) }
            view.subviews.forEach(visit)
        }
        visit(pdfView)
        return result
    }

    func flushVisibleDrawings() {
        for canvas in allCanvasViews() { canvas.commitDrawing() }
        annotations.saveSoon()
    }

    func handleBackground() {
        flushVisibleDrawings()
        saveProgressNow()
        Task { await annotations.flush() }
    }

    func addText(at normalizedPoint: CGPoint, pageIndex: Int) {
        guard !annotations.isWriteLocked, mode == .text else { return }
        let width = min(0.48, max(0.24, 240 / max(pageWidth(pageIndex), 1)))
        let height = min(0.24, max(0.10, 84 / max(pageHeight(pageIndex), 1)))
        let x = min(max(0.02, normalizedPoint.x - width / 2), 1 - width - 0.02)
        let y = min(max(0.02, normalizedPoint.y - 0.03), 1 - height - 0.02)
        var text = TextAnnotation(x: x, y: y, width: width, height: height, fontSize: settings.textFontSize, color: settings.color)
        text.text = ""
        showingTextEditor = TextEditorDraft(id: text.id, pageIndex: pageIndex, text: text, isNew: true)
    }

    func edit(_ text: TextAnnotation, pageIndex: Int) {
        guard !annotations.isWriteLocked, mode == .text || mode == .browse else { return }
        showingTextEditor = TextEditorDraft(id: text.id, pageIndex: pageIndex, text: text, isNew: false)
    }

    func saveText(_ draft: TextEditorDraft) {
        guard !annotations.isWriteLocked, showingTextEditor?.id == draft.id else { return }
        var page = annotations.page(draft.pageIndex)
        let previous = page
        if let index = page.texts.firstIndex(where: { $0.id == draft.id }) {
            if draft.text.trimmedText.isEmpty {
                page.texts.remove(at: index)
            } else {
                page.texts[index] = fittedText(draft.text, pageIndex: draft.pageIndex)
                page.texts[index].updatedAt = .now
            }
        } else if !draft.text.trimmedText.isEmpty {
            page.texts.append(fittedText(draft.text, pageIndex: draft.pageIndex))
        }
        annotations.updateTexts(page.texts, pageIndex: draft.pageIndex, previous: previous)
        showingTextEditor = nil
        refreshVisiblePage(draft.pageIndex)
    }

    private func fittedText(_ text: TextAnnotation, pageIndex: Int) -> TextAnnotation {
        var result = text
        let widthPoints = max(80, text.width * pageWidth(pageIndex) - 8)
        let font = UIFont.systemFont(ofSize: text.fontSize)
        let bounding = (text.text as NSString).boundingRect(
            with: CGSize(width: widthPoints, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        let heightPoints = ceil(bounding.height) + 12
        result.height = min(max(text.height, Double(heightPoints / max(pageHeight(pageIndex), 1))), 0.8)
        return result
    }

    func deleteText(id: UUID, pageIndex: Int) {
        guard !annotations.isWriteLocked else { return }
        var page = annotations.page(pageIndex)
        let previous = page
        page.texts.removeAll { $0.id == id }
        annotations.updateTexts(page.texts, pageIndex: pageIndex, previous: previous)
        selectedTextID = nil
        if showingTextEditor?.id == id { showingTextEditor = nil }
        refreshVisiblePage(pageIndex)
    }

    func moveText(id: UUID, pageIndex: Int, normalizedPoint: CGPoint) {
        guard !annotations.isWriteLocked else { return }
        var page = annotations.page(pageIndex)
        guard let index = page.texts.firstIndex(where: { $0.id == id }) else { return }
        let width = page.texts[index].width
        let height = page.texts[index].height
        page.texts[index].x = min(max(0, normalizedPoint.x - width / 2), 1 - width)
        page.texts[index].y = min(max(0, normalizedPoint.y - height / 2), 1 - height)
        annotations.replacePage(page, recordHistory: false)
        // The text view has already moved itself. Rebuilding it during a pan
        // would cancel the gesture, so only persist the model here.
    }

    func beginMovingText(id: UUID, pageIndex: Int) {
        guard !annotations.isWriteLocked else { return }
        textMoveSnapshots[pageIndex] = annotations.page(pageIndex)
    }

    func finishMovingText(id: UUID, pageIndex: Int) {
        guard !annotations.isWriteLocked,
              let before = textMoveSnapshots.removeValue(forKey: pageIndex) else { return }
        annotations.updateTexts(annotations.page(pageIndex).texts, pageIndex: pageIndex, previous: before)
    }

    func refreshAfterHistory(_ pageIndex: Int) {
        historyRevision += 1
        historyRevisionByPage[pageIndex] = historyRevision
        loadedDrawingPages.remove(pageIndex)
        if let canvas = canvas(for: pageIndex) {
            canvas.restoreDrawing(annotations.drawing(for: pageIndex))
            canvas.reloadTexts(annotations.page(pageIndex).texts, mapper: mapper(for: pageIndex))
        }
        refreshVisiblePage(pageIndex)
    }

    func refreshVisiblePage(_ pageIndex: Int) {
        guard let page = document.page(at: pageIndex) else { return }
        // PDFKit redraws its annotation/overlay hierarchy after a document change.
        pdfView?.setNeedsDisplay()
        if let canvas = canvas(for: pageIndex) {
            canvas.reloadTexts(annotations.page(pageIndex).texts, mapper: mapper(for: pageIndex))
        }
        _ = page
    }

    func mapper(for pageIndex: Int) -> PageCoordinateMapper {
        guard let page = document.page(at: pageIndex) else {
            return PageCoordinateMapper(pageBounds: CGRect(x: 0, y: 0, width: 612, height: 792), pdfBox: CGRect(x: 0, y: 0, width: 612, height: 792))
        }
        return PageCoordinateMapper(page: page)
    }

    func pageWidth(_ index: Int) -> CGFloat { mapper(for: index).width }
    func pageHeight(_ index: Int) -> CGFloat { mapper(for: index).height }

    func cleanupExport() {
        guard let url = exportURL else { return }
        try? FileManager.default.removeItem(at: url)
        exportURL = nil
    }

    func export(library: DocumentLibraryStore) async {
        guard !annotations.isWriteLocked else {
            errorMessage = annotations.saveError
            return
        }
        flushVisibleDrawings()
        await annotations.flush()
        isExporting = true
        defer { isExporting = false }
        do {
            let url = try PDFAnnotationExporter.export(
                sourceURL: fileURL,
                record: record,
                annotationDocument: annotations.document
            )
            exportURL = url
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct TextEditorDraft: Identifiable, Equatable {
    let id: UUID
    let pageIndex: Int
    var text: TextAnnotation
    let isNew: Bool
}

extension ReaderViewModel: PDFPageOverlayViewProvider {
    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return nil }
        let canvas: PencilCanvasView
        if let cached = canvasCache[pageIndex] {
            canvas = cached
        } else {
            canvas = PencilCanvasView(pageIndex: pageIndex, mapper: mapper(for: pageIndex))
            canvasCache[pageIndex] = canvas
        }
        canvas.pageBindingIndex = pageIndex
        if !loadedDrawingPages.contains(pageIndex) || historyRevisionByPage[pageIndex] == historyRevision {
            canvas.restoreDrawing(annotations.drawing(for: pageIndex))
            loadedDrawingPages.insert(pageIndex)
            historyRevisionByPage.removeValue(forKey: pageIndex)
        }
        canvas.reloadTexts(annotations.page(pageIndex).texts, mapper: mapper(for: pageIndex))
        canvas.setNeedsLayout()
        canvas.configure(tool: mode, settings: settings)
        canvas.onDrawingBegan = { [weak self] index in
            self?.annotations.beginDrawingInteraction(pageIndex: index)
        }
        canvas.onDrawingChanged = { [weak self] drawing, index, finished in
            self?.annotations.updateDrawing(drawing, pageIndex: index)
        }
        canvas.onDrawingEnded = { [weak self] drawing, index in
            self?.annotations.endDrawingInteraction(pageIndex: index, drawing: drawing)
        }
        canvas.onTextTap = { [weak self] textID, point in
            guard let self else { return }
            if let textID,
               let text = self.annotations.page(pageIndex).texts.first(where: { $0.id == textID }) {
                self.edit(text, pageIndex: pageIndex)
            } else {
                let normalized = self.mapper(for: pageIndex).normalizedPoint(fromOverlayPoint: point)
                self.addText(at: normalized, pageIndex: pageIndex)
            }
        }
        canvas.onTextMoveBegan = { [weak self] textID, index in
            self?.beginMovingText(id: textID, pageIndex: index)
        }
        canvas.onTextMoved = { [weak self] textID, point in
            self?.moveText(id: textID, pageIndex: pageIndex, normalizedPoint: point)
        }
        canvas.onTextMoveEnded = { [weak self] textID, index in
            self?.finishMovingText(id: textID, pageIndex: index)
        }
        return canvas
    }

    func pdfView(_ pdfView: PDFView, willDisplayOverlayView overlayView: UIView, for page: PDFPage) {
        guard let canvas = overlayView as? PencilCanvasView else { return }
        let pageIndex = document.index(for: page)
        canvas.pageBindingIndex = pageIndex
        canvas.reloadTexts(annotations.page(pageIndex).texts, mapper: mapper(for: pageIndex))
        canvas.setNeedsLayout()
        canvas.configure(tool: mode, settings: settings)
        DispatchQueue.main.async { canvas.setNeedsLayout(); canvas.layoutIfNeeded() }
    }

    func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
        guard let canvas = overlayView as? PencilCanvasView else { return }
        canvas.commitDrawing()
        // Keep the page-bound canvas cached. PDFKit may ask for it again during
        // layout and removing it here can create a second overlay for one page.
    }
}
