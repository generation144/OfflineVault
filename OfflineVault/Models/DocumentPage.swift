import Foundation
import SwiftData

/// Страница документа. В базе — только имена файлов (не пути: контейнер приложения
/// меняет абсолютный путь между установками/восстановлениями) и распознанный текст.
@Model
final class DocumentPage {
    @Attribute(.unique) var id: UUID
    var index: Int
    var imageFileName: String
    var thumbnailFileName: String
    var pixelWidth: Double
    var pixelHeight: Double
    var recognizedText: String
    var createdAt: Date
    var document: DocumentItem?

    init(index: Int, imageFileName: String, thumbnailFileName: String, pixelWidth: Double, pixelHeight: Double) {
        self.id = UUID()
        self.index = index
        self.imageFileName = imageFileName
        self.thumbnailFileName = thumbnailFileName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.recognizedText = ""
        self.createdAt = .now
    }

    var fileNames: [String] {
        [imageFileName, thumbnailFileName]
    }
}
