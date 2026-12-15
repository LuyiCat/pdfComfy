import SwiftUI
import PDFKit

struct LibraryView: View {
    @EnvironmentObject private var library: DocumentLibraryStore
    @Environment(ImportCoordinator.self) private var importCoordinator
    @State private var searchText = ""
    @State private var sort: DocumentSort = .recentlyOpened
    @State private var showingPicker = false
    @State private var renamingRecord: DocumentRecord?
    @State private var renameText = ""
    @State private var deletingRecord: DocumentRecord?
    @State private var infoRecord: DocumentRecord?
    @State private var shareItem: ShareItem?
    @State private var path: [UUID] = []
    @State private var isImporting = false

    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 22)]

    private var records: [DocumentRecord] {
        library.filteredDocuments(search: searchText, sort: sort)
    }

    var body: some View {
        NavigationStack(path: $path) {
            mainContent
                .navigationTitle("PDFCraft")
                .searchable(text: $searchText, prompt: Text("搜索文档"))
                .toolbar { libraryToolbar }
                .navigationDestination(for: UUID.self) { id in
                    destination(for: id)
                }
                .task { await consumeIncomingURLs() }
                .onChange(of: importCoordinator.incomingURLs) { _, _ in
                    Task { await consumeIncomingURLs() }
                }
        }
        .background(sheetHost)
        .background(dialogHost)
    }

    private var mainContent: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            if library.documents.isEmpty {
                emptyState
            } else if records.isEmpty {
                noSearchResults
            } else {
                documentGrid
            }
            if isImporting {
                ProgressView { Text("正在导入…") }
                    .padding(18)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            if library.isWriteLocked {
                VStack {
                    Label("书库只读保护中", systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(.red.opacity(0.85), in: Capsule())
                        .padding(.top, 8)
                    Spacer()
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var libraryToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Menu {
                Picker("排序", selection: $sort) {
                    Text("最近阅读").tag(DocumentSort.recentlyOpened)
                    Text("最近导入").tag(DocumentSort.recentlyImported)
                    Text("名称").tag(DocumentSort.name)
                }
            } label: {
                Label("排序", systemImage: "arrow.up.arrow.down")
            }
            Button {
                showingPicker = true
            } label: {
                Label("导入 PDF", systemImage: "plus")
            }
            .accessibilityIdentifier("library.import")
            .buttonStyle(.borderedProminent)
            .disabled(library.isWriteLocked)
        }
    }

    @ViewBuilder
    private func destination(for id: UUID) -> some View {
        if let record = library.documents.first(where: { $0.id == id }) {
            ReaderView(document: record, library: library)
        } else {
            ContentUnavailableView("文档不存在", systemImage: "questionmark.folder")
        }
    }

    private var sheetHost: some View {
        Color.clear
            .sheet(isPresented: $showingPicker) {
                DocumentPicker { urls in
                    showingPicker = false
                    importFiles(urls)
                } onCancel: {
                    showingPicker = false
                }
                .ignoresSafeArea()
            }
            .sheet(item: $shareItem) { item in
                ActivityView(items: [item.url])
            }
            .sheet(item: $infoRecord) { record in
                DocumentInfoView(record: record, fileURL: library.documentURL(for: record))
                    .presentationDetents([.medium])
            }
    }

    private var dialogHost: some View {
        Color.clear
            .alert("重命名文档", isPresented: Binding(
                get: { renamingRecord != nil },
                set: { if !$0 { renamingRecord = nil } }
            )) {
                TextField("文档名称", text: $renameText)
                    .textInputAutocapitalization(.never)
                Button("取消", role: .cancel) { renamingRecord = nil }
                Button("保存") {
                    if let record = renamingRecord { library.rename(record, to: renameText) }
                    renamingRecord = nil
                }
            }
            .confirmationDialog(
                "删除这份文档？",
                isPresented: Binding(get: { deletingRecord != nil }, set: { if !$0 { deletingRecord = nil } }),
                titleVisibility: .visible
            ) {
                Button("删除文档和批注", role: .destructive) {
                    if let record = deletingRecord { library.delete(record) }
                    deletingRecord = nil
                }
                Button("取消", role: .cancel) { deletingRecord = nil }
            } message: {
                Text("PDF、手写和文字批注将从本机删除。此操作无法撤销。")
            }
            .alert("操作未完成", isPresented: Binding(
                get: { library.lastError != nil },
                set: { if !$0 { library.clearError() } }
            )) {
                Button("好", role: .cancel) { library.clearError() }
            } message: {
                Text(library.lastError ?? "")
            }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("你的 PDF 书库", systemImage: "books.vertical")
        } description: {
            Text("从“文件”或其他 App 导入 PDF，即可阅读、用 Apple Pencil 书写并添加文字。文档只保存在这台 iPad。")
        } actions: {
            Button("导入 PDF") { showingPicker = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(library.isWriteLocked)
                .accessibilityIdentifier("library.emptyImport")
        }
        .padding(40)
    }

    private var noSearchResults: some View {
        ContentUnavailableView.search(text: searchText)
    }

    private var documentGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 24) {
                ForEach(records) { record in
                    DocumentCard(
                        record: record,
                        fileURL: library.documentURL(for: record),
                        onOpen: { open(record) },
                        onRename: {
                            renameText = record.displayName
                            renamingRecord = record
                        },
                        onDelete: { deletingRecord = record },
                        onShare: { shareItem = ShareItem(url: library.documentURL(for: record)) },
                        onInfo: { infoRecord = record }
                    )
                    .contextMenu { documentMenu(record) }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
    }

    @ViewBuilder
    private func documentMenu(_ record: DocumentRecord) -> some View {
        Button("打开", systemImage: "book.open") { open(record) }
        Button("重命名", systemImage: "pencil") {
            renameText = record.displayName
            renamingRecord = record
        }
        .disabled(library.isWriteLocked)
        Button("分享", systemImage: "square.and.arrow.up") {
            shareItem = ShareItem(url: library.documentURL(for: record))
        }
        Button("简介", systemImage: "info.circle") { infoRecord = record }
        Divider()
        Button("删除", systemImage: "trash", role: .destructive) { deletingRecord = record }
            .disabled(library.isWriteLocked)
    }

    private func open(_ record: DocumentRecord) {
        library.markOpened(record)
        path.append(record.id)
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        isImporting = true
        Task {
            let imported = await library.importDocuments(from: urls)
            isImporting = false
            if let first = imported.first { open(first) }
        }
    }

    @MainActor
    private func consumeIncomingURLs() async {
        let urls = importCoordinator.incomingURLs
        guard !urls.isEmpty else { return }
        importCoordinator.incomingURLs.removeAll()
        let imported = await library.importDocuments(from: urls)
        if let first = imported.first { open(first) }
    }
}

private struct DocumentCard: View {
    let record: DocumentRecord
    let fileURL: URL
    let onOpen: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    let onShare: () -> Void
    let onInfo: () -> Void
    @State private var thumbnail: UIImage?

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .padding(10)
                    } else {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 42, weight: .light))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 218)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.08), radius: 8, y: 4)

                VStack(alignment: .leading, spacing: 4) {
                    Text(record.title)
                        .font(.headline)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)
                        .frame(minHeight: 40, alignment: .topLeading)
                    Text(record.lastOpenedAt == nil
                         ? "\(record.pageCount) 页 · \(ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))"
                         : "\(record.pageCount) 页 · 上次读到第 \(record.clampedPageIndex + 1) 页")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(record.title)，\(record.pageCount) 页")
        .accessibilityIdentifier("document.\(record.id.uuidString)")
        .task(id: record.id) {
            thumbnail = await ThumbnailGenerator.shared.image(for: record, documentURL: fileURL)
        }
        .contextMenu {
            Button("打开", systemImage: "book.open", action: onOpen)
            Button("重命名", systemImage: "pencil", action: onRename)
            Button("分享", systemImage: "square.and.arrow.up", action: onShare)
            Button("简介", systemImage: "info.circle", action: onInfo)
            Divider()
            Button("删除", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}

struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct DocumentInfoView: View {
    @Environment(\.dismiss) private var dismiss
    let record: DocumentRecord
    let fileURL: URL

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("名称", value: record.title)
                LabeledContent("原文件名", value: record.originalFileName)
                LabeledContent("页数", value: "\(record.pageCount)")
                LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: record.fileSize, countStyle: .file))
                LabeledContent("导入时间", value: record.importedAt.formatted(date: .abbreviated, time: .shortened))
                if let opened = record.lastOpenedAt {
                    LabeledContent("最近阅读", value: opened.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent("阅读进度", value: "第 \(record.clampedPageIndex + 1) 页")
            }
            .navigationTitle("文档信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
