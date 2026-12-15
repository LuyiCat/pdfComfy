import Foundation
import PDFKit
import PencilKit

enum PDFAnnotationExporter {
    static func export(
        sourceURL: URL,
        record: DocumentRecord,
        annotationDocument: AnnotationDocument,
        destinationDirectory: URL? = nil
    ) throws -> URL {
        guard let document = PDFDocument(url: sourceURL) else {
            throw ExportError.cannotOpenSource
        }

        for (pageIndex, pageAnnotations) in annotationDocument.pages {
            guard let page = document.page(at: pageIndex) else { continue }
            let mapper = PageCoordinateMapper(page: page)
            if let data = pageAnnotations.drawingData,
               let drawing = try? PKDrawing(data: data) {
                let strokes = PKDrawingPDFConverter.strokes(from: drawing, mapper: mapper)
                _ = PDFAnnotationFactory.addInkStrokes(strokes, to: page)
            }
            for text in pageAnnotations.texts where !text.trimmedText.isEmpty {
                _ = PDFAnnotationFactory.addText(text, to: page, mapper: mapper)
            }
        }

        let directory = destinationDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFCraftExports", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = sanitizedFileName(record.displayName)
        let url = directory.appendingPathComponent("\(base)-Annotated-\(UUID().uuidString.prefix(6)).pdf")
        guard document.write(to: url) else { throw ExportError.writeFailed }
        return url
    }

    static func sanitizedFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let parts = name.components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return parts.isEmpty ? "Document" : parts
    }
}

enum ExportError: LocalizedError {
    case cannotOpenSource
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .cannotOpenSource: String(localized: "无法打开原始 PDF，导出未开始。")
        case .writeFailed: String(localized: "无法写入导出文件。请检查本机存储空间后重试。")
        }
    }
}
