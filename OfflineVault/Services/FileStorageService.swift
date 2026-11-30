import Foundation
import UIKit

/// Пути защищённого хранилища в Application Support.
struct VaultPaths {
    let rootDirectory: URL
    let filesDirectory: URL
    let databaseDirectory: URL
    let exportsDirectory: URL

    var databaseURL: URL { databaseDirectory.appending(path: "Vault.store", directoryHint: .notDirectory) }

    static func makeDefault(fileManager: FileManager = .default) throws -> VaultPaths {
        let appSupport = try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let root = appSupport.appending(path: "Vault", directoryHint: .isDirectory)
        let paths = VaultPaths(
            rootDirectory: root,
            filesDirectory: root.appending(path: "Files", directoryHint: .isDirectory),
            databaseDirectory: root.appending(path: "Database", directoryHint: .isDirectory),
            exportsDirectory: fileManager.temporaryDirectory.appending(path: "VaultExports", directoryHint: .isDirectory)
        )
        for directory in [paths.rootDirectory, paths.filesDirectory, paths.databaseDirectory] {
            try ProtectedDirectory.prepare(directory)
        }
        try ProtectedDirectory.prepare(paths.exportsDirectory, excludeFromBackup: false)
        return paths
    }
}

/// Создание директорий с `FileProtectionType.complete`: новые файлы наследуют класс защиты,
/// данные недоступны, пока устройство заблокировано. Исключаем из iCloud/iTunes-бэкапа (offline-first).
enum ProtectedDirectory {
    static func prepare(_ url: URL, excludeFromBackup: Bool = true, fileManager: FileManager = .default) throws {
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        let path = url.path(percentEncoded: false)
        if fileManager.fileExists(atPath: path) {
            try fileManager.setAttributes(attributes, ofItemAtPath: path)
        } else {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
        }
        if excludeFromBackup {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableURL = url
            try mutableURL.setResourceValues(values)
        }
    }
}

struct StoredImage: Sendable {
    let imageFileName: String
    let thumbnailFileName: String
    let pixelSize: CGSize
}

/// Хранение изображений страниц. Потокобезопасен (только неизменяемый URL), можно вызывать вне main.
struct FileStorageService: Sendable {
    enum StorageError: LocalizedError {
        case encodingFailed
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .encodingFailed: "Не удалось подготовить изображение к сохранению."
            case .writeFailed(let reason): "Не удалось сохранить файл: \(reason)"
            }
        }
    }

    private static let maxImageDimension: CGFloat = 3000
    private static let thumbnailDimension: CGFloat = 480

    let directory: URL

    init(directory: URL) throws {
        try ProtectedDirectory.prepare(directory)
        self.directory = directory
    }

    /// Нормализует ориентацию, уменьшает, пишет JPEG + миниатюру с `.completeFileProtection`.
    func store(_ image: UIImage) throws -> StoredImage {
        let normalized = ImageResizer.resized(image, maxDimension: Self.maxImageDimension)
        let thumbnail = ImageResizer.resized(normalized, maxDimension: Self.thumbnailDimension)
        guard let imageData = normalized.jpegData(compressionQuality: 0.85),
              let thumbnailData = thumbnail.jpegData(compressionQuality: 0.7) else {
            throw StorageError.encodingFailed
        }

        let baseName = UUID().uuidString
        let imageName = "\(baseName).jpg"
        let thumbnailName = "\(baseName)_thumb.jpg"
        do {
            try write(imageData, named: imageName)
            try write(thumbnailData, named: thumbnailName)
        } catch {
            removeFiles(named: [imageName, thumbnailName])
            throw StorageError.writeFailed(error.localizedDescription)
        }
        return StoredImage(imageFileName: imageName, thumbnailFileName: thumbnailName, pixelSize: normalized.size)
    }

    func url(for fileName: String) -> URL {
        directory.appending(path: fileName, directoryHint: .notDirectory)
    }

    func loadImage(named fileName: String) -> UIImage? {
        UIImage(contentsOfFile: url(for: fileName).path(percentEncoded: false))
    }

    func removeFiles(named fileNames: [String]) {
        for name in fileNames {
            try? FileManager.default.removeItem(at: url(for: name))
        }
    }

    private func write(_ data: Data, named fileName: String) throws {
        try data.write(to: url(for: fileName), options: [.atomic, .completeFileProtection])
    }
}

enum ImageResizer {
    /// Перерисовка с scale = 1: уменьшает и приводит ориентацию к `.up` (важно для OCR и PDF).
    static func resized(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        guard pixelWidth > 0, pixelHeight > 0 else { return image }
        let factor = min(1, maxDimension / max(pixelWidth, pixelHeight))
        let target = CGSize(width: max(1, (pixelWidth * factor).rounded()), height: max(1, (pixelHeight * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
