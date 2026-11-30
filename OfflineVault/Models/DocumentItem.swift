import Foundation
import SwiftData

/// Статус фонового OCR документа.
enum RecognitionStatus: String, Codable, Sendable {
    case pending
    case processing
    case completed
    case failed
}

/// Карточка документа (может содержать несколько страниц: разворот паспорта + прописка и т.д.).
/// Изображения хранятся в файловой системе, в базе — только метаданные и распознанный текст.
@Model
final class DocumentItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var isPinned: Bool
    var pinnedAt: Date?
    var recognitionStatusRaw: String

    /// Денормализованный поисковый индекс: название, категория, весь OCR-текст и его
    /// «компактные» строки без пробелов/знаков (чтобы «4512345678» находило «45 12 345678»).
    /// Хранится в самой модели, т.к. предикаты SwiftData в iOS 17 плохо работают с to-many связями.
    var searchIndex: String

    var category: Category?

    /// Каскад удаляет записи страниц; файлы удаляет `DocumentRepository`.
    @Relationship(deleteRule: .cascade, inverse: \DocumentPage.document)
    var pages: [DocumentPage] = []

    init(title: String) {
        self.id = UUID()
        self.title = title
        self.createdAt = .now
        self.updatedAt = .now
        self.isPinned = false
        self.pinnedAt = nil
        self.recognitionStatusRaw = RecognitionStatus.pending.rawValue
        self.searchIndex = SearchIndexBuilder.build(title: title, categoryName: nil, pageTexts: [])
    }

    var recognitionStatus: RecognitionStatus {
        get { RecognitionStatus(rawValue: recognitionStatusRaw) ?? .pending }
        set { recognitionStatusRaw = newValue.rawValue }
    }

    var sortedPages: [DocumentPage] {
        pages.sorted { $0.index < $1.index }
    }

    var coverPage: DocumentPage? {
        sortedPages.first
    }

    var fullRecognizedText: String {
        sortedPages
            .map(\.recognizedText)
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    func rebuildSearchIndex() {
        searchIndex = SearchIndexBuilder.build(
            title: title,
            categoryName: category?.name,
            pageTexts: sortedPages.map(\.recognizedText)
        )
    }

    func togglePin() {
        isPinned.toggle()
        pinnedAt = isPinned ? .now : nil
        touch()
    }

    func touch() {
        updatedAt = .now
    }
}
