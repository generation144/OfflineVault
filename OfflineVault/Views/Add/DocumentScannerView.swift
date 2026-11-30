import SwiftUI
import UIKit
import VisionKit

/// Обёртка над `VNDocumentCameraViewController` с автообрезкой краёв и коррекцией перспективы.
struct DocumentScannerView: UIViewControllerRepresentable {
    enum ScannerError: LocalizedError {
        case unsupportedDevice
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedDevice:
                "Сканер камеры недоступен на этом устройстве. Воспользуйтесь импортом из Фото или Файлов."
            case .failed(let message):
                "Ошибка сканирования: \(message)"
            }
        }
    }

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    let onComplete: (Result<[UIImage], ScannerError>) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let parent: DocumentScannerView

        init(parent: DocumentScannerView) { self.parent = parent }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFinishWith scan: VNDocumentCameraScan
        ) {
            let pages = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            parent.dismiss()
            parent.onComplete(.success(pages))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController,
            didFailWithError error: Error
        ) {
            parent.dismiss()
            parent.onComplete(.failure(.failed(error.localizedDescription)))
        }
    }
}
