import Foundation
import ImageIO
import UIKit
import Vision

/// Офлайн-распознавание текста через Vision. Сетевые запросы не выполняются:
/// модели `VNRecognizeTextRequest` работают полностью на устройстве.
struct OCRService: Sendable {
    enum OCRError: LocalizedError {
        case invalidImage

        var errorDescription: String? {
            switch self {
            case .invalidImage: "Изображение не подходит для распознавания текста."
            }
        }
    }

    /// Порядок важен: первый язык имеет приоритет при неоднозначности.
    let recognitionLanguages: [String]
    /// Фрагменты с уверенностью ниже порога отбрасываются как шум.
    let minimumConfidence: Float

    init(recognitionLanguages: [String] = ["ru-RU", "en-US"], minimumConfidence: Float = 0.3) {
        self.recognitionLanguages = recognitionLanguages
        self.minimumConfidence = minimumConfidence
    }

    /// Распознаёт текст на изображении. Тяжёлая работа выполняется вне главного потока.
    func recognizeText(in image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else {
            throw OCRError.invalidImage
        }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        let languages = recognitionLanguages
        let threshold = minimumConfidence

        return try await Task.detached(priority: .utility) {
            try Self.performRecognition(
                on: cgImage,
                orientation: orientation,
                languages: languages,
                minimumConfidence: threshold
            )
        }.value
    }

    // MARK: - Private

    private static func performRecognition(
        on cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        languages: [String],
        minimumConfidence: Float
    ) throws -> String {
        let request = VNRecognizeTextRequest()
        // Revision 3 (iOS 16+) поддерживает кириллицу.
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        // Оставляем только реально поддерживаемые языки, иначе Vision выбросит ошибку.
        let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
        let resolved = languages.filter { supported.contains($0) }
        request.recognitionLanguages = resolved.isEmpty ? ["en-US"] : resolved

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        try handler.perform([request])

        guard let observations = request.results, !observations.isEmpty else {
            return ""
        }
        return assembleLines(from: observations, minimumConfidence: minimumConfidence)
    }

    private struct Fragment {
        let text: String
        let box: CGRect
    }

    /// Vision возвращает отдельные фрагменты. Собираем их в строки «сверху вниз, слева направо»,
    /// чтобы «Серия 45 12 Номер 345678» оставалась одной строкой, как в документе.
    /// Координаты `boundingBox` нормализованы, начало — в левом нижнем углу.
    private static func assembleLines(
        from observations: [VNRecognizedTextObservation],
        minimumConfidence: Float
    ) -> String {
        let fragments: [Fragment] = observations
            .compactMap { observation in
                guard let candidate = observation.topCandidates(1).first,
                      candidate.confidence >= minimumConfidence else { return nil }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return nil }
                return Fragment(text: text, box: observation.boundingBox)
            }
            .sorted { $0.box.midY > $1.box.midY }

        var lines: [[Fragment]] = []
        for fragment in fragments {
            if let anchor = lines.last?.first,
               abs(anchor.box.midY - fragment.box.midY) < min(anchor.box.height, fragment.box.height) * 0.5 {
                lines[lines.count - 1].append(fragment)
            } else {
                lines.append([fragment])
            }
        }

        return lines
            .map { line in
                line.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
            }
            .joined(separator: "\n")
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .upMirrored: self = .upMirrored
        case .down: self = .down
        case .downMirrored: self = .downMirrored
        case .left: self = .left
        case .leftMirrored: self = .leftMirrored
        case .right: self = .right
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
