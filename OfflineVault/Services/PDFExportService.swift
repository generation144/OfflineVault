import Foundation
import PDFKit
import UIKit

/// Сборка PDF из изображений через PDFKit.
///
/// Оптимизация размера: каждая страница предварительно уменьшается до `maxPixelDimension`
/// и встраивается как JPEG с `compressionQuality`. Страница по длинной стороне равна A4,
/// пропорции сохраняются (без белых полей). Изображения обрабатываются по одному
/// внутри `autoreleasepool`, чтобы многостраничный экспорт не раздувал память.
struct PDFExportService: Sendable {
    enum ExportError: LocalizedError {
        case noImages
        case unreadableImage(String)
        case pageCreationFailed(Int)
        case writeFailed

        var errorDescription: String? {
            switch self {
            case .noImages: "Не выбрано ни одной страницы для экспорта."
            case .unreadableImage(let name): "Не удалось прочитать изображение страницы (\(name))."
            case .pageCreationFailed(let number): "Не удалось создать страницу PDF №\(number)."
            case .writeFailed: "Не удалось записать PDF-файл."
            }
        }
    }

    struct Options: Sendable {
        var maxPixelDimension: CGFloat = 2200
        var compressionQuality: CGFloat = 0.72
        /// Длинная сторона A4 в пунктах (297 мм).
        var pageLongSide: CGFloat = 841.89
    }

    let exportsDirectory: URL
    let options: Options

    init(exportsDirectory: URL, options: Options = Options()) {
        self.exportsDirectory = exportsDirectory
        self.options = options
    }

    // MARK: - Публичный API

    /// Генерация PDF из массива изображений.
    func makePDF(from images: [UIImage], title: String, password: String? = nil) throws -> URL {
        guard !images.isEmpty else { throw ExportError.noImages }
        return try buildPDF(pageCount: images.count, title: title, password: password) { images[$0] }
    }

    /// Генерация PDF из файлов изображений с ленивой загрузкой (экономит память).
    func makePDF(fromImageFiles urls: [URL], title: String, password: String? = nil) throws -> URL {
        guard !urls.isEmpty else { throw ExportError.noImages }
        return try buildPDF(pageCount: urls.count, title: title, password: password) { index in
            let url = urls[index]
            guard let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else {
                throw ExportError.unreadableImage(url.lastPathComponent)
            }
            return image
        }
    }

    /// Удаляет экспортированный файл вместе с его временной папкой.
    func removeExport(at url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.standardizedFileURL.path.hasPrefix(exportsDirectory.standardizedFileURL.path) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Чистит все временные экспорты (вызывается при старте — на случай аварийного завершения).
    func removeAllExports() {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(at: exportsDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items {
            try? fileManager.removeItem(at: item)
        }
    }

    // MARK: - Private

    private func buildPDF(
        pageCount: Int,
        title: String,
        password: String?,
        imageAt: (Int) throws -> UIImage
    ) throws -> URL {
        let document = PDFDocument()

        for index in 0..<pageCount {
            try autoreleasepool {
                let source = try imageAt(index)
                let prepared = ImageResizer.resized(source, maxDimension: options.maxPixelDimension)
                let mediaBox = Self.mediaBox(for: prepared.size, longSide: options.pageLongSide)
                let pageOptions: [PDFPage.ImageInitializationOption: Any] = [
                    .mediaBox: NSValue(cgRect: mediaBox),
                    .compressionQuality: NSNumber(value: Double(options.compressionQuality)),
                    .upscaleIfSmaller: NSNumber(value: true)
                ]
                guard let page = PDFPage(image: prepared, options: pageOptions) else {
                    throw ExportError.pageCreationFailed(index + 1)
                }
                document.insert(page, at: document.pageCount)
            }
        }

        document.documentAttributes = [
            PDFDocumentAttribute.titleAttribute: title,
            PDFDocumentAttribute.creatorAttribute: "Offline Vault",
            PDFDocumentAttribute.creationDateAttribute: Date()
        ]

        let destination = try makeDestinationURL(for: title)
        var writeOptions: [PDFDocumentWriteOption: Any] = [:]
        if let password, !password.isEmpty {
            writeOptions[.userPasswordOption] = password
            writeOptions[.ownerPasswordOption] = password
        }

        guard document.write(to: destination, withOptions: writeOptions) else {
            removeExport(at: destination)
            throw ExportError.writeFailed
        }
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: destination.path(percentEncoded: false)
        )
        return destination
    }

    /// Каждый экспорт — в своей UUID-папке, чтобы имя файла было «чистым» названием документа.
    private func makeDestinationURL(for title: String) throws -> URL {
        try ProtectedDirectory.prepare(exportsDirectory, excludeFromBackup: false)
        let folder = exportsDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete]
        )
        return folder.appending(path: "\(Self.sanitizedFileName(title)).pdf", directoryHint: .notDirectory)
    }

    private static func mediaBox(for size: CGSize, longSide: CGFloat) -> CGRect {
        guard size.width > 0, size.height > 0 else {
            return CGRect(x: 0, y: 0, width: longSide / sqrt(2), height: longSide)
        }
        let scale = longSide / max(size.width, size.height)
        return CGRect(x: 0, y: 0, width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    private static func sanitizedFileName(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\?%*|\"<>:").union(.newlines).union(.controlCharacters)
        let cleaned = title
            .components(separatedBy: forbidden)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(cleaned.prefix(80))
        return limited.isEmpty ? "Документ" : limited
    }
}
