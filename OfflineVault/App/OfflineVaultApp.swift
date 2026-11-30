import SwiftUI
import SwiftData

/// Точка входа. Все зависимости создаются один раз при старте;
/// если защищённое хранилище не удалось подготовить — показываем экран ошибки, а не падаем.
@main
@MainActor
struct OfflineVaultApp: App {
    @State private var authService = AuthService()
    private let bootstrap: Result<AppDependencies, Error>

    init() {
        bootstrap = Result { try AppDependencies.make() }
    }

    var body: some Scene {
        WindowGroup {
            switch bootstrap {
            case .success(let dependencies):
                RootView()
                    .environment(authService)
                    .environment(dependencies.repository)
                    .modelContainer(dependencies.container)
            case .failure(let error):
                StartupErrorView(error: error)
            }
        }
    }
}

/// Контейнер зависимостей (composition root).
@MainActor
struct AppDependencies {
    let container: ModelContainer
    let repository: DocumentRepository

    static func make() throws -> AppDependencies {
        let paths = try VaultPaths.makeDefault()
        let storage = try FileStorageService(directory: paths.filesDirectory)

        let schema = Schema([Category.self, DocumentItem.self, DocumentPage.self])
        // База лежит в защищённой директории, синхронизация с CloudKit явно отключена.
        let configuration = ModelConfiguration(
            "Vault",
            schema: schema,
            url: paths.databaseURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: configuration)
        try CategorySeeder.seedIfNeeded(in: container.mainContext)

        let repository = DocumentRepository(
            container: container,
            storage: storage,
            ocrService: OCRService(),
            pdfService: PDFExportService(exportsDirectory: paths.exportsDirectory)
        )
        repository.cleanupStaleExports()
        repository.resumePendingRecognition()

        return AppDependencies(container: container, repository: repository)
    }
}

/// Экран фатальной ошибки инициализации хранилища.
struct StartupErrorView: View {
    let error: Error

    var body: some View {
        ContentUnavailableView {
            Label("Хранилище недоступно", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("Не удалось открыть защищённое хранилище документов. Перезапустите приложение.\n\n\(error.localizedDescription)")
        }
    }
}
