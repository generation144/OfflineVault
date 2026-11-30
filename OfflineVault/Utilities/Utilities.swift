import OSLog
import UIKit
import UniformTypeIdentifiers

enum Log {
    static func make(_ category: String) -> Logger {
        Logger(subsystem: Bundle.main.bundleIdentifier ?? "OfflineVault", category: category)
    }
}

/// Тактильный отклик.
@MainActor
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

/// Копирование чувствительных данных: только локально (без Universal Clipboard) и с автоистечением.
@MainActor
enum SecurePasteboard {
    static let lifetime: TimeInterval = 120

    static func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(lifetime)]
        )
    }
}
