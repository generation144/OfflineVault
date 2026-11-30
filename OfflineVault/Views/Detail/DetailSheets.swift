import SwiftUI

/// Просмотр распознанного текста: быстрые «пилюли» номеров, построчное копирование одним тапом
/// и свободное выделение текста.
struct RecognizedTextSheet: View {
    let document: DocumentItem
    let initialPage: DocumentPage?
    let onCopy: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPageID: UUID?

    private var pages: [DocumentPage] { document.sortedPages }

    private var activeText: String {
        if let selectedPageID, let page = pages.first(where: { $0.id == selectedPageID }) {
            return page.recognizedText
        }
        return document.fullRecognizedText
    }

    private var lines: [String] {
        activeText
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Group {
                if document.recognitionStatus == .processing && activeText.isEmpty {
                    ContentUnavailableView {
                        ProgressView()
                    } description: {
                        Text("Распознаём текст на устройстве…")
                    }
                } else if lines.isEmpty {
                    ContentUnavailableView(
                        "Текст не найден",
                        systemImage: "text.magnifyingglass",
                        description: Text("На изображении не удалось распознать печатный текст.")
                    )
                } else {
                    List {
                        let identifiers = SearchIndexBuilder.extractIdentifiers(from: activeText)
                        if !identifiers.isEmpty {
                            Section("Номера и коды — тап для копирования") {
                                FlowIdentifiersView(items: identifiers) { value in
                                    copy(value)
                                }
                            }
                        }

                        Section("Строки — тап для копирования") {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                                Button {
                                    copy(line)
                                } label: {
                                    HStack {
                                        Text(line)
                                            .font(.callout)
                                            .foregroundStyle(.primary)
                                            .textSelection(.enabled)
                                        Spacer()
                                        Image(systemName: "doc.on.doc")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Распознанный текст")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if pages.count > 1 {
                    ToolbarItem(placement: .principal) {
                        Picker("Страница", selection: $selectedPageID) {
                            Text("Все").tag(UUID?.none)
                            ForEach(pages) { page in
                                Text("Стр. \(page.index + 1)").tag(Optional(page.id))
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 240)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Скопировать всё") {
                        copy(activeText)
                    }
                    .disabled(activeText.isEmpty)
                }
            }
            .onAppear {
                selectedPageID = pages.count > 1 ? initialPage?.id : nil
            }
        }
    }

    private func copy(_ text: String) {
        SecurePasteboard.copy(text)
        Haptics.success()
        onCopy(text)
        dismiss()
    }
}

private struct FlowIdentifiersView: View {
    let items: [String]
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { item in
                    Button { onTap(item) } label: {
                        Label(item, systemImage: "doc.on.doc")
                            .font(.footnote.monospaced().weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// Выбор страниц и опционального пароля перед сборкой PDF.
struct PDFExportOptionsSheet: View {
    @Environment(DocumentRepository.self) private var repository
    @Environment(\.dismiss) private var dismiss

    let document: DocumentItem
    let onReady: (URL) -> Void

    @State private var selectedIDs: Set<UUID> = []
    @State private var usePassword = false
    @State private var password = ""
    @State private var isExporting = false
    @State private var errorMessage: String?

    private var pages: [DocumentPage] { document.sortedPages }

    var body: some View {
        NavigationStack {
            Form {
                Section("Страницы для включения в PDF") {
                    ForEach(pages) { page in
                        Button {
                            Haptics.selection()
                            if selectedIDs.contains(page.id) {
                                selectedIDs.remove(page.id)
                            } else {
                                selectedIDs.insert(page.id)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                PageThumbnailView(page: page)
                                    .frame(width: 44, height: 58)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text("Страница \(page.index + 1)")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: selectedIDs.contains(page.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedIDs.contains(page.id) ? Color.accentColor : .secondary)
                                    .font(.title3)
                            }
                        }
                    }
                }

                Section {
                    Toggle("Защитить PDF паролем", isOn: $usePassword.animation())
                    if usePassword {
                        SecureField("Пароль для открытия файла", text: $password)
                    }
                } footer: {
                    Text("Временный PDF будет автоматически удалён сразу после закрытия окна отправки.")
                }
            }
            .navigationTitle("Экспорт в PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await export() }
                    } label: {
                        if isExporting { ProgressView() } else { Text("Собрать").fontWeight(.semibold) }
                    }
                    .disabled(selectedIDs.isEmpty || isExporting || (usePassword && password.isEmpty))
                }
            }
            .onAppear {
                selectedIDs = Set(pages.map(\.id))
            }
            .alert(
                "Ошибка экспорта",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
                presenting: errorMessage
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
        }
    }

    private func export() async {
        isExporting = true
        defer { isExporting = false }
        let chosen = pages.filter { selectedIDs.contains($0.id) }
        do {
            let url = try await repository.exportPDF(
                for: document,
                pages: chosen,
                password: usePassword ? password : nil
            )
            Haptics.success()
            dismiss()
            onReady(url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Переименование документа и смена категории.
struct EditMetadataSheet: View {
    @Environment(DocumentRepository.self) private var repository
    @Environment(\.dismiss) private var dismiss

    let document: DocumentItem
    let categories: [Category]

    @State private var title: String
    @State private var category: Category?

    init(document: DocumentItem, categories: [Category]) {
        self.document = document
        self.categories = categories
        _title = State(initialValue: document.title)
        _category = State(initialValue: document.category)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название", text: $title)
                Picker("Категория", selection: $category) {
                    ForEach(categories) { item in
                        Label(item.name, systemImage: item.symbolName)
                            .tag(Optional(item))
                    }
                }
            }
            .navigationTitle("Свойства")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        repository.updateMetadata(of: document, title: title, category: category)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
