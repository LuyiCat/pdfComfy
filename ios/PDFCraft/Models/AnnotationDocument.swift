import Foundation
import UIKit

struct AnnotationDocument: Codable, Equatable {
    static let currentVersion = 1

    var version: Int
    var documentID: UUID
    var pageCount: Int
    var updatedAt: Date
    var pages: [Int: PageAnnotations]

    init(documentID: UUID, pageCount: Int) {
        version = Self.currentVersion
        self.documentID = documentID
        self.pageCount = pageCount
        updatedAt = .now
        pages = [:]
    }

    mutating func ensurePage(_ pageIndex: Int) {
        guard pages[pageIndex] == nil else { return }
        pages[pageIndex] = PageAnnotations(pageIndex: pageIndex)
    }

    func page(_ pageIndex: Int) -> PageAnnotations {
        pages[pageIndex] ?? PageAnnotations(pageIndex: pageIndex)
    }

    var hasContent: Bool {
        pages.values.contains { !$0.isEmpty }
    }
}

struct PageAnnotations: Codable, Equatable {
    var pageIndex: Int
    var drawingData: Data?
    var texts: [TextAnnotation]

    init(pageIndex: Int, drawingData: Data? = nil, texts: [TextAnnotation] = []) {
        self.pageIndex = pageIndex
        self.drawingData = drawingData
        self.texts = texts
    }

    var isEmpty: Bool {
        (drawingData == nil || drawingData?.isEmpty == true) && texts.isEmpty
    }
}

struct TextAnnotation: Identifiable, Codable, Equatable {
    let id: UUID
    var text: String
    /// Normalized top-left coordinates in the displayed page coordinate space.
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// Font size in PDF points, independent of the current zoom.
    var fontSize: Double
    var color: AnnotationColor
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        text: String = "",
        x: Double,
        y: Double,
        width: Double = 0.36,
        height: Double = 0.12,
        fontSize: Double = 16,
        color: AnnotationColor = .blue,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.fontSize = fontSize
        self.color = color
        self.updatedAt = updatedAt
    }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct AnnotationColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let blue = AnnotationColor(red: 0.08, green: 0.38, blue: 0.92, alpha: 1)
    static let black = AnnotationColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)
    static let red = AnnotationColor(red: 0.86, green: 0.16, blue: 0.18, alpha: 1)
    static let green = AnnotationColor(red: 0.10, green: 0.55, blue: 0.32, alpha: 1)
    static let yellow = AnnotationColor(red: 0.98, green: 0.78, blue: 0.12, alpha: 1)

    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(uiColor: UIColor) {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        let resolved = uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        red = Double(r)
        green = Double(g)
        blue = Double(b)
        alpha = Double(a)
    }
}
