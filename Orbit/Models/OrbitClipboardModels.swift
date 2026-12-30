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
        var title = displayTitle
        title.makeContiguousUTF8()
        let utf8 = title.utf8
        let fullCount = utf8.count
        let trimMarker = title.hasSuffix("\n...")
        let limitBytes = trimMarker ? fullCount - 4 : fullCount
        guard limitBytes > 0 else { return "" }

        return utf8.withContiguousStorageIfAvailable { buf -> String in
            // Output is at most limitBytes (for <= 240 chars) + 3 bytes for "…".
            var out: [UInt8] = []
            out.reserveCapacity(min(limitBytes, 256) + 3)
            var hasWord = false
            var pendingSpace = false
            var charCount = 0
            var i = 0

            while i < limitBytes && charCount < 240 {
                let b = buf[i]
                let next = i &+ 1
                if b < 0x80 && (next == limitBytes || buf[next] < 0x80) {
                    if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                        if hasWord { pendingSpace = true }
                        i = (b == 0x0D && next < limitBytes && buf[next] == 0x0A) ? (next &+ 1) : next
                        charCount &+= 1
                    } else {
                        if pendingSpace {
                            out.append(0x20)
                            pendingSpace = false
                        }
                        let runStart = i
                        i = next
                        charCount &+= 1
                        while i < limitBytes && charCount < 240 {
                            let c = buf[i]
                            let cn = i &+ 1
                            if c < 0x80 && (cn == limitBytes || buf[cn] < 0x80) {
                                if c == 0x20 || (c >= 0x09 && c <= 0x0D) { break }
                                i = cn
                                charCount &+= 1
                            } else {
                                break
                            }
                        }
                        out.append(contentsOf: UnsafeBufferPointer(rebasing: buf[runStart..<i]))
                        hasWord = true
                    }
                } else {
                    let sIdx = utf8.index(utf8.startIndex, offsetBy: i)
                    let nextCharIdx = title.index(after: sIdx)
                    let nextByte = utf8.distance(from: utf8.startIndex, to: nextCharIdx)
                    if title[sIdx].isWhitespace {
                        if hasWord { pendingSpace = true }
                    } else {
                        if pendingSpace {
                            out.append(0x20)
                            pendingSpace = false
                        }
                        out.append(contentsOf: UnsafeBufferPointer(rebasing: buf[i..<nextByte]))
                        hasWord = true
                    }
                    i = nextByte
                    charCount &+= 1
                }
            }

            if i < fullCount && hasWord {
                // UTF-8 encoding of U+2026 ("…")
                out.append(0xE2)
                out.append(0x80)
                out.append(0xA6)
            }
            return String(decoding: out, as: UTF8.self)
        } ?? ""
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
        var contiguous = text
        contiguous.makeContiguousUTF8()
        enum ParseOutcome {
            case parsed(UInt32, UInt32, UInt32, UInt32)
            case invalid
            case needsUnicodeTrim
        }
        let outcome: ParseOutcome = contiguous.utf8.withContiguousStorageIfAvailable { buf in
            var start = 0
            var end = buf.count
            while start < end {
                let b = buf[start]
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    start &+= 1
                } else if b >= 0x80 {
                    return .needsUnicodeTrim
                } else {
                    break
                }
            }
            while end > start {
                let b = buf[end &- 1]
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    end &-= 1
                } else if b >= 0x80 {
                    return .needsUnicodeTrim
                } else {
                    break
                }
            }
            guard start < end else { return .invalid }
            if buf[start] == 0x23 { // '#'
                start &+= 1
            }
            let count = end &- start
            switch count {
            case 3:
                guard let n0 = hexNibble(buf[start]),
                      let n1 = hexNibble(buf[start &+ 1]),
                      let n2 = hexNibble(buf[start &+ 2]) else { return .invalid }
                return .parsed((n0 << 4) | n0, (n1 << 4) | n1, (n2 << 4) | n2, 0xFF)
            case 6:
                guard let n0 = hexNibble(buf[start]),
                      let n1 = hexNibble(buf[start &+ 1]),
                      let n2 = hexNibble(buf[start &+ 2]),
                      let n3 = hexNibble(buf[start &+ 3]),
                      let n4 = hexNibble(buf[start &+ 4]),
                      let n5 = hexNibble(buf[start &+ 5]) else { return .invalid }
                return .parsed((n0 << 4) | n1, (n2 << 4) | n3, (n4 << 4) | n5, 0xFF)
            case 8:
                guard let n0 = hexNibble(buf[start]),
                      let n1 = hexNibble(buf[start &+ 1]),
                      let n2 = hexNibble(buf[start &+ 2]),
                      let n3 = hexNibble(buf[start &+ 3]),
                      let n4 = hexNibble(buf[start &+ 4]),
                      let n5 = hexNibble(buf[start &+ 5]),
                      let n6 = hexNibble(buf[start &+ 6]),
                      let n7 = hexNibble(buf[start &+ 7]) else { return .invalid }
                return .parsed((n0 << 4) | n1, (n2 << 4) | n3, (n4 << 4) | n5, (n6 << 4) | n7)
            default:
                return .invalid
            }
        } ?? .needsUnicodeTrim

        switch outcome {
        case .parsed(let r, let g, let b, let a):
            return Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
        case .invalid:
            return nil
        case .needsUnicodeTrim:
            return colorFallback(hex: text)
        }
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
