import SwiftUI
import UIKit

/// Нативный просмотрщик изображения на `UIScrollView`: плавный pinch-to-zoom, панорамирование
/// и двойной тап (приблизить в точку касания / сбросить масштаб) без конфликта со свайпом `TabView`.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostingScrollView {
        let scrollView = HostingScrollView()
        scrollView.delegate = context.coordinator
        scrollView.configure(with: image)
        context.coordinator.scrollView = scrollView
        return scrollView
    }

    func updateUIView(_ uiView: HostingScrollView, context: Context) {
        if uiView.imageView.image !== image {
            uiView.configure(with: image)
        }
    }

    final class HostingScrollView: UIScrollView {
        let imageView = UIImageView()
        private var lastBoundsSize: CGSize = .zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            minimumZoomScale = 1
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            bouncesZoom = true
            backgroundColor = .clear

            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        required init?(coder: NSCoder) { return nil }

        func configure(with image: UIImage) {
            zoomScale = 1
            imageView.image = image
            lastBoundsSize = .zero
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != lastBoundsSize, bounds.width > 0, bounds.height > 0 {
                lastBoundsSize = bounds.size
                zoomScale = 1
                fitImageToBounds()
            }
            centerContent()
        }

        private func fitImageToBounds() {
            guard let size = imageView.image?.size, size.width > 0, size.height > 0 else { return }
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            let fitted = CGSize(width: size.width * scale, height: size.height * scale)
            imageView.frame = CGRect(origin: .zero, size: fitted)
            contentSize = fitted
        }

        fileprivate func centerContent() {
            let offsetX = max((bounds.width - contentSize.width) * 0.5, 0)
            let offsetY = max((bounds.height - contentSize.height) * 0.5, 0)
            contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: offsetY, right: offsetX)
        }

        @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            if zoomScale > 1.01 {
                setZoomScale(1, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let targetScale: CGFloat = 2.6
                let width = bounds.width / targetScale
                let height = bounds.height / targetScale
                let rect = CGRect(x: point.x - width * 0.5, y: point.y - height * 0.5, width: width, height: height)
                zoom(to: rect, animated: true)
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: HostingScrollView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            (scrollView as? HostingScrollView)?.imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? HostingScrollView)?.centerContent()
        }
    }
}

/// Системный `UIActivityViewController` с колбэком завершения (чтобы сразу удалить временный PDF).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onDismiss: () -> Void = {}

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onDismiss() }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
