import Foundation
import PDFKit
import UIKit

enum TestPDFGenerator {
    static func makePDF(pageCount: Int = 100, includeOutline: Bool = true) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("PDFCraft-Test-\(UUID().uuidString).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        let data = renderer.pdfData { context in
            for index in 0..<pageCount {
                context.beginPage()
                let title = "PDFCraft Test Document" as NSString
                title.draw(at: CGPoint(x: 54, y: 54), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 24),
                    .foregroundColor: UIColor.black
                ])
                let body = "Page \(index + 1). Searchable keyword: PencilAnnotation. 中文测试：阅读与手写。" as NSString
                body.draw(in: CGRect(x: 54, y: 110, width: 500, height: 100), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 16),
                    .foregroundColor: UIColor.darkText
                ])
                let footer = "Page \(index + 1) of \(pageCount)" as NSString
                footer.draw(at: CGPoint(x: 54, y: 720), withAttributes: [.font: UIFont.systemFont(ofSize: 11)])


            }
        }
        try data.write(to: url)

        if let document = PDFDocument(url: url), let firstPage = document.page(at: 0) {
            let annotation = PDFAnnotation(bounds: CGRect(x: 380, y: 620, width: 150, height: 44), forType: .text, withProperties: nil)
            annotation.contents = "Original annotation"
            annotation.color = .systemYellow
            firstPage.addAnnotation(annotation)
            if includeOutline {
                let root = PDFOutline()
                root.label = "Contents"
                if let firstPage = document.page(at: 0) {
                    root.destination = PDFDestination(page: firstPage, at: CGPoint(x: 0, y: 792))
                }
                for index in stride(from: 0, to: pageCount, by: 10) {
                    let item = PDFOutline()
                    item.label = "Chapter \(index / 10 + 1)"
                    if let page = document.page(at: index) {
                        item.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: 792))
                    }
                    root.insertChild(item, at: root.numberOfChildren)
                }
                document.outlineRoot = root
            }
            let improved = url.appendingPathExtension("annotated.pdf")
            if document.write(to: improved) {
                try? FileManager.default.removeItem(at: url)
                return improved
            }
        }
        return url
    }

    static func makeRotatedPDF(rotation: Int) throws -> URL {
        let url = try makePDF(pageCount: 1, includeOutline: false)
        guard let document = PDFDocument(url: url), let page = document.page(at: 0) else { return url }
        page.rotation = rotation
        let rotated = url.deletingPathExtension().appendingPathExtension("rotated-\(rotation).pdf")
        guard document.write(to: rotated) else { return url }
        return rotated
    }
}
