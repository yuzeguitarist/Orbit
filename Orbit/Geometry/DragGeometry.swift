import CoreGraphics

/// Value-type geometry for high-frequency card dragging.
/// Keeps invariant bounds precomputed and avoids temporary collections on the pointer path.
nonisolated struct DragGeometry: Equatable, Sendable {
    let windowBounds: CGRect
    let windowCenter: CGPoint
    let originalPosition: CGPoint
    let cardWidth: CGFloat
    let cardHeight: CGFloat
    let edgeInset: CGFloat
    let edgeResistanceRange: CGFloat
    let safeBounds: CGRect

    init(windowBounds: CGRect, windowCenter: CGPoint, originalPosition: CGPoint, cardWidth: CGFloat, cardHeight: CGFloat) {
        self.windowBounds = windowBounds
        self.windowCenter = windowCenter
        self.originalPosition = originalPosition
        self.cardWidth = cardWidth
        self.cardHeight = cardHeight
        edgeInset = max(35, cardWidth * 0.25)
        edgeResistanceRange = max(120, cardWidth)
        safeBounds = windowBounds.insetBy(
            dx: cardWidth * 0.5 + edgeInset,
            dy: cardHeight * 0.5 + edgeInset
        )
    }

    func distanceToCenter(with offset: CGSize) -> CGFloat {
        let currentX = originalPosition.x + offset.width
        let currentY = originalPosition.y + offset.height
        let dx = currentX - windowCenter.x
        let dy = currentY - windowCenter.y
        return sqrt(dx * dx + dy * dy)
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

    private func maxRadiusAlong(direction: CGVector, fallbackRadius: CGFloat) -> CGFloat {
        guard safeBounds.width > 0, safeBounds.height > 0 else { return fallbackRadius }

        var result = fallbackRadius
        var found = false
        func consider(_ candidate: CGFloat) {
            guard candidate > 0, !found || candidate < result else { return }
            result = candidate
            found = true
        }

        if abs(direction.dx) > 0.0001 {
            consider((safeBounds.minX - windowCenter.x) / direction.dx)
            consider((safeBounds.maxX - windowCenter.x) / direction.dx)
        }
        if abs(direction.dy) > 0.0001 {
            consider((safeBounds.minY - windowCenter.y) / direction.dy)
            consider((safeBounds.maxY - windowCenter.y) / direction.dy)
        }
        return result
    }

    func clampOffsetToBounds(_ offset: CGSize) -> CGSize {
        guard safeBounds.width > 0, safeBounds.height > 0 else { return offset }

        let centerX = originalPosition.x + offset.width
        let centerY = originalPosition.y + offset.height
        let clampedX = min(max(centerX, safeBounds.minX), safeBounds.maxX)
        let clampedY = min(max(centerY, safeBounds.minY), safeBounds.maxY)
        return CGSize(width: clampedX - originalPosition.x, height: clampedY - originalPosition.y)
    }
}
