import Foundation
import PencilKit

@MainActor
final class AnnotationStore: ObservableObject {
    @Published private(set) var document: AnnotationDocument
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var saveError: String?
    @Published private(set) var isWriteLocked = false
    private(set) var loadFailure: String?

    let documentID: UUID
    let pageCount: Int
    private let fileURL: URL
    private let backupURL: URL
    private var undoSnapshots: [PageSnapshot] = []
    private var redoSnapshots: [PageSnapshot] = []
    private let maxHistory = 60
    private var saveTask: Task<Void, Never>?
    private var revision = 0
    private var interactionSnapshots: [Int: PageAnnotations] = [:]

    struct PageSnapshot {
        let pageIndex: Int
        let page: PageAnnotations
    }

    init(documentID: UUID, pageCount: Int, fileURL: URL, backupURL: URL? = nil) {
        self.documentID = documentID
        self.pageCount = pageCount
        self.fileURL = fileURL
        let resolvedBackup = backupURL ?? fileURL.appendingPathExtension("bak")
        self.backupURL = resolvedBackup
        if FileManager.default.fileExists(atPath: fileURL.path) ||
            FileManager.default.fileExists(atPath: resolvedBackup.path) {
            do {
                switch try AtomicFileStore.loadWithRecovery(AnnotationDocument.self, from: fileURL) {
                case .primary(let loaded):
                    document = loaded
                case .recoveredFromBackup(let recovered):
                    // Preserve the corrupt primary for diagnosis and promote the
                    // known-good backup to a new primary before allowing writes.
                    let corruptArchive = fileURL.appendingPathExtension("corrupt-\(UUID().uuidString).json")
                    if FileManager.default.fileExists(atPath: fileURL.path) {
                        try FileManager.default.copyItem(at: fileURL, to: corruptArchive)
                    }
                    let data = try JSONEncoder().encode(recovered)
                    try data.write(to: fileURL, options: [.atomic])
                    document = recovered
                    saveError = String(localized: "主批注文件曾损坏，已从最近备份恢复。原损坏文件已保留在 App 数据目录。")
                }
            } catch {
                document = AnnotationDocument(documentID: documentID, pageCount: pageCount)
                isWriteLocked = true
                loadFailure = error.localizedDescription
                saveError = String(localized: "批注文件无法读取。为避免覆盖原数据，已暂停保存；请导出原文并检查文件。")
            }
        } else {
            document = AnnotationDocument(documentID: documentID, pageCount: pageCount)
        }
        document.pageCount = pageCount
    }

    func page(_ index: Int) -> PageAnnotations {
        document.page(index)
    }

    func drawing(for pageIndex: Int) -> PKDrawing {
        guard let data = document.pages[pageIndex]?.drawingData,
              let drawing = try? PKDrawing(data: data) else { return PKDrawing() }
        return drawing
    }

    func beginDrawingInteraction(pageIndex: Int) {
        guard !isWriteLocked else { return }
        interactionSnapshots[pageIndex] = document.page(pageIndex)
    }

    func updateDrawing(_ drawing: PKDrawing, pageIndex: Int, recordHistory: Bool = false) {
        guard !isWriteLocked else { return }
        var page = document.page(pageIndex)
        let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
        guard page.drawingData != data else { return }
        page.drawingData = data
        document.pages[pageIndex] = page
        scheduleSave()
    }

    func endDrawingInteraction(pageIndex: Int, drawing: PKDrawing) {
        guard !isWriteLocked else { return }
        let data = drawing.strokes.isEmpty ? nil : drawing.dataRepresentation()
        var page = document.page(pageIndex)
        let old = interactionSnapshots.removeValue(forKey: pageIndex) ?? page
        page.drawingData = data
        guard old != page else { return }
        pushUndo(PageSnapshot(pageIndex: pageIndex, page: old))
        document.pages[pageIndex] = page
        scheduleSave()
    }

    func updateTexts(_ texts: [TextAnnotation], pageIndex: Int, previous: PageAnnotations? = nil, recordHistory: Bool = true) {
        guard !isWriteLocked else { return }
        let old = previous ?? document.page(pageIndex)
        guard old.texts != texts else { return }
        if recordHistory { pushUndo(PageSnapshot(pageIndex: pageIndex, page: old)) }
        var page = document.page(pageIndex)
        page.texts = texts
        document.pages[pageIndex] = page
        scheduleSave()
    }

    func replacePage(_ page: PageAnnotations, previous: PageAnnotations? = nil, recordHistory: Bool = true) {
        guard !isWriteLocked else { return }
        let old = previous ?? document.page(page.pageIndex)
        guard old != page else { return }
        if recordHistory { pushUndo(PageSnapshot(pageIndex: page.pageIndex, page: old)) }
        document.pages[page.pageIndex] = page
        scheduleSave()
    }

    func undo() -> Int? {
        guard !isWriteLocked, let snapshot = undoSnapshots.popLast() else { return nil }
        redoSnapshots.append(PageSnapshot(pageIndex: snapshot.pageIndex, page: document.page(snapshot.pageIndex)))
        document.pages[snapshot.pageIndex] = snapshot.page
        updateHistoryFlags()
        scheduleSave()
        objectWillChange.send()
        return snapshot.pageIndex
    }

    func redo() -> Int? {
        guard !isWriteLocked, let snapshot = redoSnapshots.popLast() else { return nil }
        undoSnapshots.append(PageSnapshot(pageIndex: snapshot.pageIndex, page: document.page(snapshot.pageIndex)))
        document.pages[snapshot.pageIndex] = snapshot.page
        updateHistoryFlags()
        scheduleSave()
        objectWillChange.send()
        return snapshot.pageIndex
    }

    func flush() async {
        flushNow()
    }

    func flushNow() {
        saveTask?.cancel()
        saveTask = nil
        persistNow()
    }

    func saveSoon() { scheduleSave() }

    private func pushUndo(_ snapshot: PageSnapshot) {
        undoSnapshots.append(snapshot)
        if undoSnapshots.count > maxHistory { undoSnapshots.removeFirst(undoSnapshots.count - maxHistory) }
        redoSnapshots.removeAll()
        updateHistoryFlags()
    }

    private func updateHistoryFlags() {
        canUndo = !undoSnapshots.isEmpty
        canRedo = !redoSnapshots.isEmpty
    }

    private func scheduleSave() {
        revision += 1
        let currentRevision = revision
        updateHistoryFlags()
        objectWillChange.send()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, let self, currentRevision == self.revision else { return }
            self.persistNow()
        }
    }

    private func persistNow() {
        guard !isWriteLocked else { return }
        var value = document
        value.updatedAt = .now
        value.pages = value.pages.filter { !$0.value.isEmpty }
        do {
            try AtomicFileStore.save(value, to: fileURL)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}
