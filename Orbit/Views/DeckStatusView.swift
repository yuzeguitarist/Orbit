import SwiftUI

/// Explains the state of the Deck connection at the centre of the clipboard ring and offers the next step.
struct DeckStatusView: View {
    let state: ClipboardRingViewModel.LoadState
    let recover: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            switch state {
            case .failed(let message, let recovery?):
                pairing(recovery)
                text(message)
                Button(recovery.actionTitle, action: recover)
                    .buttonStyle(PillButtonStyle(size: .compact))
                    .padding(.top, 1)
                    .accessibilityIdentifier("clipboard.deck.recover")
            case .failed(let message, nil):
                text(message)
            case .empty:
                Image(systemName: "tray")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.secondary)
                text(NSLocalizedString("clipboard.deck.empty", comment: ""))
            case .idle, .loading, .loaded:
                pairing(nil)
                text(NSLocalizedString("clipboard.deck.connecting", comment: ""))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .ringCenterGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .frame(maxWidth: OrbitConfig.cardSize.innerRadius * 1.7)
    }

    private func text(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 12.5, weight: .medium))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// - Parameter recovery: nil while connecting.
    private func pairing(_ recovery: DeckRecovery?) -> some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 34, height: 34)
            Group {
                switch recovery {
                case nil:
                    // A repeating symbol effect renders through Metal and adds 110 MB to the peak footprint.
                    ProgressView().controlSize(.small)
                case .getDeck:
                    Image(systemName: "plus")
                case .openDeck:
                    Image(systemName: "power")
                case .updateDeck:
                    Image(systemName: "arrow.up")
                case .retry:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .frame(width: 18, height: 18)
            DeckIcon()
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// Deck's own icon, or an empty slot while it is not installed.
struct DeckIcon: View {
    var size: CGFloat = 34

    var body: some View {
        if let url = DeckApp.installedURL {
            Image(nsImage: FileIcon.image(forPath: url.path))
                .resizable()
                .frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
                .overlay(Image(systemName: "plus").font(.system(size: size * 0.32, weight: .medium)))
                .foregroundStyle(.secondary)
                .padding(size * 0.08)
                .frame(width: size, height: size)
        }
    }
}
