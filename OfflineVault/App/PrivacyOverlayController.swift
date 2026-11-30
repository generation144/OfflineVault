import SwiftUI
import UIKit

/// Держит отдельное окно с уровнем выше `.alert`, в котором живут blur и `LockScreenView`.
///
/// Почему отдельное окно, а не `.overlay` в SwiftUI: модальные экраны (sheet, fullScreenCover,
/// сканер VisionKit, ShareSheet) рисуются поверх корневой иерархии, и обычный overlay их не закроет.
/// Окно верхнего уровня гарантированно перекрывает всё — в том числе снимок для App Switcher.
@MainActor
final class PrivacyOverlayController {
    private var window: UIWindow?

    func install(authService: AuthService) {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            return
        }

        let overlayWindow = UIWindow(windowScene: scene)
        overlayWindow.windowLevel = .alert + 1
        overlayWindow.backgroundColor = .clear
        overlayWindow.rootViewController = PrivacyOverlayViewController(
            rootView: LockScreenView().environment(authService)
        )
        overlayWindow.isHidden = false
        window = overlayWindow
    }

    /// Показ — мгновенный (важно для снимка App Switcher), скрытие — с анимацией.
    func setVisible(_ isVisible: Bool) {
        guard let window else { return }
        if isVisible {
            window.layer.removeAllAnimations()
            // Прячем клавиатуру: её окно лежит выше нашего и могло бы показать введённый текст.
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            window.alpha = 1
            window.isHidden = false
        } else {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState]) {
                window.alpha = 0
            } completion: { finished in
                if finished { window.isHidden = true }
            }
        }
    }
}

/// Контроллер оверлея: плотный системный blur + SwiftUI-контент поверх.
final class PrivacyOverlayViewController<Content: View>: UIViewController {
    private let hostingController: UIHostingController<Content>

    init(rootView: Content) {
        hostingController = UIHostingController(rootView: rootView)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blurView.frame = view.bounds
        blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(blurView)

        addChild(hostingController)
        hostingController.view.backgroundColor = .clear
        hostingController.view.frame = view.bounds
        hostingController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(hostingController.view)
        hostingController.didMove(toParent: self)
    }
}
