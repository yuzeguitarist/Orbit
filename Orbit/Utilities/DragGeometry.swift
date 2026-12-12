import CoreGraphics

nonisolated enum DragGeometry {
    static func maxRadiusAlong(
        direction: CGVector,
        windowCenter: CGPoint,
        safeBounds: CGRect,
        fallbackRadius: CGFloat
    ) -> CGFloat {
        guard safeBounds.width > 0, safeBounds.height > 0 else { return fallbackRadius }

        var result = CGFloat.zero
        var foundPositive = false
        func include(_ candidate: CGFloat) {
            guard candidate > 0, !foundPositive || candidate < result else { return }
            result = candidate
            foundPositive = true
        }

        if abs(direction.dx) > 0.0001 {
            include((safeBounds.minX - windowCenter.x) / direction.dx)
            include((safeBounds.maxX - windowCenter.x) / direction.dx)
        }
        if abs(direction.dy) > 0.0001 {
            include((safeBounds.minY - windowCenter.y) / direction.dy)
            include((safeBounds.maxY - windowCenter.y) / direction.dy)
        }

        return foundPositive ? result : fallbackRadius
    }
}
