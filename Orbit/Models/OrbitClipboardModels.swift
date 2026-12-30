//
//  OrbitClipboardModels.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import AppKit
import Foundation
import ImageIO
import SwiftUI

nonisolated enum OrbitClipboardItemType: String, Codable {
    case text
    case richText
    case image
    case file
    case url
    case color
    case code
}

nonisolated struct OrbitClipboardSummary: Codable, Identifiable, Equatable {
    let uniqueId: String
    let itemType: String
    let pasteboardType: String
    let title: String
    let subtitle: String?
    let previewText: String?
    let previewImageData: Data?
    let timestamp: Int64
    let appName: String
    let appPath: String
    let filePaths: [String]?
    let urlString: String?
    let isTemporary: Bool

    var id: String { uniqueId }
}

extension OrbitClipboardSummary {
    // Unknown summary types can still be displayed and copied by ID through Deck.
    var itemTypeValue: OrbitClipboardItemType? {
        OrbitClipboardItemType(rawValue: itemType)
    }

    var displayTitle: String {
        if let previewText, !previewText.isEmpty {
            return previewText
        }
        return title
    }

    /// The text to show, and whether Deck cut it short. Deck marks a cut with a line of three dots.
    private var excerpt: (text: Substring, isCut: Bool) {
        let marker = "\n..."
        let title = displayTitle
        let text = title.hasSuffix(marker) ? title.dropLast(marker.count) : title[...]
        let head = text.prefix(240)
        return (head, head.endIndex < title.endIndex)
    }

    /// A passage without the blank lines that would waste the space on a card.
    var snippet: String {
        let title = displayTitle
        let marker = "\n..."
        let text = title.hasSuffix(marker) ? title.dropLast(marker.count) : title[...]
        let utf8 = text.utf8
        let end = text.endIndex

        var result = ""
        result.reserveCapacity(min(utf8.count, 244))
        var hasWord = false
        var pendingSpace = false
        var charCount = 0
        var i = text.startIndex
        var runStart = i

        while i < end && charCount < 240 {
            let b = utf8[i]
            let next = utf8.index(after: i)
            if b < 0x80 && (next == end || utf8[next] < 0x80) {
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    if runStart < i {
                        if pendingSpace {
                            result.append(" ")
                            pendingSpace = false
                        }
                        result.append(contentsOf: text[runStart..<i])
                        hasWord = true
                    }
                    if hasWord { pendingSpace = true }
                    if b == 0x0D && next < end && utf8[next] == 0x0A {
                        i = utf8.index(after: next)
                    } else {
                        i = next
                    }
                    runStart = i
                    charCount += 1
                } else {
                    i = next
                    charCount += 1
                }
            } else {
                let nextChar = text.index(after: i)
                if text[i].isWhitespace {
                    if runStart < i {
                        if pendingSpace {
                            result.append(" ")
                            pendingSpace = false
                        }
                        result.append(contentsOf: text[runStart..<i])
                        hasWord = true
                    }
                    if hasWord { pendingSpace = true }
                    i = nextChar
                    runStart = i
                } else {
                    i = nextChar
                }
                charCount += 1
            }
        }

        if runStart < i {
            if pendingSpace {
                result.append(" ")
            }
            result.append(contentsOf: text[runStart..<i])
            hasWord = true
        }

