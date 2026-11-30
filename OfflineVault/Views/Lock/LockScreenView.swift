import LocalAuthentication
import SwiftUI

/// Экран блокировки поверх размытия. Строгий минималистичный вид в духе Apple Wallet.
struct LockScreenView: View {
    @Environment(AuthService.self) private var authService

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            VStack(spacing: 14) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 56, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.primary)

                Text("Офлайн-сейф")
                    .font(.title2.weight(.semibold))

                Text("Документы хранятся только на этом устройстве и зашифрованы.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 280)
            }

            if let error = authService.lastError {
                Text(error.localizedDescription)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .transition(.opacity)
            }

            Spacer()

            // В режиме простого экрана конфиденциальности (App Switcher) кнопку не показываем —
            // при возврате сцена снова станет active и щит снимется сам.
            if authService.state != .unlocked {
                unlockControls
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.2), value: authService.state)
    }

    @ViewBuilder
    private var unlockControls: some View {
        VStack(spacing: 12) {
            Button {
                Haptics.impact(.light)
                Task { await authService.authenticate() }
            } label: {
                HStack(spacing: 10) {
                    if authService.state == .authenticating {
                        ProgressView()
                    } else {
                        Image(systemName: biometrySymbol)
                    }
                    Text(buttonTitle)
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .controlSize(.large)
            .disabled(authService.state == .authenticating)

            if authService.lastError == .passcodeNotSet,
               let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Открыть Настройки", destination: url)
                    .font(.subheadline)
            }
        }
        .frame(maxWidth: 340)
        .padding(.bottom, 12)
    }

    private var biometrySymbol: String {
        switch authService.biometryType {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        default: "key.fill"
        }
    }

    private var buttonTitle: String {
        switch authService.biometryType {
        case .faceID: "Разблокировать с Face ID"
        case .touchID: "Разблокировать с Touch ID"
        case .opticID: "Разблокировать с Optic ID"
        default: "Ввести код-пароль"
        }
    }
}
