import Foundation
import SwiftData
import SwiftUI

/// Предустановленные типы категорий. Хранятся в базе как строка (`kindRaw`),
/// чтобы предикаты SwiftData работали без поддержки enum.
enum CategoryKind: String, CaseIterable, Codable, Sendable {
    case identity
    case medical
    case travel
    case finance
    case other

    var defaultName: String {
        switch self {
        case .identity: "Паспорта и ID"
        case .medical: "Медицина и страховки"
        case .travel: "Билеты и поездки"
        case .finance: "Финансы и чеки"
        case .other: "Другое"
        }
    }

    var symbolName: String {
        switch self {
        case .identity: "person.text.rectangle"
        case .medical: "cross.case"
        case .travel: "airplane"
        case .finance: "creditcard"
        case .other: "folder"
        }
    }

    var tint: Color {
        switch self {
        case .identity: .blue
        case .medical: .red
        case .travel: .orange
        case .finance: .green
        case .other: .gray
        }
    }

    var sortOrder: Int {
        CategoryKind.allCases.firstIndex(of: self) ?? CategoryKind.allCases.count
    }
}

@Model
final class Category {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var kindRaw: String
    var name: String
    var symbolName: String
    var sortOrder: Int

    /// При удалении категории документы не удаляются — связь просто обнуляется.
    @Relationship(deleteRule: .nullify, inverse: \DocumentItem.category)
    var documents: [DocumentItem] = []

    init(kind: CategoryKind) {
        self.id = UUID()
        self.kindRaw = kind.rawValue
        self.name = kind.defaultName
        self.symbolName = kind.symbolName
        self.sortOrder = kind.sortOrder
    }

    var kind: CategoryKind { CategoryKind(rawValue: kindRaw) ?? .other }
    var tint: Color { kind.tint }
}

/// Создаёт недостающие системные категории при первом запуске (и после обновлений).
enum CategorySeeder {
    @MainActor
    static func seedIfNeeded(in context: ModelContext) throws {
        let existing = try context.fetch(FetchDescriptor<Category>())
        let existingKinds = Set(existing.map(\.kindRaw))
        for kind in CategoryKind.allCases where !existingKinds.contains(kind.rawValue) {
            context.insert(Category(kind: kind))
        }
        if context.hasChanges {
            try context.save()
        }
    }
}
