import Foundation

nonisolated enum ClipboardTextFormatter {
    static func truncatedText(_ text: String, limit: Int) -> String {
        truncatedNormalizedText(normalizedText(text), limit: limit)
    }

    static func truncatedNormalizedText(_ normalized: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard normalized.count > limit else { return normalized }
        return String(normalized.prefix(limit)) + "..."
    }

    static func normalizedText(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
