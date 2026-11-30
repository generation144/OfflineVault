import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Главный экран сейфа: закреплённые карточки сверху (в стиле Apple Wallet),
/// папки категорий (в стиле Apple Notes), глобальный умный поиск по названиям и OCR-тексту.
struct MainVaultView: View {
    @Environment(AuthService.self) private var authService
    @Environment(DocumentRepository.self) private var repository
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \DocumentItem.updatedAt, order: .reverse) private var documents: [DocumentItem]

    @State private var searchText = ""
    @State private var selectedCategory: Category?
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var composerPayload: ComposerPayload?
    @State private var importError: String?

    private struct ComposerPayload: Identifiable {
        let id = UUID()
        let images: [UIImage]
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var pinnedDocuments: [DocumentItem] {
        documents
            .filter(\.isPinned)
            .sorted { ($0.pinnedAt ?? $0.updatedAt) > ($1.pinnedAt ?? $1.updatedAt) }
    }

    private var filteredDocuments: [DocumentItem] {
        let pool: [DocumentItem]
        if let selectedCategory {
            pool = documents.filter { $0.category?.id == selectedCategory.id }
        } else {
            pool = documents
        }
        guard !trimmedQuery.isEmpty else { return pool }

        let compactQuery = SearchIndexBuilder.compact(trimmedQuery)
        return pool.filter { doc in
            if doc.searchIndex.localizedStandardContains(trimmedQuery) { return true }
            if compactQuery.count >= 3, doc.searchIndex.localizedStandardContains(compactQuery) { return true }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if documents.isEmpty {
                    emptyState
                } else if !trimmedQuery.isEmpty {
                    searchResultsList
                } else {
                    vaultContent
                }
            }
            .navigationTitle("Сейф")
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Серия паспорта, ИНН, страховая…"
            )
            .toolbar { toolbarContent }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScannerView { result in
                    switch result {
                    case .success(let pages) where !pages.isEmpty:
                        composerPayload = ComposerPayload(images: pages)
                    case .success:
                        break
                    case .failure(let error):
                        importError = error.localizedDescription
                    }
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoSelection, matching: .images)
            .onChange(of: photoSelection) { _, items in
                guard !items.isEmpty else { return }
                Task { await loadPhotos(items) }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .image],
                allowsMultipleSelection: true
            ) { result in
                handleImportedFiles(result)
            }
            .sheet(item: $composerPayload) { payload in
                DocumentComposerSheet(
                    initialImages: payload.images,
                    preselectedCategory: selectedCategory ?? categories.first
                )
            }
            .alert(
                "Не удалось импортировать",
                isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } }),
                presenting: importError
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
        }
    }

    // MARK: - Основная лента

    private var vaultContent: some View {
        List {
            if selectedCategory == nil && !pinnedDocuments.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(pinnedDocuments) { doc in
                                NavigationLink(value: doc) {
                                    PinnedDocumentCard(document: doc)
                                }
                                .buttonStyle(.plain)
                                .contextMenu { documentContextMenu(for: doc) }
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    .listRowBackground(Color.clear)
                } header: {
                    Label("Быстрый доступ", systemImage: "pin.fill")
                }
            }

            Section("Категории") {
                categoryFilterRow
            }

            Section(selectedCategory?.name ?? "Все документы") {
                if filteredDocuments.isEmpty {
                    Text("В этой категории пока нет документов.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredDocuments) { doc in
                        NavigationLink(value: doc) {
                            DocumentRowView(document: doc, highlightQuery: nil)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                Haptics.selection()
                                repository.togglePin(doc)
                            } label: {
                                Label(
                                    doc.isPinned ? "Открепить" : "Закрепить",
                                    systemImage: doc.isPinned ? "pin.slash" : "pin.fill"
                                )
                            }
                            .tint(.orange)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                Haptics.impact(.medium)
                                repository.delete(doc)
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                        .contextMenu { documentContextMenu(for: doc) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationDestination(for: DocumentItem.self) { doc in
            DocumentDetailView(document: doc)
        }
    }

    private var categoryFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                CategoryChip(
                    title: "Все",
                    symbol: "tray.full",
                    count: documents.count,
                    tint: .primary,
                    isSelected: selectedCategory == nil
                ) {
                    Haptics.selection()
                    selectedCategory = nil
                }

                ForEach(categories) { category in
                    let count = documents.filter { $0.category?.id == category.id }.count
                    CategoryChip(
                        title: category.name,
                        symbol: category.symbolName,
                        count: count,
                        tint: category.tint,
                        isSelected: selectedCategory?.id == category.id
                    ) {
                        Haptics.selection()
                        selectedCategory = (selectedCategory?.id == category.id) ? nil : category
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }

    // MARK: - Выдача поиска

    private var searchResultsList: some View {
        List {
            if filteredDocuments.isEmpty {
                ContentUnavailableView.search(text: trimmedQuery)
            } else {
                Section("Найдено: \(filteredDocuments.count)") {
                    ForEach(filteredDocuments) { doc in
                        NavigationLink(value: doc) {
                            DocumentRowView(document: doc, highlightQuery: trimmedQuery)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationDestination(for: DocumentItem.self) { doc in
            DocumentDetailView(document: doc)
        }
    }

    // MARK: - Пустое состояние и тулбар

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Сейф пуст", systemImage: "doc.text.magnifyingglass")
        } description: {
            Text("Добавьте паспорт, полис или билеты. Все файлы и индекс поиска остаются только на устройстве.")
        } actions: {
            addMenuButton(prominent: true)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                Haptics.impact(.light)
                authService.lock()
            } label: {
                Image(systemName: "lock.fill")
            }
            .accessibilityLabel("Заблокировать сейф")
        }
        ToolbarItem(placement: .topBarTrailing) {
            addMenuButton(prominent: false)
        }
    }

    private func addMenuButton(prominent: Bool) -> some View {
        Menu {
            Button {
                if DocumentScannerView.isSupported {
                    showScanner = true
                } else {
                    importError = DocumentScannerView.ScannerError.unsupportedDevice.localizedDescription
                }
            } label: {
                Label("Сканировать камерой", systemImage: "doc.viewfinder")
            }

            Button {
                showPhotoPicker = true
            } label: {
                Label("Импорт из Фото", systemImage: "photo.on.rectangle")
            }

            Button {
                showFileImporter = true
            } label: {
                Label("Импорт из Файлов", systemImage: "folder")
            }
        } label: {
            if prominent {
                Label("Добавить документ", systemImage: "plus")
                    .fontWeight(.semibold)
            } else {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
            }
        }
        .buttonStyle(.borderedProminent)
        .modifier(PlainToolbarButtonIfNeeded(applyPlain: !prominent))
    }

    @ViewBuilder
    private func documentContextMenu(for doc: DocumentItem) -> some View {
        Button {
            Haptics.selection()
            repository.togglePin(doc)
        } label: {
            Label(doc.isPinned ? "Открепить" : "Закрепить сверху", systemImage: doc.isPinned ? "pin.slash" : "pin")
        }

        Menu {
            ForEach(categories) { category in
                Button {
                    repository.updateMetadata(of: doc, title: doc.title, category: category)
                } label: {
                    Label(category.name, systemImage: category.symbolName)
                }
            }
        } label: {
            Label("Категория", systemImage: "folder")
        }

        Divider()

        Button(role: .destructive) {
            repository.delete(doc)
        } label: {
            Label("Удалить", systemImage: "trash")
        }
    }

    // MARK: - Импорт

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        defer { photoSelection = [] }
        var loaded: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                loaded.append(image)
            }
        }
        if !loaded.isEmpty {
            composerPayload = ComposerPayload(images: loaded)
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            do {
                var loaded: [UIImage] = []
                for url in urls {
                    loaded.append(contentsOf: try DocumentAssetHelper.loadImages(from: url))
                }
                if !loaded.isEmpty {
                    composerPayload = ComposerPayload(images: loaded)
                }
            } catch {
                importError = error.localizedDescription
            }
        case .failure(let error):
            importError = error.localizedDescription
        }
    }
}

private struct PlainToolbarButtonIfNeeded: ViewModifier {
    let applyPlain: Bool
    func body(content: Content) -> some View {
        if applyPlain {
            content.buttonStyle(.plain)
        } else {
            content
        }
    }
}
