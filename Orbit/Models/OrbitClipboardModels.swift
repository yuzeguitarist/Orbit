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
        let (text, isCut) = excerpt
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return isCut && !words.isEmpty ? words + "…" : words
    }

    /// The first lines of code with their indentation reduced to one step per level, so the code itself stays in view.
    var codeLines: [String] {
        let lines = excerpt.text.split(whereSeparator: \.isNewline).compactMap { line -> (indent: Int, text: Substring)? in
            guard let start = line.firstIndex(where: { !$0.isWhitespace }) else { return nil }
            return (line[..<start].reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }, line[start...])
        }
        let base = lines.map(\.indent).min() ?? 0
        let unit = lines.map { $0.indent - base }.filter { $0 > 0 }.min() ?? 1
        return lines.map { String(repeating: "  ", count: min(($0.indent - base) / unit, 3)) + $0.text }
    }

    var link: URL? {
        itemTypeValue == .url ? URL(string: urlString ?? title) : nil
    }

    /// Deck stores colors as #RGB, #RRGGBB or #RRGGBBAA. A renamed color keeps its value in the subtitle.
    var color: Color? {
        guard itemTypeValue == .color else { return nil }
        return [subtitle, title].lazy.compactMap { $0 }.compactMap(Self.color(hex:)).first
    }

    private static func color(hex text: String) -> Color? {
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
            content = String(link.absoluteString.prefix(200))
        } else if color != nil || primaryFilePath != nil || itemTypeValue == .image || snippet.isEmpty {
            content = [title, subtitle].compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
                .joined(separator: ", ")
        } else {
            content = snippet
        }
        return [content, appName, age].filter { !$0.isEmpty }.joined(separator: ", ")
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

    private nonisolated static func makeThumbnail(from data: Data) -> CGImage? {
        // Enough for the preview inside the largest ring on a Retina display.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 480,
        ]
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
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
