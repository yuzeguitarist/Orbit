import Foundation
import Testing
@testable import Orbit

struct ClipboardTextTruncationTests {
    private func reference(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let normalized = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard normalized.count > limit else { return normalized }
        return String(normalized.prefix(limit)) + "..."
    }

    @Test(arguments: [1, 2, 9, 16])
    func boundedTruncationMatchesFoundationImplementation(limit: Int) {
        let fixed = [
            "", "   \n\t  ", "short words", "12345678901234567890",
            "  leading   and trailing  ", "a\nb\tc  d", "é👩‍💻 combining",
            "zero\u{200B}width", String(repeating: "x", count: 5000),
            (0..<100).map { "word\($0)" }.joined(separator: "  \n")
        ]

        var generated: [String] = []
        var state: UInt64 = 0x9E3779B97F4A7C15
        let alphabet = ["a", "b", "é", "👩‍💻", " ", "  ", "\n", "\t", "\u{200B}", "x"]
        for index in 0..<160 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let length = Int((state >> 32) % 80) + 1
            var value = ""
            for offset in 0..<length {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                value += alphabet[Int((state >> 33) % UInt64(alphabet.count))]
                if offset + index > 10_000 { break }
            }
            generated.append(value)
        }

        for text in fixed + generated {
            #expect(ClipboardTextTruncation.truncate(text, limit: limit) == reference(text, limit: limit))
        }
    }
}
