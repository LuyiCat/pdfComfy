import SwiftUI
import PDFKit

struct ReaderView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library: DocumentLibraryStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: ReaderViewModel
    @State private var showingJumpToPage = false
    @State private var jumpPageText = ""
    @State private var showingShare = false
    @State private var showingDeleteTextConfirmation = false
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var readerWidth: CGFloat = 1024

    init(document: DocumentRecord, library: DocumentLibraryStore) {
        _model = StateObject(wrappedValue: ReaderViewModel(
            record: document,
            fileURL: library.documentURL(for: document),
            library: library
        ))
    }

    var body: some View {
        Group {
            if model.didFailToOpen {
                ContentUnavailableView {
                    Label("无法打开 PDF", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("文件可能已被移动或损坏。请返回书库，删除后重新导入。")
                } actions: {
                    Button("返回书库") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                readerContent
            }
        }
    }

    private var readerContent: some View {
        PDFKitReaderView(
            document: model.document,
            currentPageIndex: $model.currentPageIndex,
            scaleFactor: $model.scaleFactor,
            onPDFViewReady: { pdfView in model.restoreReadingPosition(pdfView: pdfView) },
            onPDFViewMounted: { pdfView in model.installOverlayProvider(pdfView: pdfView) },
            onScaleChanged: { _ in model.scheduleProgressSave(library: library) }
        )
        .ignoresSafeArea(edges: [.bottom, .horizontal])
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(model.record.title)
        .navigationBarBackButtonHidden(true)
        .toolbar { topToolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .modifier(ReaderInspectorModifier(model: model, useSidebar: readerWidth >= 980))
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { readerWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in readerWidth = width }
            }
        }
        .alert("跳到页码", isPresented: $showingJumpToPage) {
            TextField("页码", text: $jumpPageText)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let page = Int(jumpPageText) {
                    model.goToPage(page - 1)
                    model.updatePage(index: page - 1, library: library)
                }
            }
        } message: {
            Text("输入 1 到 \(model.document.pageCount) 之间的页码。")
        }
        .sheet(item: $model.showingTextEditor) { draft in
            TextEditorSheet(draft: draft) { saved in
                model.saveText(saved)
            } onDelete: { id, pageIndex in
                model.deleteText(id: id, pageIndex: pageIndex)
                model.showingTextEditor = nil
            } onCancel: {
                model.showingTextEditor = nil
            }
            .presentationDetents([.medium, .large])
        }
        .overlay(alignment: .bottom) {
            if model.exportURL != nil {
                Text("PDF 已生成")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 70)
                    .accessibilityIdentifier("reader.exportReady")
            }
        }
        .sheet(isPresented: $showingShare, onDismiss: {
            model.cleanupExport()
        }) {
            if let url = model.exportURL {
                ActivityView(items: [url])
            }
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { model.errorMessage != nil || model.annotations.saveError != nil },
            set: { if !$0 { model.errorMessage = nil; model.annotations.saveError = nil } }
        )) {
            Button("好", role: .cancel) {
                model.errorMessage = nil
                model.annotations.saveError = nil
            }
        } message: {
            Text(model.errorMessage ?? model.annotations.saveError ?? "")
        }
        .overlay(alignment: .top) {
            if model.isExporting {
                ProgressView("正在生成 PDF…")
                    .padding(14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.top, 8)
            }
        }
        .onDisappear {
            model.flushVisibleDrawings()
            Task { await model.annotations.flush() }
            model.saveProgressNow()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.handleBackground() }
        }
        .onChange(of: model.mode) { _, _ in model.selectMode(model.mode) }
        .onChange(of: model.currentPageIndex) { _, index in
            model.updatePage(index: index, library: library)
        }
        .onChange(of: model.settings) { _, _ in model.updateToolSettings() }
        .onChange(of: model.exportURL) { _, newValue in
            if newValue != nil { showingShare = true }
        }
    }

    @ToolbarContentBuilder
    private var topToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                dismiss()
            } label: {
                Label("书库", systemImage: "chevron.left")
            }
            .accessibilityIdentifier("reader.back")
        }
        ToolbarItemGroup(placement: .principal) {
            Button {
                if let page = model.annotations.undo() { model.refreshAfterHistory(page) }
            } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                .disabled(!model.annotations.canUndo)
                .accessibilityIdentifier("reader.undo")
            Button {
                if let page = model.annotations.redo() { model.refreshAfterHistory(page) }
            } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                .disabled(!model.annotations.canRedo)
                .accessibilityIdentifier("reader.redo")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                model.showingInspector.toggle()
            } label: { Label("页面与搜索", systemImage: "sidebar.right") }
                .accessibilityIdentifier("reader.inspector")
            Button {
                Task { await model.export(library: library) }
            } label: { Label("导出 PDF", systemImage: "square.and.arrow.up") }
                .disabled(model.isExporting)
                .accessibilityIdentifier("reader.export")
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                if horizontalSizeClass != .compact && !model.showingInspector {
                    pageNavigation
                } else {
                    compactPageButton
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    toolPicker
                }
                .frame(maxWidth: .infinity)
                if !model.showingInspector {
                    Text("\(model.currentPageIndex + 1) / \(model.document.pageCount)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 54)
                        .accessibilityIdentifier("reader.pageLabel")
                }
            }
            .padding(.horizontal, horizontalSizeClass == .compact ? 10 : 18)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private var pageNavigation: some View {
        HStack(spacing: 4) {
            Button { model.goToPreviousPage() } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(model.currentPageIndex == 0)
            .accessibilityLabel("上一页")
            Button {
                jumpPageText = "\(model.currentPageIndex + 1)"
                showingJumpToPage = true
            } label: {
                Text("第 \(model.currentPageIndex + 1) 页")
                    .font(.callout.weight(.medium))
            }
            .accessibilityLabel("跳转到页码")
            Button { model.goToNextPage() } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(model.currentPageIndex >= model.document.pageCount - 1)
            .accessibilityLabel("下一页")
        }
        .buttonStyle(.borderless)
        .frame(minHeight: 44)
    }

    private var compactPageButton: some View {
        Button {
            jumpPageText = "\(model.currentPageIndex + 1)"
            showingJumpToPage = true
        } label: {
            Image(systemName: "doc.text.magnifyingglass")
                .frame(width: 40, height: 40)
        }
        .accessibilityLabel("跳转到页码")
    }

    private var toolPicker: some View {
        HStack(spacing: 6) {
            if model.annotations.isWriteLocked {
                Label("批注只读保护", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
            }
            toolButton(.browse, icon: "hand.raised", label: "浏览")
            toolButton(.pen, icon: "pencil.tip", label: "钢笔")
            toolButton(.highlighter, icon: "highlighter", label: "荧光笔")
            toolButton(.eraser, icon: "eraser", label: "橡皮擦")
            toolButton(.text, icon: "text.cursor", label: "文字")
            Divider().frame(height: 28).padding(.horizontal, 3)
            colorMenu
            if model.mode == .text {
                Menu {
                    Picker("文字大小", selection: $model.settings.textFontSize) {
                        Text("12 pt").tag(12.0)
                        Text("16 pt").tag(16.0)
                        Text("20 pt").tag(20.0)
                        Text("28 pt").tag(28.0)
                    }
                } label: {
                    Label("字号", systemImage: "textformat.size")
                }
            } else if model.mode != .browse {
                Menu {
                    Slider(value: $model.settings.width, in: widthRange, step: 1) {
                        Text("粗细")
                    } minimumValueLabel: {
                        Image(systemName: "minus.circle")
                    } maximumValueLabel: {
                        Image(systemName: "plus.circle")
                    }
                } label: {
                    Label("粗细", systemImage: "lineweight")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.08))
        }
    }

    private var widthRange: ClosedRange<Double> {
        switch model.mode {
        case .highlighter: 8...36
        case .eraser: 8...60
        default: 1...12
        }
    }

    private var colorMenu: some View {
        Menu {
            ForEach(colorChoices, id: \.self) { color in
                Button {
                    model.settings.color = color
                } label: {
                    Label(colorName(color), systemImage: model.settings.color == color ? "checkmark.circle.fill" : "circle.fill")
                }
            }
        } label: {
            Circle()
                .fill(Color(uiColor: model.settings.color.uiColor))
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("笔迹颜色")
    }

    private var colorChoices: [AnnotationColor] {
        [.blue, .black, .red, .green, .yellow]
    }

    private func colorName(_ color: AnnotationColor) -> LocalizedStringKey {
        switch color {
        case .blue: "蓝色"
        case .black: "黑色"
        case .red: "红色"
        case .green: "绿色"
        default: "黄色"
        }
    }

    private func toolButton(_ mode: EditorMode, icon: String, label: LocalizedStringKey) -> some View {
        Button {
            model.selectMode(mode)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 44, height: 40)
                .background(model.mode == mode ? Color.accentColor.opacity(0.16) : .clear)
                .foregroundStyle(model.mode == mode ? Color.accentColor : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(model.mode == mode ? .isSelected : [])
        .disabled(model.annotations.isWriteLocked && mode != .browse)
        .accessibilityIdentifier("tool.\(mode)")
    }
}

private struct ReaderInspectorModifier: ViewModifier {
    @ObservedObject var model: ReaderViewModel
    let useSidebar: Bool

    func body(content: Content) -> some View {
        if !useSidebar {
            content.sheet(isPresented: $model.showingInspector) {
                ReaderInspector(model: model)
                    .presentationDetents([.medium, .large])
            }
        } else {
            content.inspector(isPresented: $model.showingInspector) {
                ReaderInspector(model: model)
                    .inspectorColumnWidth(min: 280, ideal: 320, max: 380)
            }
        }
    }
}

private struct ReaderInspector: View {
    @ObservedObject var model: ReaderViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                Picker("检查器", selection: $model.inspectorTab) {
                    Text("页面").tag(ReaderViewModel.InspectorTab.thumbnails)
                    Text("目录").tag(ReaderViewModel.InspectorTab.outline)
                    Text("搜索").tag(ReaderViewModel.InspectorTab.search)
                    Text("批注").tag(ReaderViewModel.InspectorTab.annotations)
                }
                .pickerStyle(.segmented)
                .frame(minWidth: 360)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            switch model.inspectorTab {
            case .thumbnails:
                PageThumbnailGrid(model: model)
            case .outline:
                OutlineListView(items: model.outlineItems()) { item in
                    model.go(to: item)
                }
            case .search:
                SearchPanel(model: model)
            case .annotations:
                TextAnnotationsPanel(model: model)
            }
        }
        .navigationTitle("页面导航")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PageThumbnailGrid: View {
    @ObservedObject var model: ReaderViewModel
    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 14)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(0..<model.document.pageCount, id: \.self) { index in
                    Button {
                        model.goToPage(index)
                    } label: {
                        VStack(spacing: 6) {
                            PDFPageThumbnail(page: model.document.page(at: index))
                                .frame(height: 132)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(model.currentPageIndex == index ? Color.accentColor : Color.clear, lineWidth: 3)
                                }
                            Text("\(index + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(model.currentPageIndex == index ? Color.accentColor : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("第 \(index + 1) 页")
                }
            }
            .padding(16)
        }
    }
}

