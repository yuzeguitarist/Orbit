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

        let isXML = Self.hasCaseInsensitiveASCIIPrefix(trimmed, prefix: "<?xml")
        if isXML, Self.containsLowercasedNeedle(trimmed, asciiPrefix: "<plist", fullNeedle: "<plist") {
            return "plist"
        }

        if Self.containsSwiftImport(trimmed) {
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

    private static func hasCaseInsensitiveASCIIPrefix(_ text: Substring, prefix: StaticString) -> Bool {
        let utf8 = text.utf8
        let prefixLen = prefix.utf8CodeUnitCount
        guard utf8.count >= prefixLen else { return false }
        var idx = utf8.startIndex
        for i in 0..<prefixLen {
            let expected = prefix.withUTF8Buffer { $0[i] }
            let byte = asciiLower(utf8[idx])
            if byte != expected { return false }
            utf8.formIndex(after: &idx)
        }
        // Confirm exact Unicode grapheme boundary equivalence (e.g. combining mark on last char).
        let windowEnd = text.index(idx, offsetBy: 1, limitedBy: text.endIndex) ?? text.endIndex
        return text[..<windowEnd].lowercased().hasPrefix(prefix.description)
    }

    private static func containsLowercasedNeedle(_ text: Substring, asciiPrefix: StaticString, fullNeedle: String) -> Bool {
        let utf8 = text.utf8
        let prefixLen = asciiPrefix.utf8CodeUnitCount
        guard utf8.count >= prefixLen else { return false }
        let firstByte = asciiPrefix.withUTF8Buffer { $0[0] }
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            if asciiLower(utf8[idx]) == firstByte {
                var probe = idx
                var matched = true
                for i in 1..<prefixLen {
                    utf8.formIndex(after: &probe)
                    if probe == end || asciiLower(utf8[probe]) != asciiPrefix.withUTF8Buffer({ $0[i] }) {
                        matched = false
                        break
                    }
                }
                if matched {
                    utf8.formIndex(after: &probe)
                    let windowStart = text.index(idx, offsetBy: -1, limitedBy: text.startIndex) ?? text.startIndex
                    let windowEnd = text.index(probe, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex
                    if text[windowStart..<windowEnd].lowercased().contains(fullNeedle) {
                        return true
                    }
                }
            }
            utf8.formIndex(after: &idx)
        }
        return false
    }

    /// Single-pass search for "import swiftui", "import appkit", or "import foundation" with exact Unicode lowercased() equivalence.
    private static func containsSwiftImport(_ text: Substring) -> Bool {
        // Every match begins with ASCII case-insensitive "import " (exhaustively verified over all Unicode scalars).
        let utf8 = text.utf8
        let prefix: [UInt8] = [0x69, 0x6D, 0x70, 0x6F, 0x72, 0x74, 0x20] // "import "
        guard utf8.count >= 13 else { return false } // min length: "import appkit" (13)
        var idx = utf8.startIndex
        let end = utf8.endIndex
        while idx < end {
            let b0 = utf8[idx]
            if b0 == 0x69 || b0 == 0x49 { // 'i' or 'I'
                var probe = idx
                var matched = true
                for i in 1..<7 {
                    utf8.formIndex(after: &probe)
                    if probe == end || asciiLower(utf8[probe]) != prefix[i] {
                        matched = false
                        break
                    }
                }
                if matched {
                    utf8.formIndex(after: &probe)
                    if probe < end {
                        let nextByte = asciiLower(utf8[probe])
                        if nextByte == 0x73 || nextByte == 0x61 || nextByte == 0x66 { // 's', 'a', 'f'
                            let windowStart = text.index(idx, offsetBy: -1, limitedBy: text.startIndex) ?? text.startIndex
                            let windowEnd = text.index(idx, offsetBy: 20, limitedBy: text.endIndex) ?? text.endIndex
                            let lower = text[windowStart..<windowEnd].lowercased()
                            if lower.contains("import swiftui") || lower.contains("import appkit") || lower.contains("import foundation") {
                                return true
                            }
                        }
                    }
                }
            }
            utf8.formIndex(after: &idx)
        }
        return false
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
