//
//  ClipboardShareService.swift
//  Orbit
//
//  Created by Yuze Pan on 1/12/26.
//

import AppKit
import Foundation

final class ClipboardShareService: NSObject, NSSharingServiceDelegate {
    static let shared = ClipboardShareService()

    private let temporaryDirectory: URL
    private var temporaryShareURL: URL?
    private var activeService: NSSharingService?

    init(temporaryDirectory: URL = .temporaryDirectory) {
        self.temporaryDirectory = temporaryDirectory
        super.init()
    }

    func share(
        payload: OrbitClipboardPayload,
        using service: NSSharingService? = NSSharingService(named: .sendViaAirDrop),
        completion: @escaping (Bool) -> Void
    ) {
        guard activeService == nil, let service else {
            completion(false)
            return
        }

        // Reserve the share before scheduling presentation on the next main queue turn.
        activeService = service
        let items = shareItems(from: payload)
        guard !items.isEmpty, service.canPerform(withItems: items) else {
            finishActiveShare()
            completion(false)
            return
        }

        DispatchQueue.main.async {
            guard self.activeService === service else {
                completion(false)
                return
            }
            service.delegate = self
            service.perform(withItems: items)
            completion(true)
        }
    }

    private func shareItems(from payload: OrbitClipboardPayload) -> [Any] {
        switch payload.itemType {
        case .text, .richText, .color:
            if let text = payload.text, !text.isEmpty {
                if let url = makeTemporaryTextFile(text: text, baseName: "Orbit-Clipboard", fileExtension: "txt") {
                    return [url]
                }
            }
            return []

        case .code:
            if let text = payload.text, !text.isEmpty {
                let fileExtension = codeFileExtension(pasteboardType: payload.pasteboardType, text: text)
                if let url = makeTemporaryTextFile(text: text, baseName: "Orbit-Code", fileExtension: fileExtension) {
                    return [url]
                }
            }
            return []

        case .url:
            guard let urlString = payload.urlString, !urlString.isEmpty else { return [] }
            if let url = URL(string: urlString) {
                return [url]
            }
            return [urlString]

        case .file:
            guard let filePaths = payload.filePaths else { return [] }
            return filePaths
                .map { URL(fileURLWithPath: $0) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }

        case .image:
            if let filePaths = payload.filePaths, !filePaths.isEmpty {
                return filePaths
                    .map { URL(fileURLWithPath: $0) }
                    .filter { FileManager.default.fileExists(atPath: $0.path) }
            }
            if let data = payload.imageData, let image = NSImage(data: data) {
                return [image]
            }
            return []
        }
    }

    private static let whitespaceAndNewlines = CharacterSet.whitespacesAndNewlines
    private static let newlines = CharacterSet.newlines
    private static let xmlPrefix = "<?xml"
    private static let plistNeedles = ["<plist"]
    private static let swiftImportNeedles = ["import swiftui", "import appkit", "import foundation"]

    private func codeFileExtension(pasteboardType: String, text: String) -> String {
        let type = pasteboardType.lowercased()
        if type.contains("swift") { return "swift" }
        if type.contains("python") { return "py" }
        if type.contains("plist") { return "plist" }
        if type.contains("shell") || type.contains("bash") || type.contains("zsh") { return "sh" }

        let trimmed = Self.trimmedSlice(text)
        guard !trimmed.isEmpty else { return "code" }

        if trimmed.hasPrefix("#!") {
            let lineEnd = trimmed.unicodeScalars.firstIndex(where: { Self.newlines.contains($0) }) ?? trimmed.endIndex
            let shebang = trimmed[..<lineEnd].lowercased()
            if shebang.contains("python") { return "py" }
            if shebang.contains("bash") || shebang.contains("zsh") || shebang.contains("sh") { return "sh" }
        }

        if Self.hasLowercasedPrefix(trimmed, prefix: Self.xmlPrefix),
           Self.containsAnyLowercased(trimmed, needles: Self.plistNeedles) {
            return "plist"
        }

        if Self.containsAnyLowercased(trimmed, needles: Self.swiftImportNeedles) {
            return "swift"
        }

        return "code"
    }