        if i < title.endIndex && hasWord {
            result.append("…")
        }
        return result
    }

    /// The first lines of code with their indentation reduced to one step per level, so the code itself stays in view.
    var codeLines: [String] {
        let text = excerpt.text
        guard !text.isEmpty else { return [] }

        var parsed: [(indent: Int, content: Substring)] = []
        parsed.reserveCapacity(8)
        var base = Int.max
        let utf8 = text.utf8
        let end = text.endIndex
        var lineStart = text.startIndex

        func processLine(_ line: Substring) {
            let lUtf8 = line.utf8
            let lEnd = line.endIndex
            var idx = line.startIndex
            var indent = 0
            while idx < lEnd {
                let b = lUtf8[idx]
                let next = lUtf8.index(after: idx)
                if b < 0x80 && (next == lEnd || lUtf8[next] < 0x80) {
                    if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                        indent += (b == 0x09) ? 4 : 1
                        if b == 0x0D && next < lEnd && lUtf8[next] == 0x0A {
                            idx = lUtf8.index(after: next)
                        } else {
                            idx = next
                        }
                    } else {
                        break
                    }
                } else {
                    let ch = line[idx]
                    guard ch.isWhitespace else { break }
                    indent += (ch == "\t") ? 4 : 1
                    idx = line.index(after: idx)
                }
            }
            guard idx < lEnd else { return }
            if indent < base { base = indent }
            parsed.append((indent, line[idx..<lEnd]))
        }

        var i = lineStart
        while i < end {
            let b = utf8[i]
            let next = utf8.index(after: i)
            if b < 0x80 && (next == end || utf8[next] < 0x80) {
                if b >= 0x0A && b <= 0x0D {
                    if lineStart < i {
                        processLine(text[lineStart..<i])
                    }
                    if b == 0x0D && next < end && utf8[next] == 0x0A {
                        i = utf8.index(after: next)
                    } else {
                        i = next
                    }
                    lineStart = i
                } else {
                    i = next
                }
            } else {
                let nextChar = text.index(after: i)
                if text[i].isNewline {
                    if lineStart < i {
                        processLine(text[lineStart..<i])
                    }
                    i = nextChar
                    lineStart = i
                } else {
                    i = nextChar
                }
            }
        }
        if lineStart < end {
            processLine(text[lineStart..<end])
        }

        guard !parsed.isEmpty else { return [] }
        var unit = Int.max
        for entry in parsed {
            let diff = entry.indent - base
            if diff > 0 && diff < unit { unit = diff }
        }
        if unit == Int.max { unit = 1 }

        var output: [String] = []
        output.reserveCapacity(parsed.count)
        for entry in parsed {
            let level = min((entry.indent - base) / unit, 3)
            switch level {
            case 0: output.append(String(entry.content))
            case 1: output.append("  " + entry.content)
            case 2: output.append("    " + entry.content)
            default: output.append("      " + entry.content)
            }
        }
        return output
    }

    var link: URL? {
        itemTypeValue == .url ? URL(string: urlString ?? title) : nil
    }

    /// Deck stores colors as #RGB, #RRGGBB or #RRGGBBAA. A renamed color keeps its value in the subtitle.
    var color: Color? {
        guard itemTypeValue == .color else { return nil }
        if let subtitle, let parsed = Self.color(hex: subtitle) {
            return parsed
        }
        return Self.color(hex: title)
    }

    @inline(__always)
    private static func hexNibble(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 0x30...0x39: return UInt32(byte &- 0x30)
        case 0x41...0x46: return UInt32(byte &- 0x37)
        case 0x61...0x66: return UInt32(byte &- 0x57)
        default: return nil
        }
    }

    private static func color(hex text: String) -> Color? {
        let utf8 = text.utf8
        var start = text.startIndex
        var end = text.endIndex
        // Fast trim for ASCII whitespace; fall back to Foundation trimming only on non-ASCII boundary bytes.
        while start < end {
            let b = utf8[start]
            if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                utf8.formIndex(after: &start)
            } else if b >= 0x80 {
                return colorFallback(hex: text)
            } else {
                break
            }
        }
        while end > start {
            let prev = utf8.index(before: end)
            let b = utf8[prev]
            if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                end = prev
            } else if b >= 0x80 {
                return colorFallback(hex: text)
            } else {
                break
            }
        }
        guard start < end else { return nil }
        if utf8[start] == 0x23 { // '#'
            utf8.formIndex(after: &start)
        }
        let count = utf8.distance(from: start, to: end)
        guard count == 3 || count == 6 || count == 8 else { return nil }

        var nibbles = (UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0), UInt32(0))
        var idx = start
        var n = 0
        while idx < end {
            guard let v = hexNibble(utf8[idx]) else { return nil }
            switch n {
            case 0: nibbles.0 = v
            case 1: nibbles.1 = v
            case 2: nibbles.2 = v
            case 3: nibbles.3 = v
            case 4: nibbles.4 = v
            case 5: nibbles.5 = v
            case 6: nibbles.6 = v
            default: nibbles.7 = v
            }
            n += 1
            utf8.formIndex(after: &idx)
        }

        let r: UInt32
        let g: UInt32
        let b: UInt32
        let a: UInt32
        switch count {
        case 3:
            r = (nibbles.0 << 4) | nibbles.0
            g = (nibbles.1 << 4) | nibbles.1
            b = (nibbles.2 << 4) | nibbles.2
            a = 0xFF
        case 6:
            r = (nibbles.0 << 4) | nibbles.1
            g = (nibbles.2 << 4) | nibbles.3
            b = (nibbles.4 << 4) | nibbles.5
            a = 0xFF
        default:
            r = (nibbles.0 << 4) | nibbles.1
            g = (nibbles.2 << 4) | nibbles.3
            b = (nibbles.4 << 4) | nibbles.5
            a = (nibbles.6 << 4) | nibbles.7
        }
        return Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }

    private static func colorFallback(hex text: String) -> Color? {
        var hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        if hex.count == 6 { hex += "FF" }
        guard hex.count == 8, hex.allSatisfy(\.isHexDigit), let value = UInt32(hex, radix: 16) else { return nil }
        func channel(_ shift: UInt32) -> Double { Double((value >> shift) & 0xFF) / 255 }
        return Color(.sRGB, red: channel(24), green: channel(16), blue: channel(8), opacity: channel(0))
    }

    /// Age in words. Seconds would be out of date as soon as they are read.
    var age: String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return (date > .now - 60 ? .now : date).formatted(.relative(presentation: .named))
    }

    /// Everything the card and the preview show together, for VoiceOver.
    var spokenDescription: String {
        let content: String
        if let link {
            content = link.shortHost + link.shortPath
        } else if color != nil || primaryFilePath != nil || itemTypeValue == .image {
            content = Self.deduplicatedTitleSubtitle(title: title, subtitle: subtitle)
        } else {
            let textSnippet = snippet
            content = textSnippet.isEmpty
                ? Self.deduplicatedTitleSubtitle(title: title, subtitle: subtitle)
                : textSnippet
        }
        return [content, appName, age].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private static func deduplicatedTitleSubtitle(title: String, subtitle: String?) -> String {
        guard let subtitle, subtitle != title else { return title }
        return title + ", " + subtitle
    }

    var primaryFilePath: String? {
        filePaths?.first
    }

    /// Decoding on the main thread would stall the ring while its cards fan out.
    @concurrent
    nonisolated static func thumbnails(for items: [OrbitClipboardSummary]) async -> [String: CGImage] {
        await withTaskGroup(of: (String, CGImage?).self) { group in
            for item in items {
                guard let data = item.previewImageData else { continue }
                group.addTask { (item.uniqueId, makeThumbnail(from: data)) }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    private nonisolated(unsafe) static let thumbnailOptions: CFDictionary = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 480,
    ] as CFDictionary

    private nonisolated static func makeThumbnail(from data: Data) -> CGImage? {
        // Enough for the preview inside the largest ring on a Retina display.
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) {
            return thumbnail
        }
        // AppKit reads a few formats that Image I/O does not.
        return NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}

nonisolated struct OrbitClipboardPayload: Codable, Equatable {
    let uniqueId: String
    let itemType: OrbitClipboardItemType
    let pasteboardType: String
    let text: String?
    let urlString: String?
    let filePaths: [String]?
    let imageData: Data?
}
