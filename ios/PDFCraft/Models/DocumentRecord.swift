import Foundation

struct DocumentRecord: Identifiable, Codable, Hashable {
    let id: UUID
    var displayName: String
    let originalFileName: String
    let pageCount: Int
    var fileSize: Int64
    let importedAt: Date
    var updatedAt: Date
    var lastOpenedAt: Date?
    var lastPageIndex: Int
    var readingOffsetX: Double?
    var readingOffsetY: Double?
    var readingScale: Double?

    init(
        id: UUID = UUID(),
        displayName: String,
        originalFileName: String,
        pageCount: Int,
        fileSize: Int64,
        importedAt: Date = .now,
        updatedAt: Date = .now,
        lastOpenedAt: Date? = nil,
        lastPageIndex: Int = 0,
        readingOffsetX: Double? = nil,
        readingOffsetY: Double? = nil,
        readingScale: Double? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.originalFileName = originalFileName
        self.pageCount = pageCount
        self.fileSize = fileSize
        self.importedAt = importedAt
        self.updatedAt = updatedAt
        self.lastOpenedAt = lastOpenedAt
        self.lastPageIndex = lastPageIndex
        self.readingOffsetX = readingOffsetX
        self.readingOffsetY = readingOffsetY
        self.readingScale = readingScale
    }

    var title: String {
        displayName.isEmpty ? originalFileName : displayName
    }

    var clampedPageIndex: Int {
        min(max(0, lastPageIndex), max(0, pageCount - 1))
    }
}

enum DocumentSort: String, CaseIterable, Identifiable {
    case recentlyOpened
    case recentlyImported
    case name

    var id: String { rawValue }
}

struct DocumentLibraryIndex: Codable {
    let version: Int
    var documents: [DocumentRecord]

    static let currentVersion = 1
}
