import SwiftUI

struct VortexCaptureModifier: ViewModifier, Animatable {
    nonisolated var progress: Double
    let origin: CGPoint
    let dragOffset: CGSize
    let center: CGPoint
    let captureRadius: CGFloat
    let reduceMotion: Bool

    @State private var start = Date.now

    private static let infall = ShaderLibrary.bundle(Bundle(for: AppDelegate.self)).orbitInfall

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var targetOffset: CGSize {
        // 外层先把正上方的卡片绕圆心旋转，再在窗口坐标里应用拖拽偏移。
        // 将落点到圆心的剩余位移逆旋回卡片坐标，避免在中心释放后飞过头。
        let angle = atan2(origin.x - center.x, center.y - origin.y)
        let remaining = CGSize(
            width: center.x - origin.x - dragOffset.width,
            height: center.y - origin.y - dragOffset.height
        )
        return remaining.applying(CGAffineTransform(rotationAngle: -angle))
    }

    func body(content: Content) -> some View {
        let t = min(1, max(0, progress))
        // Keep the gesture's host stable when the first drag mounts the timeline.
        ZStack {
            if reduceMotion || captureRadius == 0 {
                content.opacity(1 - t)
            } else {
                capture(content, progress: t)
            }
        }
    }

    @ViewBuilder
    private func capture(_ content: Content, progress t: Double) -> some View {
        let target = targetOffset
        let distance = hypot(target.width, target.height)
        let strength = max(0, 1 - distance / captureRadius)
        let amplitude = sqrt(strength) * max(0, 1 - t * 6)

        // Only the held card ticks. Neither the gesture nor the drop target moves.
        let movingCard = TimelineView(.animation(minimumInterval: 1.0 / 60, paused: amplitude == 0)) { timeline in
            let time = timeline.date.timeIntervalSince(start)
            content
                .rotationEffect(.degrees(amplitude * (2.1 * sin(33 * time) + 0.8 * cos(54 * time))))
                .offset(x: amplitude * (1.4 * cos(38 * time) + 0.5 * sin(59 * time)),
                        y: amplitude * (1.2 * sin(43 * time) + 0.6 * cos(27 * time)))
        }

        // Even a disabled layerEffect rasterizes live glass without its backdrop.
        if t >= 1 {
            movingCard.opacity(0)
        } else if t == 0 {
            movingCard
        } else {
            let scale = pow(1 - t * t, 1.5)
            let angle = t * (0.15 + t * (0.9 + 3.1 * t))
            let rotated = target.applying(CGAffineTransform(rotationAngle: angle))
            movingCard
                .padding(64)
                .layerEffect(
                    Self.infall(.boundingRect, .float2(target.width, target.height), .float(t)),
                    maxSampleOffset: CGSize(width: 128, height: 128)
                )
                .padding(-64)
                // Orbit the actual release point about the mouth, including for rotated slots.
                .scaleEffect(scale)
                .rotationEffect(.radians(angle))
                .offset(x: target.width - rotated.width * scale, y: target.height - rotated.height * scale)
                .opacity(min(1, (1 - t) * 5))
        }
    }
}

#Preview {
    @Previewable @State var progress = 0.0
    VStack {
        RoundedRectangle(cornerRadius: 12)
            .fill(.blue)
            .frame(width: 100, height: 120)
            .modifier(VortexCaptureModifier(
                progress: progress,
                origin: CGPoint(x: 0, y: -100),
                dragOffset: CGSize(width: 20, height: 75),
                center: .zero,
                captureRadius: 60,
                reduceMotion: false
            ))
        Slider(value: $progress, in: 0 ... 1)
    }
    .padding()
}
