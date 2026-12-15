import Foundation
import PDFKit
import UIKit
import CoreGraphics

@MainActor
final class DocumentLibraryStore: ObservableObject {
    @Published private(set) var documents: [DocumentRecord] = []
    @Published var lastError: String?

    let rootDirectory: URL
    let documentsDirectory: URL
    let annotationsDirectory: URL
    let thumbnailsDirectory: URL
    private let indexURL: URL
    private let fileManager: FileManager
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(rootDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let base = rootDirectory ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDFCraft", isDirectory: true)
        self.rootDirectory = base
        documentsDirectory = base.appendingPathComponent("Documents", isDirectory: true)
        annotationsDirectory = base.appendingPathComponent("Annotations", isDirectory: true)
        thumbnailsDirectory = base.appendingPathComponent("Thumbnails", isDirectory: true)
        indexURL = base.appendingPathComponent("library.json")

        try? fileManager.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: annotationsDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        loadLibrary()
    }

    @Published private(set) var isWriteLocked = false

    func loadLibrary() {
        guard !isWriteLocked else { return }
        do {
            switch try AtomicFileStore.loadWithRecovery(DocumentLibraryIndex.self, from: indexURL, decoder: decoder) {
            case .primary(let index):
                apply(index)
            case .recoveredFromBackup(let index):
                do {
                    let corruptArchive = indexURL.appendingPathExtension("corrupt-\(UUID().uuidString).json")
                    if fileManager.fileExists(atPath: indexURL.path) {
                        try fileManager.copyItem(at: indexURL, to: corruptArchive)
                    }
                    let data = try encoder.encode(index)
                    try data.write(to: indexURL, options: [.atomic])
                    apply(index)
                    lastError = String(localized: "书库索引曾损坏，已从最近备份恢复。原损坏文件已保留在 App 数据目录。")
                } catch {
                    documents = []
                    isWriteLocked = true
                    lastError = String(localized: "书库备份可以读取，但无法恢复主索引。为避免覆盖原有记录，已暂停书库更改；请勿删除 App，保留本机数据。")
                }
            }
        } catch {
            documents = []
            if (try? Data(contentsOf: indexURL)) != nil ||
                fileManager.fileExists(atPath: indexURL.appendingPathExtension("bak").path) {
                isWriteLocked = true
                lastError = String(localized: "书库索引无法读取。为避免覆盖原有记录，已暂停书库更改；请勿删除 App，保留本机数据。")
            }
        }
    }

