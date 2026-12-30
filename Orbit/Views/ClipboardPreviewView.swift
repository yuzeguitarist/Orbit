import SwiftUI

/// The selected clipboard item, readable at the centre of the ring.
/// The panel keeps one size, so moving across the cards changes only what is inside it.
struct ClipboardPreviewView: View {
    let item: OrbitClipboardSummary
    let thumbnail: CGImage?

    private var radius: CGFloat { OrbitConfig.cardSize.innerRadius }
    private var fontSize: CGFloat { OrbitConfig.cardSize.previewFontSize }

    var body: some View {
        VStack(spacing: 6) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            source
        }
        .id(item.uniqueId)
        .transition(.opacity)
        .padding(.horizontal, 13)
        .padding(.top, 12)
        .padding(.bottom, 9)
        // The corners of this rectangle stay clear of the cards, including the enlarged selected one.
        .frame(width: radius * 1.58, height: radius * 1.2)
        .ringCenterGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(.easeOut(duration: 0.12), value: item.uniqueId)
        .allowsHitTesting(false)
        // The selected card already speaks all of this.
        .accessibilityHidden(true)
    }

    private var source: some View {
        HStack(spacing: 4) {
            Image(nsImage: FileIcon.image(forPath: item.appPath))
                .resizable()
                .frame(width: fontSize + 2, height: fontSize + 2)
            Text(item.appName)
                .lineLimit(1)
            Text(item.age)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .font(.system(size: fontSize - 2))
    }

    @ViewBuilder
    private var content: some View {
        if let thumbnail {
            Image(decorative: thumbnail, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .hairline(cornerRadius: 8)
        } else if let color = item.color {
            VStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(color)
                    .hairline(cornerRadius: 9)
                HStack(spacing: 6) {
                    Text(item.title)
                        .fontWeight(.medium)
                    // A renamed color still shows its value.
                    if let value = item.subtitle, value != item.title {
                        Text(value).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: fontSize))
                .monospacedDigit()
                .lineLimit(1)
            }
        } else if let path = item.primaryFilePath {
            VStack(spacing: 5) {
                Image(nsImage: FileIcon.image(forPath: path))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxHeight: radius * 0.44)
                Text(item.title)
                    .font(.system(size: fontSize - 0.5, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                // A renamed file still shows its real name.
                if let name = item.subtitle, name != item.title {
                    Text(name)
                        .font(.system(size: fontSize - 2))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } else if let link = item.link {
            let shortPath = link.shortPath
            VStack(spacing: 4) {
                Text(link.shortHost)
                    .font(.system(size: fontSize + 1, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.middle)
                if !shortPath.isEmpty {
                    Text(shortPath)
                        .font(.system(size: fontSize - 1.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                }
            }
        } else if item.itemTypeValue == .code {
            let lines = item.codeLines
            if !lines.isEmpty {
                CodeExcerpt(lines: Array(lines.prefix(7)), fontSize: fontSize - 2.5)
            } else {
                Text(item.subtitle ?? item.title)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
            }
        } else {
            let textSnippet = item.snippet
            if textSnippet.isEmpty {
                // Only spaces or line breaks were copied.
                Text(item.subtitle ?? item.title)
                    .font(.system(size: fontSize))
                    .foregroundStyle(.secondary)
            } else {
                // Short notes get large type. Long ones shrink before they are cut.
                ViewThatFits(in: .vertical) {
                    passage(textSnippet, size: fontSize + 1.5).fixedSize(horizontal: false, vertical: true)
                    passage(textSnippet, size: fontSize).fixedSize(horizontal: false, vertical: true)
                    passage(textSnippet, size: max(10, fontSize - 1.5)).fixedSize(horizontal: false, vertical: true)
                    passage(textSnippet, size: max(10, fontSize - 2.5))
                }
            }
        }
    }

    private func passage(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size))
            .lineSpacing(1)
            .multilineTextAlignment(.leading)
    }
}
