import Foundation
import LocalAuthentication
import OSLog
import SwiftUI

/// Сервис аутентификации и защиты экрана.
///
/// Логика жизненного цикла:
/// - `.inactive` (App Switcher, Пункт управления, системный алерт) → включаем экран конфиденциальности (blur);
/// - `.background` → полностью блокируем сейф и инвалидируем текущий `LAContext`;
/// - `.active` после блокировки → автоматически запрашиваем Face ID / Touch ID.
///
/// Используется политика `.deviceOwnerAuthentication`: при неудаче биометрии или её отсутствии
/// система сама предлагает ввести код-пароль устройства.
@MainActor
@Observable
final class AuthService {
    enum State: Equatable {
        case locked
        case authenticating
        case unlocked
    }

    enum AuthError: LocalizedError, Equatable {
        case passcodeNotSet
        case biometryLockout
        case unavailable(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .passcodeNotSet:
                "На устройстве не установлен код-пароль. Включите его в Настройках, чтобы защитить сейф."
            case .biometryLockout:
                "Биометрия заблокирована после нескольких попыток. Введите код-пароль устройства."
            case .unavailable(let message), .failed(let message):
                message
            }
        }
    }

    private(set) var state: State = .locked
    private(set) var isPrivacyShieldActive = false
    private(set) var hasUnlockedOnce = false
    private(set) var lastError: AuthError?
    private(set) var biometryType: LABiometryType = .none

    @ObservationIgnored private var currentContext: LAContext?
    @ObservationIgnored private var shouldPromptOnActivation = true
    @ObservationIgnored private let logger = Log.make("Auth")

    /// Нужно ли показывать окно-оверлей (экран блокировки или экран конфиденциальности).
    var isOverlayRequired: Bool {
        state != .unlocked || isPrivacyShieldActive
    }

    init() {
        refreshBiometryType()
    }

    // MARK: - Жизненный цикл сцены

    func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isPrivacyShieldActive = false
            if state == .locked && shouldPromptOnActivation {
                shouldPromptOnActivation = false
                Task { await authenticate() }
            }
        case .inactive:
            // Во время системного окна Face ID сцена тоже становится inactive —
            // в этот момент state == .authenticating, и мы ничего не трогаем.
            if state == .unlocked {
                isPrivacyShieldActive = true
            }
        case .background:
            lock()
        @unknown default:
            lock()
        }
    }

    /// Немедленная блокировка (уход в фон или ручная блокировка).
    func lock() {
        currentContext?.invalidate()
        currentContext = nil
        state = .locked
        isPrivacyShieldActive = false
        lastError = nil
        shouldPromptOnActivation = true
    }

    // MARK: - Аутентификация

    func authenticate() async {
        guard state == .locked else { return }

        let context = LAContext()
        context.localizedCancelTitle = "Отмена"
        context.localizedFallbackTitle = "Ввести код-пароль"
        // Не переиспользуем недавнюю разблокировку устройства — сейф требует явного подтверждения.
        context.touchIDAuthenticationAllowableReuseDuration = 0

        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            lastError = Self.map(policyError) ?? .unavailable("Аутентификация на устройстве недоступна.")
            logger.error("Policy unavailable: \(policyError?.localizedDescription ?? "unknown", privacy: .public)")
            Haptics.error()
            return
        }

        biometryType = context.biometryType
        currentContext = context
        state = .authenticating
        lastError = nil

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Подтвердите личность, чтобы открыть сейф с документами"
            )
            // Контекст мог быть инвалидирован уходом в фон, пока шла проверка.
            guard currentContext === context else { return }
            currentContext = nil

            if success {
                state = .unlocked
                hasUnlockedOnce = true
                isPrivacyShieldActive = false
                Haptics.success()
            } else {
                state = .locked
            }
        } catch {
            guard currentContext === context else { return }
            currentContext = nil
            state = .locked
            lastError = Self.map(error)
            if lastError != nil {
                logger.error("Authentication failed: \(error.localizedDescription, privacy: .public)")
                Haptics.error()
            }
        }
    }

    // MARK: - Вспомогательное

    private func refreshBiometryType() {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        biometryType = context.biometryType
    }

    /// Отмены пользователем/системой не считаются ошибкой (возвращается `nil`).
    private static func map(_ error: Error?) -> AuthError? {
        guard let error else { return nil }
        guard let laError = error as? LAError else {
            return .failed(error.localizedDescription)
        }
        switch laError.code {
        case .userCancel, .systemCancel, .appCancel, .userFallback:
            return nil
        case .passcodeNotSet:
            return .passcodeNotSet
        case .biometryLockout:
            return .biometryLockout
        case .authenticationFailed:
            return .failed("Не удалось подтвердить личность. Попробуйте ещё раз.")
        case .notInteractive:
            return .unavailable("Аутентификация сейчас недоступна. Вернитесь в приложение и повторите.")
        default:
            return .failed(laError.localizedDescription)
        }
    }
}
