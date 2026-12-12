//
//  OrbitClipboardModels.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import AppKit
import Foundation
import ImageIO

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

    let normalizedDisplayTitle: String
    let normalizedSubtitle: String?

    var id: String { uniqueId }

    enum CodingKeys: String, CodingKey {
        case uniqueId, itemType, pasteboardType, title, subtitle, previewText, previewImageData
        case timestamp, appName, appPath, filePaths, urlString, isTemporary
    }

    init(
        uniqueId: String,
        itemType: String,
        pasteboardType: String,
        title: String,
        subtitle: String?,
        previewText: String?,
        previewImageData: Data?,
        timestamp: Int64,
        appName: String,
        appPath: String,
        filePaths: [String]?,
        urlString: String?,
        isTemporary: Bool
    ) {
        self.uniqueId = uniqueId
        self.itemType = itemType
        self.pasteboardType = pasteboardType
        self.title = title
        self.subtitle = subtitle
        self.previewText = previewText
        self.previewImageData = previewImageData
        self.timestamp = timestamp
        self.appName = appName
        self.appPath = appPath
        self.filePaths = filePaths
        self.urlString = urlString
        self.isTemporary = isTemporary

        normalizedDisplayTitle = ClipboardTextFormatter.normalizedText(
            Self.displayTitle(previewText: previewText, title: title)
        )
        normalizedSubtitle = subtitle.map(ClipboardTextFormatter.normalizedText)
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            uniqueId: try container.decode(String.self, forKey: .uniqueId),
            itemType: try container.decode(String.self, forKey: .itemType),
            pasteboardType: try container.decode(String.self, forKey: .pasteboardType),
            title: try container.decode(String.self, forKey: .title),
            subtitle: try container.decodeIfPresent(String.self, forKey: .subtitle),
            previewText: try container.decodeIfPresent(String.self, forKey: .previewText),
            previewImageData: try container.decodeIfPresent(Data.self, forKey: .previewImageData),
            timestamp: try container.decode(Int64.self, forKey: .timestamp),
            appName: try container.decode(String.self, forKey: .appName),
            appPath: try container.decode(String.self, forKey: .appPath),
            filePaths: try container.decodeIfPresent([String].self, forKey: .filePaths),
            urlString: try container.decodeIfPresent(String.self, forKey: .urlString),
            isTemporary: try container.decode(Bool.self, forKey: .isTemporary)
        )
    }
}

extension OrbitClipboardSummary {
    // Unknown summary types can still be displayed and copied by ID through Deck.
    var itemTypeValue: OrbitClipboardItemType? {
        OrbitClipboardItemType(rawValue: itemType)
    }

    var displayTitle: String {
        Self.displayTitle(previewText: previewText, title: title)
    }

    private nonisolated static func displayTitle(previewText: String?, title: String) -> String {
        if let previewText, !previewText.isEmpty {
            return previewText
        }
        return title
    }

    var previewImage: NSImage? {
        let cacheKey = uniqueId as NSString
        if let cached = OrbitClipboardImageCache.previewImages.object(forKey: cacheKey) {
            return cached
        }

        guard let previewImageData else { return nil }
        guard let image = OrbitClipboardImageCache.makeThumbnail(from: previewImageData) else {
            return nil
        }

        OrbitClipboardImageCache.previewImages.setObject(
            image,
            forKey: cacheKey,
            cost: OrbitClipboardImageCache.cacheCost(for: image)
        )
        return image
    }

    var primaryFilePath: String? {
        filePaths?.first
    }
}

private enum OrbitClipboardImageCache {
    static let previewImages: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 32
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func makeThumbnail(from data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return NSImage(data: data)
        }

        let maxPixelSize = Int(max(CardSize.extraLarge.iconSize * 2, 160))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]

        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(data: data)
        }

        return NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
    }

    static func cacheCost(for image: NSImage) -> Int {
        let width = max(Int(image.size.width.rounded(.up)), 1)
        let height = max(Int(image.size.height.rounded(.up)), 1)
        return width * height * 4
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
