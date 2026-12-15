import Foundation
import PDFKit
import UIKit

@MainActor
final class ThumbnailGenerator {
    static let shared = ThumbnailGenerator()

    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "com.pdfcraft.thumbnails", qos: .userInitiated)
    private var inFlight = Set<UUID>()
    private var removedDocumentIDs = Set<UUID>()

    init() {
        cache.countLimit = 120
        cache.totalCostLimit = 48 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.cache.removeAllObjects() }
        }
    }

    func image(for record: DocumentRecord, documentURL: URL, size: CGSize = CGSize(width: 360, height: 460)) async -> UIImage? {
        let key = record.id.uuidString as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let thumbnailURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PDFCraft/Thumbnails/\(record.id.uuidString).png")
        if let data = try? Data(contentsOf: thumbnailURL), let image = UIImage(data: data) {
            cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
            return image
        }
        guard !inFlight.contains(record.id) else { return nil }
        inFlight.insert(record.id)
        defer {
            inFlight.remove(record.id)
            removedDocumentIDs.remove(record.id)
        }

        let result: UIImage? = await withCheckedContinuation { continuation in
            queue.async {
                let image = autoreleasepool { () -> UIImage? in
                    guard let document = PDFDocument(url: documentURL), let page = document.page(at: 0) else { return nil }
                    return page.thumbnail(of: size, for: .cropBox)
                }
                continuation.resume(returning: image)
            }
        }
        if let result, !removedDocumentIDs.contains(record.id) {
            cache.setObject(result, forKey: key, cost: Int(result.size.width * result.size.height * 4))
            try? FileManager.default.createDirectory(at: thumbnailURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = result.pngData() { try? data.write(to: thumbnailURL, options: .atomic) }
        }
        return result
    }

    func removeDocument(_ id: UUID) {
        // Only an in-flight render can still write after deletion. Keep the
        // suppression marker until that render has finished, then release it.
        if inFlight.contains(id) { removedDocumentIDs.insert(id) }
        cache.removeObject(forKey: id.uuidString as NSString)
    }

    func clearMemoryCache() { cache.removeAllObjects() }
}
