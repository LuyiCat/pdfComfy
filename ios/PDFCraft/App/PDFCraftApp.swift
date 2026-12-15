import SwiftUI

@main
struct PDFCraftApp: App {
    @StateObject private var library = DocumentLibraryStore()
    @State private var importCoordinator = ImportCoordinator()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .onAppear { seedUITestDocumentIfNeeded() }
                .environment(importCoordinator)
                .onOpenURL { url in
                    importCoordinator.incomingURLs.append(url)
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        library.flushThumbnailCaches()
                    }
                }
        }
    }

    private func seedUITestDocumentIfNeeded() {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-pdfcraft-reset-library") {
            for record in library.documents { library.delete(record) }
        }
        guard arguments.contains("-pdfcraft-seed-sample"),
              library.documents.isEmpty,
              let sampleURL = Bundle.main.url(forResource: "outline-sample", withExtension: "pdf") else { return }
        _ = try? library.importDocument(from: sampleURL)
    }
}

@MainActor
@Observable
final class ImportCoordinator {
    var incomingURLs: [URL] = []
}

extension DocumentLibraryStore {
    func flushThumbnailCaches() {
        ThumbnailGenerator.shared.clearMemoryCache()
    }
}
