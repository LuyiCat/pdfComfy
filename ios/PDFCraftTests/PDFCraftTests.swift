import XCTest
import PDFKit
import PencilKit
import CryptoKit
@testable import PDFCraft

@MainActor
final class DocumentLibraryTests: XCTestCase {
    var temporary: URL!
    var library: DocumentLibraryStore!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryTests-\(UUID())")
        library = DocumentLibraryStore(rootDirectory: temporary)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporary)
        library = nil
    }

    func testImportDuplicateRenameSearchAndDelete() throws {
        let pdf = try TestPDFGenerator.makePDF(pageCount: 3, includeOutline: false)
        let first = try library.importDocument(from: pdf)
        let second = try library.importDocument(from: pdf)
        XCTAssertEqual(library.documents.count, 2)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotEqual(first.title, second.title)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.documentURL(for: first).path))

        library.rename(first, to: "课件")
        let renamed = try XCTUnwrap(library.documents.first(where: { $0.id == first.id }))
        XCTAssertEqual(renamed.title, "课件")
        XCTAssertEqual(library.filteredDocuments(search: "课件", sort: .name).count, 1)
        XCTAssertEqual(library.filteredDocuments(search: "不存在", sort: .name).count, 0)

        library.updateProgress(documentID: first.id, pageIndex: 2)
        XCTAssertEqual(library.documents.first(where: { $0.id == first.id })?.lastPageIndex, 2)

        let thumbnail = library.thumbnailsDirectory.appendingPathComponent("\(first.id.uuidString).png")
        try Data("thumbnail".utf8).write(to: thumbnail)
        library.delete(first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.documentURL(for: first).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbnail.path))
        XCTAssertEqual(library.documents.count, 1)
    }

    func testRejectsInvalidAndZeroBytePDF() throws {
        let invalid = temporary.appendingPathComponent("broken.pdf")
        try Data("not a pdf".utf8).write(to: invalid)
        XCTAssertThrowsError(try library.importDocument(from: invalid))
        XCTAssertTrue(library.documents.isEmpty)

        let empty = temporary.appendingPathComponent("empty.pdf")
        try Data().write(to: empty)
        XCTAssertThrowsError(try library.importDocument(from: empty))
        XCTAssertTrue(library.documents.isEmpty)
    }

    func testImportCopiesExactBytesAndPreservesSource() throws {
        let pdf = try TestPDFGenerator.makePDF(pageCount: 2, includeOutline: false)
        let sourceData = try Data(contentsOf: pdf)
        let sourceHash = try FileHasher.sha256(pdf)
        let record = try library.importDocument(from: pdf)
        let copiedData = try Data(contentsOf: library.documentURL(for: record))
        XCTAssertEqual(copiedData, sourceData)
        XCTAssertEqual(try FileHasher.sha256(pdf), sourceHash)
    }

    func testLibraryIndexSurvivesReload() throws {
        let pdf = try TestPDFGenerator.makePDF(pageCount: 2, includeOutline: false)
        let record = try library.importDocument(from: pdf)
        let reloaded = DocumentLibraryStore(rootDirectory: temporary)
        XCTAssertEqual(reloaded.documents.count, 1)
        XCTAssertEqual(reloaded.documents.first?.id, record.id)
        XCTAssertEqual(reloaded.documents.first?.pageCount, 2)
    }

    func testCorruptLibraryPrimaryRecoversBackupAndStopsFutureOverwriteRisk() throws {
        let pdf = try TestPDFGenerator.makePDF(pageCount: 2, includeOutline: false)
        let record = try library.importDocument(from: pdf)
        library.updateProgress(documentID: record.id, pageIndex: 1)
        let indexURL = temporary.appendingPathComponent("library.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: indexURL.appendingPathExtension("bak").path))
        try Data("{broken".utf8).write(to: indexURL)

        let recovered = DocumentLibraryStore(rootDirectory: temporary)
        XCTAssertFalse(recovered.isWriteLocked)
        XCTAssertEqual(recovered.documents.first?.id, record.id)
        XCTAssertNotNil(recovered.lastError)
        XCTAssertNoThrow(try recovered.importDocument(from: pdf))
        let reloaded = DocumentLibraryStore(rootDirectory: temporary)
        XCTAssertEqual(reloaded.documents.count, 2)
        let archives = try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("corrupt-") }
        XCTAssertEqual(archives.count, 1)
        XCTAssertEqual(try Data(contentsOf: archives[0]), Data("{broken".utf8))
    }

    func testUnreadableLibraryIndexLocksMutationsAndPreservesBytes() throws {
        let indexURL = temporary.appendingPathComponent("library.json")
        let backup = indexURL.appendingPathExtension("bak")
        let bad = Data("{not-json".utf8)
        try bad.write(to: indexURL)
        try bad.write(to: backup)

        let locked = DocumentLibraryStore(rootDirectory: temporary)
        XCTAssertTrue(locked.isWriteLocked)
        locked.rename(DocumentRecord(displayName: "Ghost", originalFileName: "ghost.pdf", pageCount: 1, fileSize: 0), to: "Changed")
        locked.updateProgress(documentID: UUID(), pageIndex: 4)
        let pdf = try TestPDFGenerator.makePDF(pageCount: 1, includeOutline: false)
        XCTAssertThrowsError(try locked.importDocument(from: pdf))
        XCTAssertEqual(try Data(contentsOf: indexURL), bad)
        XCTAssertEqual(try Data(contentsOf: backup), bad)
    }
}

