import Foundation

#if LEGACY
func truncatedText(_ text: String, limit: Int) -> String {
    guard limit > 0 else { return "" }
    let normalized = text
        .components(separatedBy: .whitespacesAndNewlines)
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    guard normalized.count > limit else { return normalized }
    return String(normalized.prefix(limit)) + "..."
}
#endif

func checksum(_ values: [String]) -> Int {
    values.reduce(0) { $0 &+ $1.count &+ ($1.first.map { Int(String($0).unicodeScalars.first?.value ?? 0) } ?? 0) }
}

let longSingleToken = String(repeating: "x", count: 50_000)
let longSpaced = (0..<2_000).map { "word\($0)" }.joined(separator: "  \n")
let samples = [
    longSingleToken,
    longSpaced,
    "  leading   and trailing  ",
    "short words",
    "12345678901234567890"
]
var total = 0
for _ in 0..<2_000 {
    var outputs: [String] = []
    for sample in samples {
#if LEGACY
        outputs.append(truncatedText(sample, limit: 9))
#else
        outputs.append(ClipboardTextTruncation.truncate(sample, limit: 9))
#endif
    }
    total &+= checksum(outputs)
}
print(total)
