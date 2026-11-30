import SwiftUI

/// Компактная карточка закреплённого документа (вдохновлена Apple Wallet).
struct PinnedDocumentCard: View {
    let document: DocumentItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                PageThumbnailView(page: document.coverPage)
                    .frame(width: 156, height: 98)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if document.pages.count > 1 {
                    Text("\(document.pages.count) стр.")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(document.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                Label(
                    document.category?.name ?? "Без категории",
                    systemImage: document.category?.symbolName ?? "folder"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .frame(width: 156)
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }
}

/// Строка документа в списке (включая сниппет найденного OCR-текста при поиске).
struct DocumentRowView: View {
    let document: DocumentItem
    let highlightQuery: String?

    var body: some View {
        HStack(spacing: 12) {
            PageThumbnailView(page: document.coverPage)
                .frame(width: 52, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(document.title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if document.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }

                HStack(spacing: 6) {
                    if let category = document.category {
                        Text(category.name)
                            .foregroundStyle(category.tint)
                    }
                    Text("· \(pageCountLabel)")
                        .foregroundStyle(.secondary)

                    if document.recognitionStatus == .processing {
                        ProgressView().controlSize(.mini)
                    }
                }
                .font(.caption)

                if let snippet = matchedSnippet {
                    Text(snippet)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var pageCountLabel: String {
        let count = document.pages.count
        let mod10 = count % 10, mod100 = count % 100
        let word: String
        if mod10 == 1 && mod100 != 11 {
            word = "страница"
        } else if (2...4).contains(mod10) && !(12...14).contains(mod100) {
            word = "страницы"
        } else {
            word = "страниц"
        }
        return "\(count) \(word)"
    }

    private var matchedSnippet: String? {
        guard let query = highlightQuery, !query.isEmpty else { return nil }
        let fullText = document.fullRecognizedText
        if let direct = SearchIndexBuilder.snippet(in: fullText, matching: query) {
            return direct
        }
        // Если совпало по «склеенному» номеру («4512345678» → «45 12 345678»), показываем строку целиком.
        let compact = SearchIndexBuilder.compact(query)
        guard compact.count >= 3 else { return nil }
        return fullText
            .split(whereSeparator: \.isNewline)
            .first { SearchIndexBuilder.compact(String($0)).localizedStandardContains(compact) }
            .map(String.init)
    }
}

/// Пилюля фильтра категорий.
struct CategoryChip: View {
    let title: String
    let symbol: String
    let count: Int
    let tint: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .foregroundStyle(isSelected ? .white : tint)
                Text(title)
                    .fontWeight(.medium)
                Text("\(count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
            }
            .font(.subheadline)
            .foregroundStyle(isSelected ? .white : .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(Color(.tertiarySystemFill)),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
    }
}

/// Асинхронная миниатюра страницы из зашифрованного хранилища.
struct PageThumbnailView: View {
    @Environment(DocumentRepository.self) private var repository
    let page: DocumentPage?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.tertiarySystemFill)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "doc.richtext")
                    .foregroundStyle(.tertiary)
            }
        }
        .task(id: page?.thumbnailFileName) {
            guard let page else { image = nil; return }
            image = await repository.thumbnail(for: page)
        }
    }
}
