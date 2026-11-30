import Foundation

/// Чистые функции для поискового индекса и работы с распознанным текстом.
enum SearchIndexBuilder {
    /// Минимальная длина «компактной» строки, чтобы не засорять индекс шумом.
    private static let minimumCompactLength = 4

    static func build(title: String, categoryName: String?, pageTexts: [String]) -> String {
        var parts: [String] = [title]
        if let categoryName {
            parts.append(categoryName)
        }

        let text = pageTexts.filter { !$0.isEmpty }.joined(separator: "\n")
        parts.append(text)

        // Построчно склеиваем буквы/цифры: «45 12 345678» → «4512345678».
        let compactLines = text
            .split(whereSeparator: \.isNewline)
            .map { compact(String($0)) }
            .filter { $0.count >= minimumCompactLength }
        parts.append(contentsOf: compactLines)

        return parts.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Оставляет только буквы и цифры.
    static func compact(_ string: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: string.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        return String(scalars)
    }

    /// Фрагмент текста вокруг совпадения для выдачи поиска.
    static func snippet(in text: String, matching query: String, radius: Int = 40) -> String? {
        guard !query.isEmpty,
              let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return nil
        }
        let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
        var fragment = text[start..<end]
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if start != text.startIndex { fragment = "…" + fragment }
        if end != text.endIndex { fragment += "…" }
        return fragment
    }

    /// Находит длинные числовые идентификаторы (серия/номер паспорта, ИНН, СНИЛС, номер полиса)
    /// и возвращает их без пробелов и дефисов — в формате, удобном для вставки в формы.
    static func extractIdentifiers(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\d)(?:\d[ \-]?){5,}\d(?!\d)"#) else {
            return []
        }
        let nsText = text as NSString
        var seen = Set<String>()
        var result: [String] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: nsText.length)) {
            let digits = nsText.substring(with: match.range).filter(\.isWholeNumber)
            if seen.insert(digits).inserted {
                result.append(digits)
            }
        }
        return result
    }
}
