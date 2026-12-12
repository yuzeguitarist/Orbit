import SwiftUI

struct VortexView: View, Animatable {
    let proximity: CGFloat
    nonisolated var collapse: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now

    private static let shader = ShaderLibrary.bundle(Bundle(for: AppDelegate.self)).orbitVortex

    nonisolated var animatableData: Double {
        get { collapse }
        set { collapse = newValue }
    }

    var body: some View {
        let size = OrbitConfig.cardSize.vortexSize
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { timeline in
            Rectangle()
                .fill(Self.shader(
                    .boundingRect,
                    .float(reduceMotion ? 0 : timeline.date.timeIntervalSince(start)),
                    .float(proximity),
                    .float(reduceMotion ? 0 : min(1, max(0, collapse)))
                ))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Keep the action readable above the moving card, independent of the shader.
struct VortexPrompt: View {
    let action: LocalizedStringKey

    var body: some View {
        let cardSize = OrbitConfig.cardSize
        Text(action)
            .font(.system(size: 12, weight: .medium))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .ringCenterGlass()
            .frame(maxWidth: cardSize == .small ? 112 : 132)
            .padding(.bottom, cardSize.vortexSize * 0.14)
            .frame(height: cardSize.vortexSize, alignment: .bottom)
            .allowsHitTesting(false)
    }
}

#Preview {
    HStack(spacing: 0) {
        VortexView(proximity: 0).background(.white)
        VortexView(proximity: 1).background(.black)
    }
}
