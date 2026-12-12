import CoreGraphics
import Testing
@testable import Orbit

struct DragGeometryTests {
    private struct Legacy {
        let windowBounds: CGRect
        let originalPosition: CGPoint
        let windowCenter: CGPoint
        let cardWidth: CGFloat
        let cardHeight: CGFloat
        var edgeInset: CGFloat { max(35, cardWidth * 0.25) }
        var edgeResistanceRange: CGFloat { max(120, cardWidth) }

        func applyEdgeResistance(to delta: CGSize, currentOffset: CGSize) -> CGSize {
            guard windowBounds.width > 0, windowBounds.height > 0 else { return delta }
            let currentX = originalPosition.x + currentOffset.width
            let currentY = originalPosition.y + currentOffset.height
            let baseVector = CGVector(dx: currentX - windowCenter.x, dy: currentY - windowCenter.y)
            let baseRadius = sqrt(baseVector.dx * baseVector.dx + baseVector.dy * baseVector.dy)
            guard baseRadius > 0.0001 else { return delta }
            let outward = CGVector(dx: baseVector.dx / baseRadius, dy: baseVector.dy / baseRadius)
            let deltaVector = CGVector(dx: delta.width, dy: delta.height)
            let radial = deltaVector.dx * outward.dx + deltaVector.dy * outward.dy
            let tangential = CGVector(dx: deltaVector.dx - radial * outward.dx, dy: deltaVector.dy - radial * outward.dy)
            var adjustedRadial = radial
            if radial > 0 {
                let maxRadius = maxRadiusAlong(direction: outward, fallbackRadius: baseRadius)
                let remaining = max(0, maxRadius - baseRadius)
                if remaining < edgeResistanceRange {
                    adjustedRadial = radial * max(0, remaining / edgeResistanceRange)
                }
            }
            return CGSize(width: tangential.dx + adjustedRadial * outward.dx,
                          height: tangential.dy + adjustedRadial * outward.dy)
        }

        private func maxRadiusAlong(direction: CGVector, fallbackRadius: CGFloat) -> CGFloat {
            let safeBounds = windowBounds.insetBy(dx: cardWidth * 0.5 + edgeInset, dy: cardHeight * 0.5 + edgeInset)
            guard safeBounds.width > 0, safeBounds.height > 0 else { return fallbackRadius }
            var candidates: [CGFloat] = []
            if abs(direction.dx) > 0.0001 {
                candidates.append((safeBounds.minX - windowCenter.x) / direction.dx)
                candidates.append((safeBounds.maxX - windowCenter.x) / direction.dx)
            }
            if abs(direction.dy) > 0.0001 {
                candidates.append((safeBounds.minY - windowCenter.y) / direction.dy)
                candidates.append((safeBounds.maxY - windowCenter.y) / direction.dy)
            }
            return candidates.filter { $0 > 0 }.min() ?? fallbackRadius
        }

        func clampOffsetToBounds(_ offset: CGSize) -> CGSize {
            let safeBounds = windowBounds.insetBy(dx: cardWidth * 0.5 + edgeInset, dy: cardHeight * 0.5 + edgeInset)
            guard safeBounds.width > 0, safeBounds.height > 0 else { return offset }
            let centerX = originalPosition.x + offset.width
            let centerY = originalPosition.y + offset.height
            let clampedX = min(max(centerX, safeBounds.minX), safeBounds.maxX)
            let clampedY = min(max(centerY, safeBounds.minY), safeBounds.maxY)
            return CGSize(width: clampedX - originalPosition.x, height: clampedY - originalPosition.y)
        }
    }

    @Test(arguments: [
        (width: 600.0, height: 600.0, x: 300.0, y: 130.0, cardWidth: 130.0, cardHeight: 120.0),
        (width: 500.0, height: 500.0, x: 180.0, y: 120.0, cardWidth: 100.0, cardHeight: 92.0),
        (width: 700.0, height: 700.0, x: 510.0, y: 360.0, cardWidth: 160.0, cardHeight: 148.0)
    ])
    func optimizedGeometryMatchesLegacyExactly(fixture: (width: Double, height: Double, x: Double, y: Double, cardWidth: Double, cardHeight: Double)) {
        let bounds = CGRect(x: 0, y: 0, width: fixture.width, height: fixture.height)
        let center = CGPoint(x: fixture.width / 2, y: fixture.height / 2)
        let origin = CGPoint(x: fixture.x, y: fixture.y)
        let optimized = DragGeometry(windowBounds: bounds, windowCenter: center, originalPosition: origin,
                                     cardWidth: fixture.cardWidth, cardHeight: fixture.cardHeight)
        let legacy = Legacy(windowBounds: bounds, originalPosition: origin, windowCenter: center,
                            cardWidth: fixture.cardWidth, cardHeight: fixture.cardHeight)
        var optimizedOffset = CGSize.zero
        var legacyOffset = CGSize.zero
        for index in 0..<1500 {
            let angle = Double(index % 628) / 100.0
            let radius = 0.5 + Double(index % 17) / 8.0
            let delta = CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
            let optimizedDelta = optimized.applyEdgeResistance(to: delta, currentOffset: optimizedOffset)
            let legacyDelta = legacy.applyEdgeResistance(to: delta, currentOffset: legacyOffset)
            #expect(optimizedDelta == legacyDelta)
            optimizedOffset = optimized.clampOffsetToBounds(CGSize(width: optimizedOffset.width + optimizedDelta.width,
                                                                   height: optimizedOffset.height + optimizedDelta.height))
            legacyOffset = legacy.clampOffsetToBounds(CGSize(width: legacyOffset.width + legacyDelta.width,
                                                             height: legacyOffset.height + legacyDelta.height))
            #expect(optimizedOffset == legacyOffset)
            if index % 997 == 0 {
                optimizedOffset = .zero
                legacyOffset = .zero
            }
        }
    }
}
