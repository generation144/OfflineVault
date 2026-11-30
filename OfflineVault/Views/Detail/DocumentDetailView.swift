import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Экран просмотра документа: постраничный зум, копирование распознанных номеров/строк одним тапом,
/// добавление новых страниц и экспорт выбранных страниц в единый PDF через ShareSheet.
struct DocumentDetailView: View {
    @Environment(DocumentRepository.self) private var repository
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    let document: DocumentItem

    @State private var currentPageID: UUID?
    @State private var showTextSheet = false
    @State private var showExportSheet = false
    @State private var showEditSheet = false
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var showFileImporter = false
    @State private var showDeleteAlert = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var exportedItem: ExportedPDF?
    @State private var copiedBanner: String?
    @State private var errorMessage: String?

    private struct ExportedPDF: Identifiable {
        let id = UUID()
        let url: URL
    }

    private var pages: [DocumentPage] { document.sortedPages }

    private var currentPage: DocumentPage? {
        if let currentPageID, let found = pages.first(where: { $0.id == currentPageID }) {
            return found
        }
        return pages.first
    }

    private var quickIdentifiers: [String] {
        SearchIndexBuilder.extractIdentifiers(from: currentPage?.recognizedText ?? document.fullRecognizedText)
    }

    var body: some View {
        VStack(spacing: 0) {
            pager

            if !quickIdentifiers.isEmpty {
                quickCopyStrip
            }

            bottomBar
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(document.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .overlay(alignment: .top) { copiedToast }
        .onAppear {
            if currentPageID == nil { currentPageID = pages.first?.id }
        }
        .onChange(of: pages.map(\.id)) { _, ids in
            if ids.isEmpty {
                dismiss()
            } else if let currentPageID, !ids.contains(currentPageID) {
                self.currentPageID = ids.first
            }
        }
        .sheet(isPresented: $showTextSheet) {
            RecognizedTextSheet(document: document, initialPage: currentPage) { copied in
                triggerCopiedToast(copied)
            }
        }
        .sheet(isPresented: $showExportSheet) {
            PDFExportOptionsSheet(document: document) { url in
                exportedItem = ExportedPDF(url: url)
            }
        }
        .sheet(isPresented: $showEditSheet) {
            EditMetadataSheet(document: document, categories: categories)
        }
        .sheet(item: $exportedItem) { item in
            ShareSheet(items: [item.url]) {
                repository.cleanupExport(at: item.url)
                exportedItem = nil
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            DocumentScannerView { result in
                switch result {
                case .success(let images) where !images.isEmpty:
                    Task { await appendImages(images) }
                case .success:
                    break
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoSelection, matching: .images)
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            Task { await appendPhotos(items) }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
            handleImportedFiles(result)
        }
        .alert("Удалить документ?", isPresented: $showDeleteAlert) {
            Button("Удалить", role: .destructive) {
                repository.delete(document)
                dismiss()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Все страницы и распознанный текст будут безвозвратно удалены с устройства.")
        }
        .alert(
            "Ошибка",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            presenting: errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    // MARK: - Просмотрщик страниц

    private var pager: some View {
        TabView(selection: $currentPageID) {
            ForEach(pages) { page in
                FullPageView(page: page)
                    .tag(Optional(page.id))
            }
        }
        .tabViewStyle(.page(indexDisplayMode: pages.count > 1 ? .automatic : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Полоса найденных номеров (серия/номер паспорта, ИНН, СНИЛС, полис) — копирование одним тапом.
    private var quickCopyStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(quickIdentifiers, id: \.self) { code in
                    Button {
                        copyToPasteboard(code)
                    } label: {
                        Text(code)
                            .font(.footnote.monospaced().weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                            .overlay(Capsule().strokeBorder(.quaternary, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                showTextSheet = true
            } label: {
                HStack(spacing: 6) {
                    if document.recognitionStatus == .processing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "text.viewfinder")
                    }
                    Text("Текст")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Button {
                if pages.count == 1 {
                    Task { await quickExportAll() }
                } else {
                    showExportSheet = true
                }
            } label: {
                Label("Поделиться PDF", systemImage: "square.and.arrow.up")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    @ViewBuilder
    private var copiedToast: some View {
        if let copiedBanner {
            Label("Скопировано (2 мин): \(copiedBanner)", systemImage: "checkmark.circle.fill")
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                Haptics.selection()
                repository.togglePin(document)
            } label: {
                Image(systemName: document.isPinned ? "pin.fill" : "pin")
            }
            .accessibilityLabel(document.isPinned ? "Открепить" : "Закрепить")
        }

        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    showEditSheet = true
                } label: {
                    Label("Переименовать / категория", systemImage: "pencil")
                }

                Menu {
                    if DocumentScannerView.isSupported {
                        Button { showScanner = true } label: {
                            Label("Сканировать камерой", systemImage: "doc.viewfinder")
                        }
                    }
                    Button { showPhotoPicker = true } label: {
                        Label("Из Фото", systemImage: "photo.on.rectangle")
                    }
                    Button { showFileImporter = true } label: {
                        Label("Из Файлов", systemImage: "folder")
                    }
                } label: {
                    Label("Добавить страницы", systemImage: "doc.badge.plus")
                }

                if pages.count > 1 {
                    Button { showExportSheet = true } label: {
                        Label("Экспорт выбранных страниц…", systemImage: "checklist")
                    }
                }

                Button {
                    repository.rerunRecognition(for: document)
                } label: {
                    Label("Повторить распознавание", systemImage: "arrow.clockwise")
                }

                if pages.count > 1, let currentPage {
                    Divider()
                    Button(role: .destructive) {
                        repository.deletePage(currentPage, from: document)
                    } label: {
                        Label("Удалить текущую страницу", systemImage: "minus.circle")
                    }
                }

                Divider()
                Button(role: .destructive) {
                    showDeleteAlert = true
                } label: {
                    Label("Удалить документ", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    // MARK: - Действия

    private func copyToPasteboard(_ value: String) {
        SecurePasteboard.copy(value)
        Haptics.success()
        triggerCopiedToast(value)
    }

    private func triggerCopiedToast(_ value: String) {
        let preview = value.count > 22 ? String(value.prefix(22)) + "…" : value
        withAnimation { copiedBanner = preview }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copiedBanner == preview {
                withAnimation { copiedBanner = nil }
            }
        }
    }

    private func quickExportAll() async {
        do {
            let url = try await repository.exportPDF(for: document, pages: pages)
            Haptics.impact(.light)
            exportedItem = ExportedPDF(url: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func appendImages(_ images: [UIImage]) async {
        do {
            try await repository.appendPages(images: images, to: document)
            Haptics.success()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func appendPhotos(_ items: [PhotosPickerItem]) async {
        defer { photoSelection = [] }
        var loaded: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                loaded.append(image)
            }
        }
        if !loaded.isEmpty { await appendImages(loaded) }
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
                    Task { await appendImages(loaded) }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

private struct FullPageView: View {
    @Environment(DocumentRepository.self) private var repository
    let page: DocumentPage
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                ZoomableImageView(image: image)
                    .padding(8)
            } else {
                ProgressView()
            }
        }
        .task(id: page.imageFileName) {
            image = await repository.fullImage(for: page)
        }
    }
}
