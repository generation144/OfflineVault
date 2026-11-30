import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Редактор карточки при добавлении нового документа: просмотр и перестановка страниц,
/// выбор категории, добавление дополнительных страниц из камеры, Фото или Файлов.
struct DocumentComposerSheet: View {
    @Environment(DocumentRepository.self) private var repository
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    @State private var title: String
    @State private var selectedCategory: Category?
    @State private var images: [UIImage]
    @State private var isSaving = false
    @State private var showScanner = false
    @State private var showFileImporter = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var errorMessage: String?

    init(initialImages: [UIImage], preselectedCategory: Category? = nil) {
        _title = State(initialValue: DocumentRepository.defaultTitle())
        _selectedCategory = State(initialValue: preselectedCategory)
        _images = State(initialValue: initialImages)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Детали") {
                    TextField("Название (например, Загранпаспорт)", text: $title)
                        .textInputAutocapitalization(.sentences)

                    Picker("Категория", selection: $selectedCategory) {
                        ForEach(categories) { category in
                            Label(category.name, systemImage: category.symbolName)
                                .tag(Optional(category))
                        }
                    }
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                                pagePreview(image: image, index: index)
                            }
                            addMoreMenu
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("Страницы (\(images.count))")
                } footer: {
                    Text("Распознавание текста (русский и английский) запустится автоматически в фоне после сохранения.")
                }
            }
            .navigationTitle("Новый документ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isSaving { ProgressView() } else { Text("Сохранить").fontWeight(.semibold) }
                    }
                    .disabled(images.isEmpty || isSaving)
                }
            }
            .onAppear {
                if selectedCategory == nil {
                    selectedCategory = categories.first
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScannerView { result in
                    switch result {
                    case .success(let pages): images.append(contentsOf: pages)
                    case .failure(let error): errorMessage = error.localizedDescription
                    }
                }
                .ignoresSafeArea()
            }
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
            .alert(
                "Ошибка",
                isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
                presenting: errorMessage
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
        }
    }

    private func pagePreview(image: UIImage, index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 110, height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 0.5)
                )
                .overlay(alignment: .bottomLeading) {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(6)
                }

            if images.count > 1 {
                Button {
                    Haptics.selection()
                    images.remove(at: index)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.65))
                }
                .padding(4)
            }
        }
    }

    private var addMoreMenu: some View {
        Menu {
            if DocumentScannerView.isSupported {
                Button {
                    showScanner = true
                } label: {
                    Label("Сканировать ещё", systemImage: "doc.viewfinder")
                }
            }
            PhotosPicker(selection: $photoSelection, matching: .images) {
                Label("Добавить из Фото", systemImage: "photo.on.rectangle")
            }
            Button {
                showFileImporter = true
            } label: {
                Label("Добавить из Файлов", systemImage: "folder")
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.title2.weight(.medium))
                Text("Ещё стр.")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
            .frame(width: 110, height: 150)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) async {
        defer { photoSelection = [] }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                images.append(image)
            }
        }
    }

    private func handleImportedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            do {
                for url in urls {
                    images.append(contentsOf: try DocumentAssetHelper.loadImages(from: url))
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await repository.createDocument(title: title, category: selectedCategory, images: images)
            Haptics.success()
            dismiss()
        } catch {
            Haptics.error()
            errorMessage = error.localizedDescription
        }
    }
}
