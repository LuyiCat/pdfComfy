import Foundation
import CryptoKit

enum AtomicFileStore {
    enum LoadResult<T> {
        case primary(T)
        case recoveredFromBackup(T)
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL, decoder: JSONDecoder = JSONDecoder()) throws -> T {
        try loadWithRecovery(type, from: url, decoder: decoder).get()
    }

    static func loadWithRecovery<T: Decodable>(
        _ type: T.Type,
        from url: URL,
        decoder: JSONDecoder = JSONDecoder()
    ) throws -> LoadResult<T> {
        let primaryError: Error
        do {
            let data = try Data(contentsOf: url)
            return .primary(try decoder.decode(type, from: data))
        } catch {
            primaryError = error
        }
        let backup = url.appendingPathExtension("bak")
        do {
            let data = try Data(contentsOf: backup)
            return .recoveredFromBackup(try decoder.decode(type, from: data))
        } catch {
            throw primaryError
        }
    }

    /// Writes a complete new value to a temporary file before replacing the destination.
    /// The previous complete file is retained as `.bak` when possible.
    static func save<T: Encodable>(
        _ value: T,
        to url: URL,
        encoder: JSONEncoder = JSONEncoder()
    ) throws {
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let backup = url.appendingPathExtension("bak")
        let fm = FileManager.default

        do {
            try data.write(to: temporary, options: [.atomic])
            if fm.fileExists(atPath: url.path) {
                if fm.fileExists(atPath: backup.path) {
                    try? fm.removeItem(at: backup)
                }
                try? fm.copyItem(at: url, to: backup)
                _ = try fm.replaceItemAt(url, withItemAt: temporary)
            } else {
                try fm.moveItem(at: temporary, to: url)
            }
        } catch {
            try? fm.removeItem(at: temporary)
            throw error
        }
    }
}

extension AtomicFileStore.LoadResult {
    func get() -> T {
        switch self {
        case .primary(let value), .recoveredFromBackup(let value):
            return value
        }
    }
}

enum FileHasher {
    static func sha256(_ url: URL) throws -> String {
        // CryptoKit is linked through the SDK and keeps test verification independent.
        try CryptoHasher.sha256(url)
    }
}

private enum CryptoHasher {
    static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = try? handle.read(upToCount: 1_048_576)
            if let chunk, !chunk.isEmpty {
                hasher.update(data: chunk)
                return true
            }
            return false
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
