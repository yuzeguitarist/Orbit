import AppKit
import Metal
import SwiftUI
import Testing
@testable import Orbit

@MainActor
struct VortexTests {
    @Test func dissolveUsesTheRemainingDistanceInTheRotatedCard() {
        let origin = CGPoint(x: 230, y: 130)
        let center = CGPoint(x: 100, y: 130)
        func effect(_ offset: CGSize) -> VortexCaptureModifier {
            VortexCaptureModifier(progress: 0, origin: origin, dragOffset: offset, center: center,
                                  captureRadius: 60, reduceMotion: false)
        }

        #expect(effect(CGSize(width: -130, height: 0)).targetOffset == .zero)

        // A 90° clockwise card must move (-30, -20) in the window, or (-20, 30) locally.
        var dropped = effect(CGSize(width: -100, height: 20))
        dropped.animatableData = 0.5
        #expect(dropped.progress == 0.5)
        #expect(abs(dropped.targetOffset.width + 20) < 0.0001)
        #expect(abs(dropped.targetOffset.height - 30) < 0.0001)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal"))
    func bundledShaderPaintsARoundGoldRimWithADarkCore() throws {
        let bundle = Bundle(for: AppDelegate.self)
        _ = try #require(bundle.url(forResource: "default", withExtension: "metallib"))
        // Virtualized runners without Metal can verify packaging only.

        let image = try #require(ImageRenderer(content: VortexView(proximity: 1)).cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        let row = image.height / 2
        let core = try #require(pixels.colorAt(x: image.width / 2, y: row)?.usingColorSpace(.deviceRGB))
        #expect(core.alphaComponent > 0.99)
        #expect(core.brightnessComponent < 0.02)
        #expect(pixels.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        var radii = [Int]()
        var gold = 0
        for degrees in stride(from: 0, to: 360, by: 5) {
            let angle = Double(degrees) * .pi / 180
            var radius = 0
            for r in 1..<row {
                let x = row + Int((Double(r) * cos(angle)).rounded())
                let y = row + Int((Double(r) * sin(angle)).rounded())
                guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.alphaComponent > 0.5 else { continue }
                radius = r
                if color.redComponent > 0.7, color.greenComponent > 0.5, color.redComponent > color.blueComponent + 0.08 {
                    gold += 1
                }
            }
            radii.append(radius)
        }
        #expect(image.width == Int(OrbitConfig.cardSize.vortexSize))
        #expect(radii.allSatisfy { (0.25...0.35).contains(Double($0) / Double(image.width)) })
        let rimRatio = CGFloat(radii.sorted()[radii.count / 2]) / CGFloat(image.width)
        for size in CardSize.allCases {
            let innerRadius = size.orbitRadius - size.cardHeight / 2
            let visibleRadius = size.vortexSize * rimRatio
            #expect((0.6...0.75).contains(visibleRadius / innerRadius))
        }
        #expect(Set(radii).count > 2)
        #expect(gold > 10)
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal"))
    func infallErodesTheCardFromTheCenterBeforeItVanishes() throws {
        let middle = try card(progress: 0.45)
        #expect(try #require(middle.colorAt(x: 80, y: 80)).alphaComponent < 0.05)
        let colors = (50..<110).flatMap { x in
            (50..<110).compactMap { middle.colorAt(x: x, y: $0)?.usingColorSpace(.deviceRGB) }
        }
        // Both the original blue surface and the hot torn edge must be visible.
        #expect(colors.contains { $0.alphaComponent > 0.9 && $0.blueComponent > 0.8 && $0.redComponent < 0.3 })
        #expect(colors.contains { $0.alphaComponent > 0.25 && $0.redComponent > 0.7 && $0.greenComponent > 0.5 })
        let end = try card(progress: 1)
        #expect((0..<160).allSatisfy { x in
            (0..<160).allSatisfy { end.colorAt(x: x, y: $0)?.alphaComponent == 0 }
        })
    }

    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "Requires Metal"))
    func anOffCenterDropTurnsAndDrawsTheRemainingMaterialInward() throws {
        // The card starts 40 points right of the mouth. Straight shrinkage would leave y unchanged.
        let frame = try card(progress: 0.53, x: 40)
        var area = 0.0, xSum = 0.0, ySum = 0.0
        for y in 0..<160 {
            for x in 0..<160 {
                let alpha = frame.colorAt(x: x, y: y)?.alphaComponent ?? 0
                area += alpha
                xSum += (Double(x) - 79.5) * alpha
                ySum += (Double(y) - 79.5) * alpha
            }
        }
        try #require(area > 20)
        let x = 40 + xSum / area
        let y = ySum / area
        #expect(abs(y) > 10)
        #expect(hypot(x, y) < 38)
    }

    @Test func reducedMotionAndKeyboardDeletionFadeAtTheOriginalLocation() throws {
        for (reduceMotion, radius) in [(true, 60.0), (false, 0.0)] {
            let middle = try card(progress: 0.5, x: 40, radius: radius, reduceMotion: reduceMotion)
            for x in [59, 80, 101] {
                let pixel = try #require(middle.colorAt(x: x, y: 80)?.usingColorSpace(.deviceRGB))
                #expect(abs(pixel.alphaComponent - 0.5) < 0.02)
                #expect(pixel.blueComponent > 0.9)
            }
            #expect(middle.colorAt(x: 42, y: 80)?.alphaComponent == 0)
        }
    }

    private func card(progress: Double, x: CGFloat = 0, radius: CGFloat = 60,
                      reduceMotion: Bool = false) throws -> NSBitmapImageRep {
        let content = Color.blue
            .frame(width: 54, height: 54)
            .modifier(VortexCaptureModifier(
                progress: progress, origin: CGPoint(x: 0, y: -130),
                dragOffset: CGSize(width: x, height: 130), center: .zero,
                captureRadius: radius, reduceMotion: reduceMotion
            ))
            .frame(width: 160, height: 160)
        return NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: content).cgImage))
    }
}
