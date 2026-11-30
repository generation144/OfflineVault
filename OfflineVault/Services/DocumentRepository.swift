import Foundation
import OSLog
import SwiftData
import UIKit

/// Координирует работу SwiftData, файлового хранилища, фонового OCR и экспорта в PDF:
/// держит файлы и записи БД консистентными, откатывает файлы при сбое сохранения.
@MainActor
@Observable
final class DocumentRepository {
    let storage: FileStorageService
    let ocrService: OCRService
    let pdfService: PDFExportService

    private(set) var lastErrorMessage: String?

    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let thumbnailCache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var recognitionTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let logger = Log.make("Repository")

    private var context: ModelContext { container.mainContext }

    init(
        container: ModelContainer,
        storage: FileStorageService,
        ocrService: OCRService,
        pdfService: PDFExportService
    ) {
        self.container = container
        self.storage = storage
        self.ocrService = ocrService
        self.pdfService = pdfService
        thumbnailCache.countLimit = 120
    }

    func clearError() { lastErrorMessage = nil }

    // MARK: - Создание и редактирование

    @discardableResult
    func createDocument(title: String, category: Category?, images: [UIImage]) async throws -> DocumentItem {
        let stored = try await storeImagesOffMain(images)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = DocumentItem(title: cleanTitle.isEmpty ? Self.defaultTitle() : cleanTitle)
        document.category = category

        for (index, item) in stored.enumerated() {
            let page = DocumentPage(
                index: index,
                imageFileName: item.imageFileName,
                thumbnailFileName: item.thumbnailFileName,
                pixelWidth: item.pixelSize.width,
                pixelHeight: item.pixelSize.height
            )
            page.document = document
            document.pages.append(page)
        }
        document.rebuildSearchIndex()
        context.insert(document)

        do {
            try context.save()
        } catch {
            context.rollback()
            storage.removeFiles(named: stored.flatMap { [$0.imageFileName, $0.thumbnailFileName] })
            throw error
        }

        enqueueRecognition(for: document)
        return document
    }

    func appendPages(images: [UIImage], to document: DocumentItem) async throws {
        let stored = try await storeImagesOffMain(images)
        let startIndex = (document.pages.map(\.index).max() ?? -1) + 1

        for (offset, item) in stored.enumerated() {
            let page = DocumentPage(
                index: startIndex + offset,
                imageFileName: item.imageFileName,
                thumbnailFileName: item.thumbnailFileName,
                pixelWidth: item.pixelSize.width,
                pixelHeight: item.pixelSize.height
            )
            page.document = document
            document.pages.append(page)
        }
        document.recognitionStatus = .pending
        document.touch()

        do {
            try context.save()
        } catch {
            context.rollback()
            storage.removeFiles(named: stored.flatMap { [$0.imageFileName, $0.thumbnailFileName] })
            throw error
        }

        enqueueRecognition(for: document)
    }

