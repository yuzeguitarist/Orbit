import CoreGraphics
import Foundation

let windowBounds = CGRect(x: 0, y: 0, width: 600, height: 600)
let originalPosition = CGPoint(x: 300, y: 130)
let windowCenter = CGPoint(x: 300, y: 300)
let cardWidth: CGFloat = 130
let cardHeight: CGFloat = 120
let edgeInset: CGFloat = max(35, cardWidth * 0.25)
let edgeResistanceRange: CGFloat = max(120, cardWidth)

#if LEGACY
func maxRadiusAlong(direction: CGVector, fallbackRadius: CGFloat) -> CGFloat {
    let safeBounds = windowBounds.insetBy(
        dx: cardWidth * 0.5 + edgeInset,
        dy: cardHeight * 0.5 + edgeInset
    )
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

    let positive = candidates.filter { $0 > 0 }
    return positive.min() ?? fallbackRadius
}

func applyEdgeResistance(to delta: CGSize, currentOffset: CGSize) -> CGSize {
    guard windowBounds.width > 0, windowBounds.height > 0 else {
        return delta
    }

    let currentX = originalPosition.x + currentOffset.width
    let currentY = originalPosition.y + currentOffset.height
    let baseVector = CGVector(dx: currentX - windowCenter.x, dy: currentY - windowCenter.y)
    let baseRadius = sqrt(baseVector.dx * baseVector.dx + baseVector.dy * baseVector.dy)
    guard baseRadius > 0.0001 else { return delta }

    let outward = CGVector(dx: baseVector.dx / baseRadius, dy: baseVector.dy / baseRadius)
    let deltaVector = CGVector(dx: delta.width, dy: delta.height)
    let radial = deltaVector.dx * outward.dx + deltaVector.dy * outward.dy
    let tangential = CGVector(
        dx: deltaVector.dx - radial * outward.dx,
        dy: deltaVector.dy - radial * outward.dy
    )

    var adjustedRadial = radial
    if radial > 0 {
        let maxRadius = maxRadiusAlong(direction: outward, fallbackRadius: baseRadius)
        let remaining = max(0, maxRadius - baseRadius)
        if remaining < edgeResistanceRange {
            let factor = max(0, remaining / edgeResistanceRange)
            adjustedRadial = radial * factor
        }
    }

    return CGSize(
        width: tangential.dx + adjustedRadial * outward.dx,
        height: tangential.dy + adjustedRadial * outward.dy
    )
}

func clampOffsetToBounds(_ offset: CGSize) -> CGSize {
    let safeBounds = windowBounds.insetBy(
        dx: cardWidth * 0.5 + edgeInset,
        dy: cardHeight * 0.5 + edgeInset
    )
    guard safeBounds.width > 0, safeBounds.height > 0 else { return offset }

    let centerX = originalPosition.x + offset.width
    let centerY = originalPosition.y + offset.height
    let clampedX = min(max(centerX, safeBounds.minX), safeBounds.maxX)
    let clampedY = min(max(centerY, safeBounds.minY), safeBounds.maxY)
    return CGSize(width: clampedX - originalPosition.x, height: clampedY - originalPosition.y)
}
#endif

let translations: [CGSize] = (0..<2048).map { i in
    let angle = Double(i % 628) / 100.0
    let radius = 0.5 + Double(i % 17) / 8.0
    return CGSize(width: cos(angle) * radius, height: sin(angle) * radius)
}

var offset = CGSize.zero
var checksum = 0.0
#if LEGACY
for i in 0..<500_000 {
    let translation = translations[i & 2047]
    let adjusted = applyEdgeResistance(to: translation, currentOffset: offset)
    offset = clampOffsetToBounds(CGSize(width: offset.width + adjusted.width, height: offset.height + adjusted.height))
    if i % 997 == 0 { offset = .zero }
    checksum += offset.width * 0.0000001 + offset.height * 0.00000001
}
#else
let geometry = DragGeometry(
    windowBounds: windowBounds,
    windowCenter: windowCenter,
    originalPosition: originalPosition,
    cardWidth: cardWidth,
    cardHeight: cardHeight
)
for i in 0..<500_000 {
    let translation = translations[i & 2047]
    let adjusted = geometry.applyEdgeResistance(to: translation, currentOffset: offset)
    offset = geometry.clampOffsetToBounds(CGSize(width: offset.width + adjusted.width, height: offset.height + adjusted.height))
    if i % 997 == 0 { offset = .zero }
    checksum += offset.width * 0.0000001 + offset.height * 0.00000001
}
#endif
print(String(format: "%.9f", checksum))
