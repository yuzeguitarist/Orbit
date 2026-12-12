import Foundation

nonisolated enum AppNameLetterFormatter {
    static func firstLetter(of name: String) -> Character? {
        let trimmedName: String
        if let first = name.unicodeScalars.first, !isWhitespace(first),
           let last = name.unicodeScalars.last, !isWhitespace(last) {
            trimmedName = name
        } else {
            trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !trimmedName.isEmpty else { return nil }

        for scalar in trimmedName.unicodeScalars {
            if scalar.value >= 97, scalar.value <= 122 {
                return Character(UnicodeScalar(scalar.value - 32)!)
            }
            if scalar.value >= 65, scalar.value <= 90 {
                return Character(scalar)
            }
            if scalar.value > 127 { break }
        }

        let latinized = trimmedName.applyingTransform(.toLatin, reverse: false) ?? trimmedName
        let stripped = latinized.applyingTransform(.stripDiacritics, reverse: false) ?? latinized
        guard let firstLetter = stripped.unicodeScalars.first(where: CharacterSet.letters.contains) else { return nil }
        return String(firstLetter).uppercased().first
    }

    private static func isWhitespace(_ scalar: UnicodeScalar) -> Bool {
        if scalar.value > 32, scalar.value < 128 { return false }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}
