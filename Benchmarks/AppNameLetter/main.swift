import Foundation

let names = [
    "Finder", "Safari", "Visual Studio Code", "123 Browser", "  Éditeur ", "腾讯视频",
    "Terminal", "Messages", "Calendar", "Xcode", "Music", "123"
]

#if LEGACY
func firstLetter(of name: String) -> Character? {
    let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedName.isEmpty else { return nil }

    let latinized = trimmedName.applyingTransform(.toLatin, reverse: false) ?? trimmedName
    let stripped = latinized.applyingTransform(.stripDiacritics, reverse: false) ?? latinized
    guard let firstLetter = stripped.unicodeScalars.first(where: CharacterSet.letters.contains) else { return nil }
    return String(firstLetter).uppercased().first
}
#endif

var checksum = 0
for i in 0..<200_000 {
    let name = names[i % names.count]
#if LEGACY
    let letter = firstLetter(of: name)
#else
    let letter = AppNameLetterNormalizer.firstLetter(of: name)
#endif
    checksum &+= letter.map { Int(String($0).unicodeScalars.first!.value) } ?? 0
}
print(checksum)
