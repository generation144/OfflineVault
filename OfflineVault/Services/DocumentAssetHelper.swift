import CoreImage
import Foundation
import PDFKit
import UIKit

/// Вспомогательное для документов: рендеринг входящих PDF в изображения и чтение штрих-/QR-кодов.
enum DocumentAssetHelper {
    enum ImportError: LocalizedError {
        case unreadableFile
        case encryptedPDF
        case emptyDocument

        var errorDescription: String? {
            switch self {
            case .unreadableFile: "Не удалось открыть выбранный файл."
            case .encryptedPDF: "PDF защищён паролем. Снимите защиту и повторите импорт."
            case .emptyDocument: "В файле не найдено ни одной страницы."
            }
        }
    }

    /// Превращает выбранный файл (PDF или изображение) в массив `UIImage`.
    static func loadImages(from url: URL, maxDimension: CGFloat = 2400) throws -> [UIImage] {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url) else { throw ImportError.unreadableFile }
            if pdf.isLocked { throw ImportError.encryptedPDF }
            guard pdf.pageCount > 0 else { throw ImportError.emptyDocument }
            return (0..<pdf.pageCount).compactMap { index in
                autoreleasepool {
                    guard let page = pdf.page(at: index) else { return nil }
                    return render(page: page, maxDimension: maxDimension)
                }
            }
        }

        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else {
            throw ImportError.unreadableFile
        }
        return [image]
    }

    private static func render(page: PDFPage, maxDimension: CGFloat) -> UIImage {
        let rect = page.bounds(for: .mediaBox)
        let scale = min(3, maxDimension / max(rect.width, rect.height, 1))
        let target = CGSize(width: (rect.width * scale).rounded(), height: (rect.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            ctx.cgContext.translateBy(x: 0, y: target.height)
            ctx.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: ctx.cgContext)
        }
    }

    /// Извлекает строки из QR-кодов на изображении через CoreImage (полезно для билетов и справок).
    static func detectQRCodes(in image: UIImage) -> [String] {
        guard let ciImage = CIImage(image: image),
              let detector = CIDetector(
                  ofType: CIDetectorTypeQRCode,
                  context: nil,
                  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
              ) else {
            return []
        }
        return detector.features(in: ciImage)
            .compactMap { ($0 as? CIQRCodeFeature)?.messageString?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