    func updateMetadata(of document: DocumentItem, title: String, category: Category?) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { document.title = clean }
        document.category = category
        document.rebuildSearchIndex()
        document.touch()
        saveOrReport()
    }

    func togglePin(_ document: DocumentItem) {
        document.togglePin()
        saveOrReport()
    }

    func deletePage(_ page: DocumentPage, from document: DocumentItem) {
        if document.pages.count <= 1 {
            delete(document)
            return
        }
        let files = page.fileNames
        document.pages.removeAll { $0.id == page.id }
        context.delete(page)
        for (idx, remaining) in document.sortedPages.enumerated() {
            remaining.index = idx
        }
        document.rebuildSearchIndex()
        document.touch()
        if saveOrReport() {
            evictFiles(files)
        }
    }

    func delete(_ document: DocumentItem) {
        recognitionTasks[document.id]?.cancel()
        recognitionTasks[document.id] = nil
        let files = document.pages.flatMap(\.fileNames)
        context.delete(document)
        if saveOrReport() {
            evictFiles(files)
        }
    }

    // MARK: - Изображения и кэш

    func thumbnail(for page: DocumentPage) async -> UIImage? {
        let key = page.thumbnailFileName as NSString
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        let fileStorage = storage
        let name = page.thumbnailFileName
        let loaded = await Task.detached(priority: .utility) {
            fileStorage.loadImage(named: name)
        }.value
        if let loaded { thumbnailCache.setObject(loaded, forKey: key) }
        return loaded
    }

    func fullImage(for page: DocumentPage) async -> UIImage? {
        let fileStorage = storage
        let name = page.imageFileName
        return await Task.detached(priority: .userInitiated) {
            fileStorage.loadImage(named: name)
        }.value
    }

    func purgeCaches() {
        thumbnailCache.removeAllObjects()
    }

    // MARK: - PDF-экспорт

    func exportPDF(for document: DocumentItem, pages: [DocumentPage], password: String? = nil) async throws -> URL {
        let urls = pages.map { storage.url(for: $0.imageFileName) }
        let title = document.title
        let service = pdfService
        return try await Task.detached(priority: .userInitiated) {
            try service.makePDF(fromImageFiles: urls, title: title, password: password)
        }.value
    }

    func cleanupExport(at url: URL) { pdfService.removeExport(at: url) }
    func cleanupStaleExports() { pdfService.removeAllExports() }

    // MARK: - Фоновый OCR

    /// Возобновляет распознавание документов, прерванное выгрузкой приложения.
    func resumePendingRecognition() {
        let pending = RecognitionStatus.pending.rawValue
        let processing = RecognitionStatus.processing.rawValue
        let descriptor = FetchDescriptor<DocumentItem>(
            predicate: #Predicate {
                $0.recognitionStatusRaw == pending || $0.recognitionStatusRaw == processing
            }
        )
        guard let items = try? context.fetch(descriptor) else { return }
        for item in items { enqueueRecognition(for: item) }
    }

    func rerunRecognition(for document: DocumentItem) {
        for page in document.pages { page.recognizedText = "" }
        document.recognitionStatus = .pending
        saveOrReport()
        enqueueRecognition(for: document)
    }

    private func enqueueRecognition(for document: DocumentItem) {
        let docID = document.id
        recognitionTasks[docID]?.cancel()
        document.recognitionStatus = .processing
        try? context.save()

        let targets = document.sortedPages
            .filter { $0.recognizedText.isEmpty }
            .map { (id: $0.id, fileName: $0.imageFileName) }

        recognitionTasks[docID] = Task { [weak self] in
            await self?.runRecognition(documentID: docID, targets: targets)
        }
    }

    private func runRecognition(documentID: UUID, targets: [(id: UUID, fileName: String)]) async {
        defer { recognitionTasks[documentID] = nil }
        var hadFailure = false

        for target in targets {
            if Task.isCancelled { return }
            guard let image = await Task.detached(priority: .utility, operation: { [storage] in
                storage.loadImage(named: target.fileName)
            }).value else {
                hadFailure = true
                continue
            }

            do {
                var text = try await ocrService.recognizeText(in: image)
                let qrPayloads = DocumentAssetHelper.detectQRCodes(in: image)
                if !qrPayloads.isEmpty {
                    let joined = qrPayloads.joined(separator: "\n")
                    text = text.isEmpty ? joined : "\(text)\n\(joined)"
                }
                if Task.isCancelled { return }
                applyRecognizedText(text, pageID: target.id)
            } catch {
                hadFailure = true
                logger.error("OCR failed: \(error.localizedDescription, privacy: .public)")
            }
        }

        guard !Task.isCancelled, let doc = fetchDocument(id: documentID) else { return }
        doc.recognitionStatus = hadFailure ? .failed : .completed
        doc.rebuildSearchIndex()
        doc.touch()
        try? context.save()
    }

    private func applyRecognizedText(_ text: String, pageID: UUID) {
        let descriptor = FetchDescriptor<DocumentPage>(predicate: #Predicate { $0.id == pageID })
        guard let page = try? context.fetch(descriptor).first else { return }
        page.recognizedText = text
        page.document?.rebuildSearchIndex()
        try? context.save()
    }

    private func fetchDocument(id: UUID) -> DocumentItem? {
        let descriptor = FetchDescriptor<DocumentItem>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }

    // MARK: - Private

    private func storeImagesOffMain(_ images: [UIImage]) async throws -> [StoredImage] {
        let fileStorage = storage
        return try await Task.detached(priority: .userInitiated) {
            var stored: [StoredImage] = []
            do {
                for image in images {
                    try Task.checkCancellation()
                    stored.append(try fileStorage.store(image))
                }
                return stored
            } catch {
                fileStorage.removeFiles(named: stored.flatMap { [$0.imageFileName, $0.thumbnailFileName] })
                throw error
            }
        }.value
    }

    @discardableResult
    private func saveOrReport() -> Bool {
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            lastErrorMessage = error.localizedDescription
            logger.error("Context save failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func evictFiles(_ fileNames: [String]) {
        for name in fileNames {
            thumbnailCache.removeObject(forKey: name as NSString)
        }
        storage.removeFiles(named: fileNames)
    }

    static func defaultTitle(for date: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "'Скан от' d MMM, HH:mm"
        return formatter.string(from: date)
    }
}