    private static func trimmedSlice(_ text: String) -> Substring {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        let end = scalars.endIndex
        while start < end && whitespaceAndNewlines.contains(scalars[start]) {
            scalars.formIndex(after: &start)
        }
        var sliceEnd = end
        while sliceEnd > start {
            let prev = scalars.index(before: sliceEnd)
            if !whitespaceAndNewlines.contains(scalars[prev]) { break }
            sliceEnd = prev
        }
        return text[start..<sliceEnd]
    }

    private static func hasLowercasedPrefix(_ text: Substring, prefix: String) -> Bool {
        let utf8 = text.utf8
        guard let matchEnd = matchLowercasedASCII(from: utf8.startIndex, in: utf8, needle: prefix.utf8) else {
            return false
        }
        let windowEnd = text.index(matchEnd, offsetBy: 1, limitedBy: text.endIndex) ?? text.endIndex
        return text[..<windowEnd].lowercased().hasPrefix(prefix)
    }

    /// Single-pass search for any lowercase ASCII needle with exact `.lowercased().contains` equivalence.
    private static func containsAnyLowercased(_ text: Substring, needles: [String]) -> Bool {
        guard !needles.isEmpty else { return false }
        let utf8 = text.utf8
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            let byte = asciiLower(utf8[idx])
            for needle in needles {
                let needleUTF8 = needle.utf8
                guard let first = needleUTF8.first else { return true }
                if byte == first || (first == UInt8(ascii: "k") && byte == 0xE2) {
                    if let matchEnd = matchLowercasedASCII(from: idx, in: utf8, needle: needleUTF8) {
                        let windowStart = text.index(idx, offsetBy: -1, limitedBy: text.startIndex) ?? text.startIndex
                        let windowEnd = text.index(matchEnd, offsetBy: 1, limitedBy: text.endIndex) ?? text.endIndex
                        if text[windowStart..<windowEnd].lowercased().contains(needle) {
                            return true
                        }
                    }
                }
            }
            utf8.formIndex(after: &idx)
        }
        return false
    }

    /// Matches a lowercase ASCII needle against UTF-8 bytes using Unicode lowercasing (ASCII A-Z and U+212A Kelvin -> 'k').
    private static func matchLowercasedASCII(
        from start: Substring.UTF8View.Index,
        in utf8: Substring.UTF8View,
        needle: String.UTF8View
    ) -> Substring.UTF8View.Index? {
        var cursor = start
        let end = utf8.endIndex
        for expected in needle {
            guard cursor < end else { return nil }
            let byte = utf8[cursor]
            if asciiLower(byte) == expected {
                utf8.formIndex(after: &cursor)
                continue
            }
            // Unicode U+212A (KELVIN SIGN, UTF-8: E2 84 AA) lowercases to ASCII 'k'.
            if expected == UInt8(ascii: "k") && byte == 0xE2 {
                let next1 = utf8.index(after: cursor)
                guard next1 < end, utf8[next1] == 0x84 else { return nil }
                let next2 = utf8.index(after: next1)
                guard next2 < end, utf8[next2] == 0xAA else { return nil }
                cursor = utf8.index(after: next2)
                continue
            }
            return nil
        }
        return cursor
    }

    private static func asciiLower(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
    }

    private func makeTemporaryTextFile(text: String, baseName: String, fileExtension: String) -> URL? {
        let filename = "\(baseName)-\(UUID().uuidString).\(fileExtension)"
        let url = temporaryDirectory.appendingPathComponent(filename)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            temporaryShareURL = url
            return url
        } catch {
            print("ClipboardShareService: Failed to write temp file: \(error)")
            return nil
        }
    }

    func finishActiveShare() {
        activeService?.delegate = nil
        if let url = temporaryShareURL {
            try? FileManager.default.removeItem(at: url)
            temporaryShareURL = nil
        }
        activeService = nil
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        if activeService === sharingService { finishActiveShare() }
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        if activeService === sharingService { finishActiveShare() }
    }
}
