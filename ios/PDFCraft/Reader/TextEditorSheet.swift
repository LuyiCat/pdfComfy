import SwiftUI

struct TextEditorSheet: View {
    @State private var draft: TextEditorDraft
    let onSave: (TextEditorDraft) -> Void
    let onDelete: (UUID, Int) -> Void
    let onCancel: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        draft: TextEditorDraft,
        onSave: @escaping (TextEditorDraft) -> Void,
        onDelete: @escaping (UUID, Int) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _draft = State(initialValue: draft)
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextEditor(text: $draft.text.text)
                    .focused($isFocused)
                    .accessibilityIdentifier("textAnnotation.editor")
                    .font(.system(size: draft.text.fontSize))
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08))
                    }
                    .frame(minHeight: 150)

                HStack(spacing: 16) {
                    Picker("字号", selection: $draft.text.fontSize) {
                        Text("12").tag(12.0)
                        Text("16").tag(16.0)
                        Text("20").tag(20.0)
                        Text("28").tag(28.0)
                    }
                    .pickerStyle(.menu)

                    ForEach([AnnotationColor.blue, .black, .red, .green], id: \.self) { color in
                        Button {
                            draft.text.color = color
                        } label: {
                            Circle()
                                .fill(Color(uiColor: color.uiColor))
                                .frame(width: 26, height: 26)
                                .overlay {
                                    if draft.text.color == color {
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("文字颜色")
                    }
                    Spacer()
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle(draft.isNew ? "添加文字" : "编辑文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if !draft.isNew {
                        Button("删除文字", systemImage: "trash", role: .destructive) {
                            onDelete(draft.id, draft.pageIndex)
                            dismiss()
                        }
                        .tint(.red)
                        .accessibilityIdentifier("textAnnotation.delete")
                    }
                    Button("完成") { onSave(draft) }
                        .fontWeight(.semibold)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { isFocused = true }
            }
        }
    }
}
