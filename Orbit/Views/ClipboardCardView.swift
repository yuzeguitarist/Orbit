//
//  ClipboardCardView.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import AppKit
import SwiftUI

struct ClipboardCardView: View {
    let item: OrbitClipboardSummary
    let thumbnail: CGImage?
    let index: Int
    let isSelected: Bool
    let animationProgress: Double
    let rotation: Double
    let orbitAngle: Double
    let contentShift: CGFloat

    @Binding var dragState: CardDragState
    let dissolveProgress: Double
    let originalPosition: CGPoint
    let windowCenter: CGPoint
    let windowBounds: CGRect
    let dragCoordinateSpaceName: String
    let vortexActive: Bool

    @Environment(\.colorScheme) private var colorScheme

    private var cardSize: CardSize { OrbitConfig.cardSize }
    private var contentWidth: CGFloat { cardSize.clipboardContentWidth }
    private var contentHeight: CGFloat { contentWidth * 0.86 }
    // The smallest cards keep readable type and show fewer words instead.
    private var textSize: CGFloat { max(10, cardSize.letterFontSize - 2) }
    private var detailSize: CGFloat { max(9, textSize - 1.5) }
    /// What a two-line caption leaves for the icon above it.
    private var iconHeight: CGFloat { contentHeight - detailSize * 2.5 - 3 }

    private var contentRotation: Double {
        OrbitConfig.lockRingItemsUpright ? -(orbitAngle + rotation) : 0
    }

    private var isDarkCard: Bool { OrbitConfig.isDarkCard(in: colorScheme) }

    private var primaryTextColor: Color {
        isDarkCard ? Color.white.opacity(0.9) : Color(white: 0.15)
    }

    private var usesLiquidGlass: Bool {
        guard OrbitConfig.cardMaterial == .liquidGlass,
              OrbitConfig.clipboardRingUsesLiquidGlass else {
            return false
        }
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    var body: some View {
        OrbitCardView(
            isSelected: isSelected,
            animationProgress: animationProgress,
            rotation: rotation,
            dragState: $dragState,
            dissolveProgress: dissolveProgress,
            originalPosition: originalPosition,
            windowCenter: windowCenter,
            windowBounds: windowBounds,
            dragCoordinateSpaceName: dragCoordinateSpaceName,
            dropActivationRadius: OrbitConfig.centerDropRadius,
            vortexActive: vortexActive,
            usesLiquidGlass: usesLiquidGlass
        ) {
            ZStack {
                face
                    .frame(width: contentWidth, height: contentHeight)
                    .rotationEffect(.degrees(contentRotation))
                    .offset(y: -cardSize.cardHeight * 0.085)
                // The number key that selects this card. Its fixed distance from the rim lines the numbers up like a dial.
                Text(verbatim: "\(index + 1)")
                    .font(.system(size: cardSize.letterFontSize - 1, weight: .semibold))
                    .foregroundColor(OrbitConfig.cardMarkerColor(isDark: isDarkCard))
                    .rotationEffect(.degrees(contentRotation))
                    .offset(y: cardSize.cardHeight * 0.31)
            }
            .offset(x: contentShift)
            .animation(OrbitConfig.selectionAnimation, value: contentShift)
        }
    }

    @ViewBuilder
    private var face: some View {
        if let thumbnail {
            Image(decorative: thumbnail, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: contentWidth, height: contentHeight)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .hairline(cornerRadius: 7)
        } else if let color = item.color {
            RoundedRectangle(cornerRadius: contentHeight * 0.22, style: .continuous)
                .fill(color)
                .hairline(cornerRadius: contentHeight * 0.22)
                .frame(width: contentHeight * 0.88, height: contentHeight * 0.88)
        } else if let path = item.primaryFilePath {
            VStack(spacing: 2) {
                Image(nsImage: FileIcon.image(forPath: path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(height: iconHeight)
                caption(item.title, lines: 2)
                    .truncationMode(.middle)
            }
        } else if let link = item.link {
            VStack(spacing: 3) {
                symbol("link", size: iconHeight * 0.8)
                // Break long hosts after a dot instead of inside a word.
                caption(link.shortHost.replacing(".", with: ".\u{200B}"), lines: 2)
            }
        } else if item.itemTypeValue == .code {
            let lines = item.codeLines
            if !lines.isEmpty {
                CodeExcerpt(lines: Array(lines.prefix(4)), fontSize: detailSize)
                    .foregroundColor(primaryTextColor)
            } else {
                symbol(fallbackSymbol, size: contentHeight * 0.6)
            }
        } else if item.itemTypeValue != .image, item.itemTypeValue != .color {
            let textSnippet = item.snippet
            if !textSnippet.isEmpty {
                Text(textSnippet)
                    .font(.system(size: textSnippet.count <= 6 ? textSize + 3 : textSize))
                    .foregroundColor(primaryTextColor)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
            } else {
                symbol(fallbackSymbol, size: contentHeight * 0.6)
            }
        } else {
            symbol(fallbackSymbol, size: contentHeight * 0.6)
        }
    }

    private func caption(_ text: String, lines: Int) -> some View {
        Text(text)
            .font(.system(size: detailSize, weight: .medium))
            .foregroundColor(primaryTextColor)
            .lineLimit(lines)
            .multilineTextAlignment(.center)
    }

    private func symbol(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .light))
            .foregroundColor(primaryTextColor.opacity(0.7))
    }

    private var fallbackSymbol: String {
        switch item.itemTypeValue {
        case .image: "photo"
        case .color: "paintpalette"
        case .text, .richText, .code: "text.alignleft"
        default: "doc"
        }
    }
}

/// Unwrapped code. Long lines fade out at the edge instead of ending in dots.
struct CodeExcerpt: View {
    let lines: [String]
    let fontSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: fontSize * 0.2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).fixedSize()
            }
        }
        .font(.system(size: fontSize, design: .monospaced))
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
    }
}

extension View {
    /// Keeps white pictures and swatches visible on a white card.
    func hairline(cornerRadius: CGFloat) -> some View {
        overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.gray.opacity(0.5), lineWidth: 0.5))
    }
}

/// Finder icons for copied files and for the apps they came from.
enum FileIcon {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        // About 115 KB each once drawn. A full ring needs at most 18.
        cache.countLimit = 32
        return cache
    }()

    static func image(forPath path: String) -> NSImage {
        if let cached = cache.object(forKey: path as NSString) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(icon, forKey: path as NSString)
        return icon
    }
}

extension URL {
    /// The recognizable part of a link. Addresses without a host, such as mailto, keep their full text.
    var shortHost: String {
        // A data URL can hold megabytes.
        guard let host = host(), !host.isEmpty else { return String(absoluteString.prefix(80)) }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The path shown below the host. Queries, fragments and credentials can hold secrets, so they are left out.
    var shortPath: String {
        guard host() != nil, path().count > 1 else { return "" }
        return String(path(percentEncoded: false).prefix(200))
    }
}