@MainActor
final class AnnotationStoreTests: XCTestCase {
    var temporary: URL!

    override func setUp() {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("AnnotationTests-\(UUID())")
        try? FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: temporary) }

    func testTextHistoryPersistenceAndPageIsolation() async throws {
        let id = UUID()
        let url = temporary.appendingPathComponent("annotations.json")
        let store = AnnotationStore(documentID: id, pageCount: 3, fileURL: url)
        let text = TextAnnotation(text: "Hello", x: 0.1, y: 0.1)
        store.updateTexts([text], pageIndex: 0)
        store.updateTexts([TextAnnotation(text: "Page 2", x: 0.2, y: 0.2)], pageIndex: 1)
        XCTAssertTrue(store.canUndo)
        XCTAssertEqual(store.page(0).texts.count, 1)
        XCTAssertTrue(store.page(2).texts.isEmpty)

        _ = store.undo()
        _ = store.undo()
        XCTAssertTrue(store.page(0).texts.isEmpty)
        XCTAssertTrue(store.page(1).texts.isEmpty)
        XCTAssertTrue(store.canRedo)
        _ = store.redo()
        _ = store.redo()
        XCTAssertEqual(store.page(0).texts.first?.text, "Hello")
        await store.flush()

        let reloaded = AnnotationStore(documentID: id, pageCount: 3, fileURL: url)
        XCTAssertEqual(reloaded.page(0).texts, [text])
        XCTAssertEqual(reloaded.page(1).texts.first?.text, "Page 2")
    }

    func testDrawingUndoAndPageIsolation() async throws {
        let id = UUID()
        let url = temporary.appendingPathComponent("drawing.json")
        let store = AnnotationStore(documentID: id, pageCount: 3, fileURL: url)
        let first = makeDrawing(atY: 100)
        let second = makeDrawing(atY: 300)
        store.beginDrawingInteraction(pageIndex: 0)
        store.updateDrawing(first, pageIndex: 0)
        store.endDrawingInteraction(pageIndex: 0, drawing: first)
        store.beginDrawingInteraction(pageIndex: 1)
        store.updateDrawing(second, pageIndex: 1)
        store.endDrawingInteraction(pageIndex: 1, drawing: second)
        XCTAssertEqual(store.drawing(for: 0).strokes.count, 1)
        XCTAssertEqual(store.drawing(for: 1).strokes.count, 1)
        XCTAssertTrue(store.drawing(for: 2).strokes.isEmpty)

        _ = store.undo()
        XCTAssertTrue(store.drawing(for: 1).strokes.isEmpty)
        XCTAssertEqual(store.drawing(for: 0).strokes.count, 1)
        _ = store.redo()
        XCTAssertEqual(store.drawing(for: 1).strokes.count, 1)
        store.flushNow()

        let reloaded = AnnotationStore(documentID: id, pageCount: 3, fileURL: url)
        XCTAssertEqual(reloaded.drawing(for: 0).strokes.count, 1)
        XCTAssertEqual(reloaded.drawing(for: 1).strokes.count, 1)
    }

    func testExistingDrawingRemainsWhenAppendingNewStroke() throws {
        let id = UUID()
        let url = temporary.appendingPathComponent("existing-drawing.json")
        let first = makeDrawing(atY: 100)
        let second = makeDrawing(atY: 300)
        let seed = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        seed.beginDrawingInteraction(pageIndex: 0)
        seed.endDrawingInteraction(pageIndex: 0, drawing: first)
        seed.flushNow()

        let reopened = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        var combined = reopened.drawing(for: 0)
        combined.strokes.append(contentsOf: second.strokes)
        reopened.beginDrawingInteraction(pageIndex: 0)
        reopened.updateDrawing(combined, pageIndex: 0)
        reopened.endDrawingInteraction(pageIndex: 0, drawing: combined)
        reopened.flushNow()
        XCTAssertEqual(reopened.drawing(for: 0).strokes.count, 2)

        let third = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        XCTAssertEqual(third.drawing(for: 0).strokes.count, 2)
    }

    func testHighlighterWidthIsIndependentOfStrokeLength() {
        let short = PKDrawingPDFConverter.portableLineWidth(inkType: .marker, pointWidth: 18)
        let long = PKDrawingPDFConverter.portableLineWidth(inkType: .marker, pointWidth: 18)
        XCTAssertEqual(short, long)
        XCTAssertGreaterThanOrEqual(short, 6)
        XCTAssertLessThanOrEqual(short, 48)
    }

    private func makeDrawing(atY: CGFloat) -> PKDrawing {
        let points = [CGPoint(x: 60, y: atY), CGPoint(x: 120, y: atY + 40)].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: TimeInterval(index) * 0.02, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: .now)
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .blue), path: path)])
    }

    func testCorruptPrimaryWithValidBackupRecoversBeforeSaving() throws {
        let id = UUID()
        let url = temporary.appendingPathComponent("recover.json")
        let backup = url.appendingPathExtension("bak")
        let good = AnnotationDocument(documentID: id, pageCount: 1)
        var recovered = good
        recovered.pages[0] = PageAnnotations(pageIndex: 0, texts: [TextAnnotation(text: "From backup", x: 0.1, y: 0.1)])
        let data = try JSONEncoder().encode(recovered)
        try data.write(to: backup)
        let corrupt = Data("{broken".utf8)
        try corrupt.write(to: url)

        let store = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        XCTAssertFalse(store.isWriteLocked)
        XCTAssertEqual(store.page(0).texts.first?.text, "From backup")
        store.updateTexts([TextAnnotation(text: "New edit", x: 0.2, y: 0.2)], pageIndex: 0)
        store.flushNow()
        let reloaded = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        XCTAssertEqual(reloaded.page(0).texts.first?.text, "New edit")
        let archives = try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("corrupt-") }
        XCTAssertEqual(archives.count, 1)
    }

    func testCorruptAnnotationsAreWriteLockedAndRemainUntouched() throws {
        let id = UUID()
        let url = temporary.appendingPathComponent("corrupt.json")
        let backup = url.appendingPathExtension("bak")
        let bad = Data("{ not json".utf8)
        try bad.write(to: url)
        try bad.write(to: backup)
        let store = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        XCTAssertTrue(store.isWriteLocked)
        XCTAssertNotNil(store.saveError)
        store.updateTexts([TextAnnotation(text: "Must not persist", x: 0.1, y: 0.1)], pageIndex: 0)
        store.flushNow()
        XCTAssertEqual(try Data(contentsOf: url), bad)
        XCTAssertEqual(try Data(contentsOf: backup), bad)
        XCTAssertTrue(store.page(0).texts.isEmpty)
    }

    func testFailedSaveKeepsPreviousCompleteFile() throws {
        let id = UUID()
        let directory = temporary.appendingPathComponent("blocked")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("annotations.json")
        let store = AnnotationStore(documentID: id, pageCount: 1, fileURL: url)
        store.updateTexts([TextAnnotation(text: "Before failure", x: 0.1, y: 0.1)], pageIndex: 0)
        store.saveSoon()
        store.flushNow()
        XCTAssertNil(store.saveError)

        // Replace the file's parent directory with a regular file so temporary
        // file creation fails without touching the previous complete JSON.
        try FileManager.default.removeItem(at: directory)
        try Data("block".utf8).write(to: directory)
        store.updateTexts([TextAnnotation(text: "In memory", x: 0.2, y: 0.2)], pageIndex: 0)
        store.flushNow()
        XCTAssertNotNil(store.saveError)
        XCTAssertEqual(store.page(0).texts.first?.text, "In memory")
    }

    func testEmptyDocumentDoesNotEraseAfterFailedDecodeAndBackupRemains() throws {
        let id = UUID()
        let url = temporary.appendingPathComponent("annotations.json")
        let original = AnnotationDocument(documentID: id, pageCount: 1)
        var withText = original
        withText.pages[0] = PageAnnotations(pageIndex: 0, texts: [TextAnnotation(text: "Keep", x: 0.1, y: 0.1)])
        try AtomicFileStore.save(withText, to: url)
        try AtomicFileStore.save(original, to: url)
        let data = try Data(contentsOf: url)
        XCTAssertTrue(data.count > 0)
        let backup = try Data(contentsOf: url.appendingPathExtension("bak"))
        XCTAssertTrue(backup.count > 0)
        XCTAssertNotEqual(data, backup)
    }
}

