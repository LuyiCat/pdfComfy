import Foundation
import PencilKit
import PDFKit
import UIKit

struct PDFInkStroke {
    let path: UIBezierPath
    let color: UIColor
    let width: CGFloat
}

enum PKDrawingPDFConverter {
    /// Extracts center-line paths and their visual ink attributes.
    /// Pressure width is intentionally flattened for portable PDF Ink annotations;
    /// the original PKDrawing remains available for pressure-sensitive editing.
    static func strokes(from drawing: PKDrawing, mapper: PageCoordinateMapper) -> [PDFInkStroke] {
        drawing.strokes.compactMap { stroke in
            let points = interpolatedPoints(for: stroke)
            guard points.count > 1 else { return nil }
            let path = UIBezierPath()
            let transform = stroke.transform
            for (index, point) in points.enumerated() {
                let location = point.location.applying(transform)
                if index == 0 { path.move(to: location) } else { path.addLine(to: location) }
            }
            let pdfPath = mapper.pdfPath(from: path)
            let inkType = stroke.ink.inkType
            let alpha: CGFloat = inkType == .marker ? 0.38 : 1.0
            let pointWidth = points.map(\.size.width).max() ?? (inkType == .marker ? 18 : 2)
            let width = portableLineWidth(inkType: inkType, pointWidth: pointWidth)
            return PDFInkStroke(
                path: pdfPath,
                color: stroke.ink.color.withAlphaComponent(alpha),
                width: width
            )
        }
    }

    static func portableLineWidth(inkType: PKInk.InkType, pointWidth: CGFloat) -> CGFloat {
        inkType == .marker
            ? max(6, min(pointWidth, 48))
            : max(0.8, min(pointWidth, 24))
    }

    private static func interpolatedPoints(for stroke: PKStroke) -> [PKStrokePoint] {
        let path = stroke.path
        guard path.count > 0 else { return [] }
        if path.count == 1 { return [path[0]] }
        // Sample directly through the supported iOS 14 interpolation API. Avoid
        // PKFloatRange because its Objective-C name is refined differently by Swift.
        let sampleCount = min(120, max(2, path.count))
        let lastParameter = CGFloat(path.count - 1)
        return (0..<sampleCount).map { index in
            let parameter = lastParameter * CGFloat(index) / CGFloat(sampleCount - 1)
            return path.interpolatedPoint(at: parameter)
        }
    }
}

enum PDFAnnotationFactory {
    static func addInkStrokes(_ strokes: [PDFInkStroke], to page: PDFPage) -> Int {
        var groups: [InkStyleKey: [UIBezierPath]] = [:]
        for stroke in strokes {
            let key = InkStyleKey(color: stroke.color, width: stroke.width)
            groups[key, default: []].append(stroke.path)
        }

        var count = 0
        for (key, paths) in groups {
            let union = paths.reduce(CGRect.null) { $0.union($1.bounds) }
            guard !union.isNull, !union.isEmpty else { continue }
            let inset = max(key.width, 2) + 2
            let bounds = union.insetBy(dx: -inset, dy: -inset)
            let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
            annotation.color = key.color
            let border = PDFBorder()
            border.lineWidth = key.width
            border.style = .solid
            annotation.border = border
            for path in paths {
                let local = path.copy() as! UIBezierPath
                local.translate(by: CGVector(dx: -bounds.minX, dy: -bounds.minY))
                annotation.add(local)
            }
            annotation.shouldPrint = true
            annotation.shouldDisplay = true
            annotation.userName = "PDFCraft"
            page.addAnnotation(annotation)
            count += 1
        }
        return count
    }

    static func addText(_ text: TextAnnotation, to page: PDFPage, mapper: PageCoordinateMapper) -> PDFAnnotation? {
        let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalizedRect = CGRect(x: text.x, y: text.y, width: text.width, height: text.height)
        let pageRect = mapper.pdfRect(fromNormalizedRect: normalizedRect).insetBy(dx: -3, dy: -3)
        guard !pageRect.isNull, pageRect.width > 2, pageRect.height > 2 else { return nil }
        let annotation = PDFAnnotation(bounds: pageRect, forType: .freeText, withProperties: nil)
        annotation.contents = trimmed
        annotation.font = UIFont.systemFont(ofSize: text.fontSize)
        annotation.fontColor = text.color.uiColor
        annotation.color = UIColor.clear
        annotation.backgroundColor = UIColor.clear
        annotation.shouldPrint = true
        annotation.shouldDisplay = true
        annotation.userName = "PDFCraft"
        page.addAnnotation(annotation)
        return annotation
    }
}

private struct InkStyleKey: Hashable {
    let color: UIColor
    let width: CGFloat

    func hash(into hasher: inout Hasher) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        hasher.combine(Int((r * 1000).rounded()))
        hasher.combine(Int((g * 1000).rounded()))
        hasher.combine(Int((b * 1000).rounded()))
        hasher.combine(Int((a * 1000).rounded()))
        hasher.combine(Int((width * 10).rounded()))
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hashValue == rhs.hashValue
    }
}

private extension UIBezierPath {
    func translate(by vector: CGVector) {
        apply(CGAffineTransform(translationX: vector.dx, y: vector.dy))
    }
}