    private func apply(_ index: DocumentLibraryIndex) {
        documents = index.documents
            .filter { fileManager.fileExists(atPath: documentURL(for: $0).path) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func documentURL(for record: DocumentRecord) -> URL {
        documentsDirectory.appendingPathComponent("\(record.id.uuidString).pdf")
    }

    func annotationsURL(for documentID: UUID) -> URL {
        annotationsDirectory.appendingPathComponent("\(documentID.uuidString).json")
    }

    func annotationBackupURL(for documentID: UUID) -> URL {
        annotationsURL(for: documentID).appendingPathExtension("bak")
    }

    func filteredDocuments(search: String, sort: DocumentSort) -> [DocumentRecord] {
        let filtered: [DocumentRecord]
        if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            filtered = documents
        } else {
            filtered = documents.filter {
                $0.title.localizedCaseInsensitiveContains(search) ||
                $0.originalFileName.localizedCaseInsensitiveContains(search)
            }
        }

        return filtered.sorted { lhs, rhs in
            switch sort {
            case .name:
                let result = lhs.title.localizedStandardCompare(rhs.title)
                return result == .orderedSame ? lhs.importedAt > rhs.importedAt : result == .orderedAscending
            case .recentlyImported:
                return lhs.importedAt > rhs.importedAt
            case .recentlyOpened:
                switch (lhs.lastOpenedAt, rhs.lastOpenedAt) {
                case let (left?, right?): return left > right
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return lhs.importedAt > rhs.importedAt
                }
            }
        }
    }

    @discardableResult
    func importDocuments(from urls: [URL]) async -> [DocumentRecord] {
        guard !isWriteLocked else {
            lastError = LibraryError.writeLocked.localizedDescription
            return []
        }
        var imported: [DocumentRecord] = []
        for url in urls {
            do {
                let record = try importDocument(from: url)
                imported.append(record)
            } catch {
                lastError = error.localizedDescription
            }
        }
        if !imported.isEmpty {
            persistLibrary()
        }
        return imported
    }

    func importDocument(from sourceURL: URL) throws -> DocumentRecord {
        guard !isWriteLocked else { throw LibraryError.writeLocked }
        let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let originalName = sourceURL.lastPathComponent
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let id = UUID()
        let destination = documentURL(for: DocumentRecord(
            id: id,
            displayName: baseName,
            originalFileName: originalName,
            pageCount: 0,
            fileSize: 0
        ))
        let temporary = documentsDirectory.appendingPathComponent(".\(id.uuidString).import")

        do {
            try fileManager.copyItem(at: sourceURL, to: temporary)
            let attributes = try fileManager.attributesOfItem(atPath: temporary.path)
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard size > 0, let pdf = PDFDocument(url: temporary) else {
                throw LibraryError.invalidPDF(originalName)
            }
            guard !pdf.isLocked else { throw LibraryError.encryptedPDF(originalName) }
            guard pdf.pageCount > 0 else { throw LibraryError.emptyPDF(originalName) }

            try fileManager.moveItem(at: temporary, to: destination)
            let now = Date.now
            let record = DocumentRecord(
                id: id,
                displayName: uniqueDisplayName(baseName.isEmpty ? "PDF" : baseName, excluding: nil),
                originalFileName: originalName,
                pageCount: pdf.pageCount,
                fileSize: size,
                importedAt: now,
                updatedAt: now
            )
            documents.append(record)
            persistLibrary()
            return record
        } catch let error as LibraryError {
            try? fileManager.removeItem(at: temporary)
            try? fileManager.removeItem(at: destination)
            throw error
        } catch {
            try? fileManager.removeItem(at: temporary)
            try? fileManager.removeItem(at: destination)
            throw LibraryError.copyFailed(originalName, error.localizedDescription)
        }
    }

    func rename(_ record: DocumentRecord, to newName: String) {
        guard !isWriteLocked else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = documents.firstIndex(where: { $0.id == record.id }) else { return }
        documents[index].displayName = uniqueDisplayName(trimmed, excluding: record.id)
        documents[index].updatedAt = .now
        persistLibrary()
    }

    func markOpened(_ record: DocumentRecord) {
        guard !isWriteLocked else { return }
        guard let index = documents.firstIndex(where: { $0.id == record.id }) else { return }
        documents[index].lastOpenedAt = .now
        persistLibrary()
    }

    func updateProgress(documentID: UUID, pageIndex: Int, destination: PDFDestination? = nil, scale: CGFloat? = nil) {
        guard !isWriteLocked else { return }
        guard let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
        let clamped = min(max(0, pageIndex), max(0, documents[index].pageCount - 1))
        documents[index].lastPageIndex = clamped
        if let destination {
            let point = destination.point
            documents[index].readingOffsetX = Double(point.x)
            documents[index].readingOffsetY = Double(point.y)
        }
        if let scale { documents[index].readingScale = Double(scale) }
        documents[index].updatedAt = .now
        persistLibrary()
    }

    func progress(for documentID: UUID) -> DocumentRecord? {
        documents.first(where: { $0.id == documentID })
    }

    func delete(_ record: DocumentRecord) {
        guard !isWriteLocked else { return }
        guard let index = documents.firstIndex(where: { $0.id == record.id }) else { return }
        let removed = documents.remove(at: index)
        do {
            try persistLibraryOrThrow()
        } catch {
            documents.insert(removed, at: min(index, documents.count))
            lastError = error.localizedDescription
            return
        }

        let pdfURL = documentURL(for: removed)
        let annotationURL = annotationsURL(for: removed.id)
        let backupURL = annotationBackupURL(for: removed.id)
        try? fileManager.removeItem(at: pdfURL)
        try? fileManager.removeItem(at: annotationURL)
        try? fileManager.removeItem(at: backupURL)
        try? fileManager.removeItem(at: thumbnailsDirectory.appendingPathComponent("\(removed.id.uuidString).png"))
        try? fileManager.removeItem(at: thumbnailsDirectory.appendingPathComponent(removed.id.uuidString, isDirectory: true))
        ThumbnailGenerator.shared.removeDocument(removed.id)
    }

    func clearError() { lastError = nil }

    private func uniqueDisplayName(_ base: String, excluding id: UUID?) -> String {
        let existing = Set(documents.filter { $0.id != id }.map { $0.displayName })
        guard existing.contains(base) else { return base }
        var suffix = 2
        while existing.contains("\(base) \(suffix)") { suffix += 1 }
        return "\(base) \(suffix)"
    }

    private func persistLibrary() {
        do { try persistLibraryOrThrow() } catch { lastError = error.localizedDescription }
    }

    private func persistLibraryOrThrow() throws {
        let index = DocumentLibraryIndex(version: DocumentLibraryIndex.currentVersion, documents: documents)
        try AtomicFileStore.save(index, to: indexURL, encoder: encoder)
    }
}

enum LibraryError: LocalizedError {
    case invalidPDF(String)
    case encryptedPDF(String)
    case emptyPDF(String)
    case copyFailed(String, String)
    case writeLocked

    var errorDescription: String? {
        switch self {
        case .invalidPDF(let name):
            return String(format: NSLocalizedString("无法导入“%@”：文件不是有效的 PDF。", comment: ""), name)
        case .encryptedPDF(let name):
            return String(format: NSLocalizedString("“%@”已加密。请先解除密码保护后再导入。", comment: ""), name)
        case .emptyPDF(let name):
            return String(format: NSLocalizedString("“%@”没有可显示的页面。", comment: ""), name)
        case .copyFailed(let name, let reason):
            return String(format: NSLocalizedString("无法导入“%@”：%@", comment: ""), name, reason)
        case .writeLocked:
            return String(localized: "书库索引处于只读保护，暂时无法导入或更改文档。")
        }
    }
}