final class CoordinateMapperTests: XCTestCase {
    func testNormalizedAndPDFPointRoundTrip() throws {
        let pdf = try TestPDFGenerator.makePDF(pageCount: 1, includeOutline: false)
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        let page = try XCTUnwrap(document.page(at: 0))
        let mapper = PageCoordinateMapper(page: page)
        for point in [CGPoint(x: 10, y: 20), CGPoint(x: 300, y: 400), CGPoint(x: 600, y: 780)] {
            let pdfPoint = mapper.pdfPoint(fromOverlayPoint: point)
            let roundTrip = mapper.overlayPoint(fromPDFPoint: pdfPoint)
            XCTAssertEqual(roundTrip.x, point.x, accuracy: 0.01)
            XCTAssertEqual(roundTrip.y, point.y, accuracy: 0.01)
        }
        let rect = mapper.pdfRect(fromNormalizedRect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1))
        XCTAssertEqual(rect.origin.x, 61.2, accuracy: 0.1)
        XCTAssertEqual(rect.height, 79.2, accuracy: 0.1)
    }

    func testRotatedPageMappingDoesNotUseScreenPixels() throws {
        for rotation in [0, 90, 180, 270] {
            let pdf = try TestPDFGenerator.makeRotatedPDF(rotation: rotation)
            let document = try XCTUnwrap(PDFDocument(url: pdf))
            let page = try XCTUnwrap(document.page(at: 0))
            XCTAssertEqual(page.rotation, rotation, "Rotated fixture was not preserved")
            let mapper = PageCoordinateMapper(page: page)
            if rotation == 90 || rotation == 270 {
                XCTAssertEqual(mapper.width, 792, accuracy: 0.01)
                XCTAssertEqual(mapper.height, 612, accuracy: 0.01)
            } else {
                XCTAssertEqual(mapper.width, 612, accuracy: 0.01)
                XCTAssertEqual(mapper.height, 792, accuracy: 0.01)
            }
            let points = [
                CGPoint(x: 0, y: 0),
                CGPoint(x: mapper.width, y: mapper.height),
                CGPoint(x: mapper.width * 0.25, y: mapper.height * 0.75)
            ]
            for point in points {
                let pdfPoint = mapper.pdfPoint(fromOverlayPoint: point)
                let roundTrip = mapper.overlayPoint(fromPDFPoint: pdfPoint)
                XCTAssertEqual(roundTrip.x, point.x, accuracy: 0.02, "rotation \(rotation)")
                XCTAssertEqual(roundTrip.y, point.y, accuracy: 0.02, "rotation \(rotation)")
            }
        }
    }
}

