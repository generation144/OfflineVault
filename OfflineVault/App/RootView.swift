import SwiftUI

/// Корневой экран: связывает жизненный цикл сцены с `AuthService`
/// и управляет отдельным окном-оверлеем блокировки.
@MainActor
struct RootView: View {
    @Environment(AuthService.self) private var authService
    @Environment(DocumentRepository.self) private var repository
    @Environment(\.scenePhase) private var scenePhase
    @State private var overlayController = PrivacyOverlayController()

    var body: some View {
        Group {
            // Контент не строится вовсе, пока пользователь ни разу не авторизовался.
            if authService.hasUnlockedOnce {
                MainVaultView()
            } else {
                Color(.systemBackground).ignoresSafeArea()
            }
        }
        .onAppear {
            overlayController.install(authService: authService)
            overlayController.setVisible(authService.isOverlayRequired)
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            authService.handleScenePhase(newPhase)
            if newPhase == .background {
                // Расшифрованные миниатюры не должны висеть в памяти, пока сейф заблокирован.
                repository.purgeCaches()
            }
        }
        .onChange(of: authService.isOverlayRequired) { _, isRequired in
            overlayController.setVisible(isRequired)
        }
        .alert(
            "Не удалось сохранить изменения",
            isPresented: Binding(
                get: { repository.lastErrorMessage != nil },
                set: { if !$0 { repository.clearError() } }
            ),
            presenting: repository.lastErrorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }
}