private struct PDFPageThumbnail: View {
    let page: PDFPage?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color(uiColor: .secondarySystemBackground))
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 4))
            }
        }
        .task(id: page?.hash) {
            guard let page else { return }
            image = page.thumbnail(of: CGSize(width: 180, height: 230), for: .cropBox)
        }
    }
}

private struct OutlineListView: View {
    let items: [OutlineItem]
    let onSelect: (OutlineItem) -> Void

    var body: some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label("没有目录", systemImage: "list.bullet.indent")
            } description: {
                Text("这份 PDF 未包含可跳转的书签目录。")
            }
        } else {
            List(items, children: \.children) { item in
                Button { onSelect(item) } label: {
                    HStack {
                        Text(item.title).lineLimit(2)
                        Spacer()
                        Text("\(item.pageIndex + 1)").foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.plain)
        }
    }
}

private struct TextAnnotationsPanel: View {
    @ObservedObject var model: ReaderViewModel

    var body: some View {
        if model.textAnnotationItems.isEmpty {
            ContentUnavailableView {
                Label("还没有文字批注", systemImage: "text.bubble")
            } description: {
                Text("选择底部的“文字”工具，然后点按 PDF 页面。")
            }
        } else {
            List(model.textAnnotationItems) { item in
                Button {
                    model.openTextAnnotation(item)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("第 \(item.pageIndex + 1) 页")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(item.text.text)
                            .font(.callout)
                            .lineLimit(4)
                            .foregroundStyle(.primary)
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("annotationListItem.\(item.id.uuidString)")
            }
            .listStyle(.plain)
        }
    }
}

private struct SearchPanel: View {
    @ObservedObject var model: ReaderViewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索 PDF 文字", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .submitLabel(.search)
                    .onSubmit { model.search() }
                    .onChange(of: model.searchText) { _, _ in model.search() }
                if model.isSearching { ProgressView() }
                if !model.searchText.isEmpty {
                    Button {
                        model.searchText = ""
                        model.cancelSearch()
                    } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("清除搜索")
                }
            }
            .padding(10)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            if model.searchText.count < 2 {
                ContentUnavailableView {
                    Label("搜索文档", systemImage: "text.magnifyingglass")
                } description: {
                    Text("输入至少两个字符。扫描版 PDF 如果没有文字层，将无法搜索。")
                }
            } else if model.searchResults.isEmpty && !model.isSearching {
                ContentUnavailableView("没有匹配文字", systemImage: "doc.text.magnifyingglass")
            } else {
                List(model.searchResults) { result in
                    Button {
                        if let selection = result.selection { model.go(to: selection) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("第 \(result.pageIndex + 1) 页")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(result.text.isEmpty ? "匹配内容" : result.text)
                                .font(.callout).lineLimit(3)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