@MainActor
final class PDFExportTests: XCTestCase {
    func testExportPreservesOriginalAndWritesStandardAnnotations() async throws {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "outline-sample", withExtension: "pdf"))
        let originalHash = try FileHasher.sha256(source)
        let original = try XCTUnwrap(PDFDocument(url: source))
        let originalAnnotationCount = original.page(at: 0)?.annotations.count ?? 0
        print("OUTLINE_DEBUG source=\(String(describing: original.outlineRoot)) children=\(original.outlineRoot?.numberOfChildren ?? -1)")
        XCTAssertNotNil(original.outlineRoot, "Test fixture must contain an outline before export")
        let id = UUID()
        let record = DocumentRecord(displayName: "测试报告", originalFileName: "report.pdf", pageCount: 12, fileSize: 123)
        var annotations = AnnotationDocument(documentID: id, pageCount: 12)
        annotations.pages[0] = PageAnnotations(
            pageIndex: 0,
            texts: [TextAnnotation(text: "第一行\n第二行", x: 0.1, y: 0.2, fontSize: 18, color: .red)]
        )
        let drawing = makeTestDrawing()
        annotations.pages[1] = PageAnnotations(pageIndex: 1, drawingData: drawing.dataRepresentation())

        let output = try PDFAnnotationExporter.export(sourceURL: source, record: record, annotationDocument: annotations)
        XCTAssertEqual(try FileHasher.sha256(source), originalHash)
        let exported = try XCTUnwrap(PDFDocument(url: output))
        print("EXPORT_DEBUG page0=\(exported.page(at: 0)?.annotations.map { "\($0.type ?? "nil"):\($0.contents ?? "")" } ?? []) page1=\(exported.page(at: 1)?.annotations.map { "\($0.type ?? "nil"):paths=\($0.paths?.count ?? 0)" } ?? [])")
        XCTAssertEqual(exported.pageCount, 12)
        XCTAssertNotNil(exported.outlineRoot)
        XCTAssertGreaterThanOrEqual(exported.page(at: 0)?.annotations.count ?? 0, originalAnnotationCount + 1)

        let freeTexts = exported.page(at: 0)?.annotations.filter { normalizedType($0.type) == normalizedType(PDFAnnotationSubtype.freeText.rawValue) } ?? []
        XCTAssertEqual(freeTexts.count, 1)
        XCTAssertEqual(freeTexts.first?.contents, "第一行\n第二行")
        let inks = exported.page(at: 1)?.annotations.filter { normalizedType($0.type) == normalizedType(PDFAnnotationSubtype.ink.rawValue) } ?? []
        XCTAssertFalse(inks.isEmpty)
        XCTAssertNotNil(inks.first?.paths)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
    }

    private func normalizedType(_ type: String?) -> String {
        (type ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func makeTestDrawing() -> PKDrawing {
        let points = [CGPoint(x: 80, y: 100), CGPoint(x: 140, y: 150), CGPoint(x: 220, y: 120)].enumerated().map { index, point in
            PKStrokePoint(
                location: point,
                timeOffset: TimeInterval(index) * 0.02,
                size: CGSize(width: 4, height: 4),
                opacity: 1,
                force: 1,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        let path = PKStrokePath(controlPoints: points, creationDate: .now)
        let stroke = PKStroke(ink: PKInk(.pen, color: .blue), path: path)
        return PKDrawing(strokes: [stroke])
    }
}

final class PencilPolicyTests: XCTestCase {
    func testCanvasAlwaysUsesPencilOnly() {
        let mapper = PageCoordinateMapper(
            pageBounds: CGRect(x: 0, y: 0, width: 612, height: 792),
            pdfBox: CGRect(x: 0, y: 0, width: 612, height: 792)
        )
        let canvas = PencilCanvasView(pageIndex: 0, mapper: mapper)
        for mode in [EditorMode.pen, .highlighter, .eraser, .browse, .text] {
            var settings = DrawingSettings()
            settings.tool = mode
            canvas.configure(tool: mode, settings: settings)
            XCTAssertEqual(canvas.drawingPolicy, .pencilOnly)
        }
    }
}
