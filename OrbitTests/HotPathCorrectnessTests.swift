import CoreGraphics
import Foundation
import Testing
@testable import Orbit

struct HotPathCorrectnessTests {
    private func referenceTruncatedText(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        let normalized = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard normalized.count > limit else { return normalized }
        return String(normalized.prefix(limit)) + "..."
    }

    private func referenceMaxRadiusAlong(
        direction: CGVector,
        windowCenter: CGPoint,
        safeBounds: CGRect,
        fallbackRadius: CGFloat
    ) -> CGFloat {
        guard safeBounds.width > 0, safeBounds.height > 0 else { return fallbackRadius }

        var candidates: [CGFloat] = []
        if abs(direction.dx) > 0.0001 {
            candidates.append((safeBounds.minX - windowCenter.x) / direction.dx)
            candidates.append((safeBounds.maxX - windowCenter.x) / direction.dx)
        }
        if abs(direction.dy) > 0.0001 {
            candidates.append((safeBounds.minY - windowCenter.y) / direction.dy)
            candidates.append((safeBounds.maxY - windowCenter.y) / direction.dy)
        }

        let positive = candidates.filter { $0 > 0 }
        return positive.min() ?? fallbackRadius
    }

    private func referenceFirstLetter(of name: String) -> Character? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }

        let latinized = trimmedName.applyingTransform(.toLatin, reverse: false) ?? trimmedName
        let stripped = latinized.applyingTransform(.stripDiacritics, reverse: false) ?? latinized
        guard let firstLetter = stripped.unicodeScalars.first(where: CharacterSet.letters.contains) else { return nil }
        return String(firstLetter).uppercased().first
    }

    @Test func clipboardTextNormalizationMatchesTheReferenceForWhitespaceEdgeCases() {
        let cases = [
            "", " ", "\n\t\r", "plain", "  leading", "trailing  ", "a b", "a\nb\tc\r\nd",
            "\u{00a0}nbsp\u{00a0}", "emoji 😀\nnext", "e\u{301} combining\nmarks", "12345678901234567890"
        ]
        for text in cases {
            for limit in [0, 1, 5, 9, 16, 200] {
                #expect(ClipboardTextFormatter.truncatedText(text, limit: limit) == referenceTruncatedText(text, limit: limit))
            }
        }
    }

    @Test func clipboardTextNormalizationMatchesTheReferenceForDeterministicGeneratedText() {
        var state: UInt64 = 0x853c49e6748fea9b
        func next() -> UInt64 {
            state &*= 6364136223846793005
            state &+= 1442695040888963407
            return state >> 11
        }
        let pieces = ["a", "bc", "视频", "😀", " ", "\n", "\t", "\u{00a0}", "longerword"]
        for _ in 0..<500 {
            let count = Int(next() % 24)
            let text = (0..<count).map { _ in pieces[Int(next() % UInt64(pieces.count))] }.joined()
            for limit in [1, 9, 16] {
                #expect(ClipboardTextFormatter.truncatedText(text, limit: limit) == referenceTruncatedText(text, limit: limit))
            }
        }
    }

    @Test func dragRadiusMatchesTheReferenceIncludingDegenerateGeometry() {
        let centerValues = [CGPoint.zero, CGPoint(x: 37.5, y: -91.25)]
        let boundsValues = [
            CGRect.zero,
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -300, y: 50, width: 700, height: 400)
        ]
        let directions = [
            CGVector(dx: 0, dy: 0), CGVector(dx: 0.00009, dy: -0.00009),
            CGVector(dx: 1, dy: 0), CGVector(dx: 0, dy: -1),
            CGVector(dx: -0.83, dy: 1.19), CGVector(dx: CGFloat.infinity, dy: 2),
            CGVector(dx: CGFloat.nan, dy: 1)
        ]

        for center in centerValues {
            for bounds in boundsValues {
                for direction in directions {
                    let expected = referenceMaxRadiusAlong(
                        direction: direction, windowCenter: center, safeBounds: bounds, fallbackRadius: 300
                    )
                    let actual = DragGeometry.maxRadiusAlong(
                        direction: direction, windowCenter: center, safeBounds: bounds, fallbackRadius: 300
                    )
                    if expected.isNaN {
                        #expect(actual.isNaN)
                    } else {
                        #expect(actual == expected)
                    }
                }
            }
        }
    }

    @Test func clipboardSummaryCodingRoundTripsWithoutPersistingDerivedText() throws {
        let summary = OrbitClipboardSummary(
            uniqueId: "fixture", itemType: "text", pasteboardType: "public.utf8-plain-text",
            title: "  Title\nwith whitespace  ", subtitle: "  subtitle\t text ",
            previewText: nil, previewImageData: nil, timestamp: 42,
            appName: "Orbit", appPath: "/Applications/Orbit.app", filePaths: nil,
            urlString: nil, isTemporary: false
        )

        let encoded = try JSONEncoder().encode(summary)
        let decoded = try JSONDecoder().decode(OrbitClipboardSummary.self, from: encoded)

        #expect(decoded == summary)
        #expect(decoded.normalizedDisplayTitle == "Title with whitespace")
        #expect(decoded.normalizedSubtitle == "subtitle text")
        #expect(!String(decoding: encoded, as: UTF8.self).contains("normalizedDisplayTitle"))
    }

    @Test func applicationFirstLettersMatchTheReferenceAcrossScriptsAndPrefixes() {
        let names = [
            "", " ", "Safari", "safari", "1Password", "!!!Xcode", "Éditeur", "éclair",
            "腾讯视频", "123 Browser", "123", "😀Smile", "Ωmega", "🙂"
        ]
        for name in names {
            #expect(AppNameLetterFormatter.firstLetter(of: name) == referenceFirstLetter(of: name), "name: \(name)")
        }
    }
}
