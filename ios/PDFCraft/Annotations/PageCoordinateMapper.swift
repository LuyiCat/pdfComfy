import Foundation
import PDFKit
import UIKit

/// Maps normalized, top-left overlay coordinates to PDF page coordinates.
/// Only quarter-turn rotations are produced by PDFKit; handling them explicitly
/// keeps display bounds and annotation-space bounds independent of zoom.
struct PageCoordinateMapper {
    let pageBounds: CGRect
    let pdfBox: CGRect
    let rotation: Int
    let pageTransform: CGAffineTransform
    private let displayRect: CGRect

    init(page: PDFPage, displayBox: PDFDisplayBox = .cropBox) {
        let bounds = page.bounds(for: displayBox)
        pdfBox = bounds
        rotation = ((page.rotation % 360) + 360) % 360
        let transform = page.transform(for: displayBox)
        pageTransform = transform
        let transformed = bounds.applying(transform)
        displayRect = transformed
        pageBounds = CGRect(x: 0, y: 0, width: transformed.width, height: transformed.height)
    }

    init(pageBounds: CGRect, pdfBox: CGRect, rotation: Int = 0) {
        self.pageBounds = pageBounds
        self.pdfBox = pdfBox
        self.rotation = ((rotation % 360) + 360) % 360
        displayRect = CGRect(origin: .zero, size: pageBounds.size)
        pageTransform = .identity
    }

    var width: CGFloat { pageBounds.width }
    var height: CGFloat { pageBounds.height }

    private var nxScale: CGFloat { 1 / max(width, 1) }
    private var nyScale: CGFloat { 1 / max(height, 1) }

    func normalizedPoint(fromOverlayPoint point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * nxScale, y: point.y * nyScale)
    }

    func overlayPoint(fromNormalized point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * width, y: point.y * height)
    }

    func pdfPoint(fromNormalized n: CGPoint) -> CGPoint {
        let nx = min(max(n.x, 0), 1)
        let ny = min(max(n.y, 0), 1)
        let displayPoint = CGPoint(
            x: displayRect.minX + nx * width,
            y: displayRect.minY + (1 - ny) * height
        )
        return displayPoint.applying(pageTransform.inverted())
    }

    func normalizedPoint(fromPDFPoint point: CGPoint) -> CGPoint {
        let displayPoint = point.applying(pageTransform)
        return CGPoint(
            x: (displayPoint.x - displayRect.minX) / max(width, 1),
            y: 1 - (displayPoint.y - displayRect.minY) / max(height, 1)
        )
    }

    func overlayPoint(fromPDFPoint point: CGPoint) -> CGPoint {
        overlayPoint(fromNormalized: normalizedPoint(fromPDFPoint: point))
    }

    func pdfPoint(fromOverlayPoint point: CGPoint) -> CGPoint {
        pdfPoint(fromNormalized: normalizedPoint(fromOverlayPoint: point))
    }

    func pdfPath(from overlayPath: UIBezierPath) -> UIBezierPath {
        let path = UIBezierPath()
        path.lineWidth = overlayPath.lineWidth
        path.lineCapStyle = overlayPath.lineCapStyle
        path.lineJoinStyle = overlayPath.lineJoinStyle
        var didMove = false

        overlayPath.cgPath.applyWithBlock { elementPointer in
            let element = elementPointer.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint:
                path.move(to: pdfPoint(fromOverlayPoint: points[0]))
                didMove = true
            case .addLineToPoint:
                let point = pdfPoint(fromOverlayPoint: points[0])
                if !didMove { path.move(to: point); didMove = true }
                path.addLine(to: point)
            case .addQuadCurveToPoint:
                let end = pdfPoint(fromOverlayPoint: points[1])
                let control = pdfPoint(fromOverlayPoint: points[0])
                if !didMove { path.move(to: control); didMove = true }
                path.addQuadCurve(to: end, controlPoint: control)
            case .addCurveToPoint:
                let end = pdfPoint(fromOverlayPoint: points[2])
                let control1 = pdfPoint(fromOverlayPoint: points[0])
                let control2 = pdfPoint(fromOverlayPoint: points[1])
                if !didMove { path.move(to: control1); didMove = true }
                path.addCurve(to: end, controlPoint1: control1, controlPoint2: control2)
            case .closeSubpath:
                path.close()
                didMove = false
            @unknown default:
                break
            }
        }
        return path
    }

    func overlayPath(fromPDFPath pdfPath: UIBezierPath) -> UIBezierPath {
        let path = UIBezierPath()
        path.lineWidth = pdfPath.lineWidth
        var didMove = false
        pdfPath.cgPath.applyWithBlock { elementPointer in
            let element = elementPointer.pointee
            let points = element.points
            switch element.type {
            case .moveToPoint:
                path.move(to: overlayPoint(fromPDFPoint: points[0])); didMove = true
            case .addLineToPoint:
                let point = overlayPoint(fromPDFPoint: points[0])
                if !didMove { path.move(to: point); didMove = true }
                path.addLine(to: point)
            case .addQuadCurveToPoint:
                path.addQuadCurve(
                    to: overlayPoint(fromPDFPoint: points[1]),
                    controlPoint: overlayPoint(fromPDFPoint: points[0])
                )
            case .addCurveToPoint:
                path.addCurve(
                    to: overlayPoint(fromPDFPoint: points[2]),
                    controlPoint1: overlayPoint(fromPDFPoint: points[0]),
                    controlPoint2: overlayPoint(fromPDFPoint: points[1])
                )
            case .closeSubpath:
                path.close(); didMove = false
            @unknown default: break
            }
        }
        return path
    }

    func pdfRect(fromNormalizedRect rect: CGRect) -> CGRect {
        let topLeft = pdfPoint(fromNormalized: CGPoint(x: rect.minX, y: rect.minY))
        let bottomRight = pdfPoint(fromNormalized: CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )
    }
}
