import Foundation

enum AppNameLetterNormalizer {
    private static let transformCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 256
        return cache
    }()

    /// 展示快照和键盘导航共用同一次转写。
    /// ASCII-only prefixes dominate launcher names and cannot be changed by the
    /// Latin transliteration, so they can produce the same result without ICU work.
    static func firstLetter(of name: String) -> Character? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        var requiresFullTransform = false
        for scalar in trimmedName.unicodeScalars {
            if scalar.value < 128 {
                switch scalar.value {
                case 65...90:
                    return Character(scalar)
                case 97...122:
                    return Character(Unicode.Scalar(scalar.value - 32)!)
                default:
                    break
                }
            } else {
                requiresFullTransform = true
                break
            }
        }
        guard requiresFullTransform else { return nil }

        let cacheKey = trimmedName as NSString
        if let cached = transformCache.object(forKey: cacheKey) {
            return cached.length == 0 ? nil : (cached as String).first
        }

        let latinized = trimmedName.applyingTransform(.toLatin, reverse: false) ?? trimmedName
        let stripped = latinized.applyingTransform(.stripDiacritics, reverse: false) ?? latinized
        let firstLetter = stripped.unicodeScalars.first(where: CharacterSet.letters.contains)
            .flatMap { String($0).uppercased().first }
        transformCache.setObject((firstLetter.map(String.init) ?? "") as NSString, forKey: cacheKey)
        return firstLetter
    }
}
