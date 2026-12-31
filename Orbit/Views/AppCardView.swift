//
//  AppCardView.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import Foundation
import SwiftUI

/// 弧顶梯形形状 - 严格同心圆扇形，保证平滑曲线
nonisolated struct ArcTrapezoidShape: Shape {
    /// 左右边倾斜角度（亦即扇形的张角的一半）
    let slantAngle: Double
    /// 圆角半径
    let cornerRadius: CGFloat = 12

    private final class PathKey: NSObject {
        let width: UInt64
        let height: UInt64
        let slantAngle: UInt64
        let cornerRadius: UInt64
        private let cachedHash: Int

        init(width: CGFloat, height: CGFloat, slantAngle: Double, cornerRadius: CGFloat) {
            self.width = Double(width).bitPattern
            self.height = Double(height).bitPattern
            self.slantAngle = slantAngle.bitPattern
            self.cornerRadius = Double(cornerRadius).bitPattern
            var hasher = Hasher()
            hasher.combine(self.width)
            hasher.combine(self.height)
            hasher.combine(self.slantAngle)
            hasher.combine(self.cornerRadius)
            self.cachedHash = hasher.finalize()
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? PathKey else { return false }
            return width == other.width && height == other.height
                && slantAngle == other.slantAngle && cornerRadius == other.cornerRadius
        }
    }

    private final class CachedPathBox: NSObject {
        let path: Path
        let isFallback: Bool
        init(_ path: Path, isFallback: Bool) {
            self.path = path
            self.isFallback = isFallback
        }
    }

    private nonisolated(unsafe) static let pathCache = NSCache<PathKey, CachedPathBox>()

    func path(in rect: CGRect) -> Path {
        let key = PathKey(width: rect.width, height: rect.height, slantAngle: slantAngle, cornerRadius: cornerRadius)
        if let hit = Self.pathCache.object(forKey: key) {
            return hit.isFallback ? Path(roundedRect: rect, cornerRadius: cornerRadius) : hit.path
        }
        if let built = Self.buildTrapezoidPath(width: rect.width, height: rect.height, slantAngle: slantAngle, cornerRadius: cornerRadius) {
            Self.pathCache.setObject(CachedPathBox(built, isFallback: false), forKey: key)
            return built
        }
        Self.pathCache.setObject(CachedPathBox(Path(), isFallback: true), forKey: key)
        return Path(roundedRect: rect, cornerRadius: cornerRadius)
    }

    private static func buildTrapezoidPath(width: CGFloat, height: CGFloat, slantAngle: Double, cornerRadius: CGFloat) -> Path? {
        let theta = slantAngle * .pi / 180
        let radiusToTopLine = (width / 2) / tan(theta)
        let center = CGPoint(x: width / 2, y: radiusToTopLine)
        let outerRadius = sqrt(pow(width / 2, 2) + pow(radiusToTopLine, 2))
        let innerRadius = radiusToTopLine - height

        if innerRadius < cornerRadius {
            return nil
        }

        let startAngleDeg = 270 - slantAngle
        let endAngleDeg = 270 + slantAngle

        func point(angleDeg: Double, radius: CGFloat) -> CGPoint {
            let angleRad = angleDeg * .pi / 180
            return CGPoint(
                x: center.x + radius * CGFloat(cos(angleRad)),
                y: center.y + radius * CGFloat(sin(angleRad))
            )
        }

        let r = cornerRadius
        let rOuterCenter = outerRadius - r
        let rInnerCenter = innerRadius + r

        let betaOuter = asin(r / rOuterCenter) * 180 / .pi
        let betaInner = asin(r / rInnerCenter) * 180 / .pi

        var path = Path()
        path.addArc(
            center: center,
            radius: outerRadius,
            startAngle: .degrees(startAngleDeg + betaOuter),
            endAngle: .degrees(endAngleDeg - betaOuter),
            clockwise: false
        )
        let trCenter = point(angleDeg: endAngleDeg - betaOuter, radius: rOuterCenter)
        path.addArc(
            center: trCenter,
            radius: r,
            startAngle: .degrees(endAngleDeg - betaOuter),
            endAngle: .degrees(endAngleDeg + 90),
            clockwise: false
        )
        let brCenter = point(angleDeg: endAngleDeg - betaInner, radius: rInnerCenter)
        path.addArc(
            center: brCenter,
            radius: r,
            startAngle: .degrees(endAngleDeg + 90),
            endAngle: .degrees(endAngleDeg - betaInner + 180),
            clockwise: false
        )
        path.addArc(
            center: center,
            radius: innerRadius,
            startAngle: .degrees(endAngleDeg - betaInner),
            endAngle: .degrees(startAngleDeg + betaInner),
            clockwise: true
        )
        let blCenter = point(angleDeg: startAngleDeg + betaInner, radius: rInnerCenter)
        path.addArc(
            center: blCenter,
            radius: r,
            startAngle: .degrees(startAngleDeg + betaInner + 180),
            endAngle: .degrees(startAngleDeg - 90),
            clockwise: false
        )
        let tlCenter = point(angleDeg: startAngleDeg + betaOuter, radius: rOuterCenter)
        path.addArc(
            center: tlCenter,
            radius: r,
            startAngle: .degrees(startAngleDeg - 90),
            endAngle: .degrees(startAngleDeg + betaOuter),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// 单个应用卡片 - 弧顶梯形
struct AppCardView: View {
    let app: AppInfo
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

    @Environment(\.colorScheme) private var colorScheme

    private var cardSize: CardSize { OrbitConfig.cardSize }
    private var contentRotation: Double {
        OrbitConfig.lockRingItemsUpright ? -(orbitAngle + rotation) : 0
    }
    private var usesLiquidGlass: Bool {
        guard OrbitConfig.cardMaterial == .liquidGlass else { return false }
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
            dropActivationRadius: OrbitConfig.vortexActivationRadius,
            usesLiquidGlass: usesLiquidGlass
        ) {
            VStack(spacing: 4) {
                Image(nsImage: app.icon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: cardSize.iconSize, height: cardSize.iconSize)
                    .rotationEffect(.degrees(contentRotation))

                if let letter = app.firstLetter {
                    Text(String(letter))
                        .font(.system(size: cardSize.letterFontSize, weight: .semibold))
                        .foregroundColor(OrbitConfig.cardMarkerColor(isDark: OrbitConfig.isDarkCard(in: colorScheme)))
                        .rotationEffect(.degrees(contentRotation))
                        .offset(y: OrbitConfig.lockRingItemsUpright ? cardSize.uprightLetterOffset : 0)
                }
            }
            .offset(x: cardSize.iconOffsetX + contentShift, y: cardSize.iconOffsetY)
            .animation(OrbitConfig.selectionAnimation, value: contentShift)
        }
    }
}

/// Ring-wide geometry shared by every card in a single layout pass.
struct RingMetrics: Equatable {
    let totalCount: Int
    let cardSize: CardSize
    let anglePerCard: Double
    let radius: CGFloat
    let halfWidth: CGFloat
    let enlargedHalfWidth: CGFloat
    let spacing: CGFloat

    private static let sin15 = CGFloat(sin(15.0 * .pi / 180.0))
    private static let sin14 = CGFloat(sin(14.0 * .pi / 180.0))
    private static let sin13 = CGFloat(sin(13.0 * .pi / 180.0))

    init(totalCount: Int, cardSize: CardSize = OrbitConfig.cardSize) {
        self.totalCount = totalCount
        self.cardSize = cardSize

        let angle: Double
        let sinHalf: CGFloat
        if totalCount <= 6 {
            angle = 30
            sinHalf = Self.sin15
        } else if totalCount <= 8 {
            angle = 28
            sinHalf = Self.sin14
        } else {
            angle = 26
            sinHalf = Self.sin13
        }
        self.anglePerCard = angle

        let totalArc = Double(max(totalCount - 1, 0)) * angle
        let baseRadius = cardSize.orbitRadius
        let thresholdArc: Double = 270
        let computedRadius = totalArc <= thresholdArc ? baseRadius : baseRadius * CGFloat(totalArc / thresholdArc)
        self.radius = computedRadius
        let half = cardSize.halfWidthAtCenter
        self.halfWidth = half
        self.enlargedHalfWidth = half * OrbitConfig.selectedCardScale
        self.spacing = 2 * computedRadius * sinHalf
    }

    /// The card in a direction from the center, however far away. The hole in the middle and the open part of the ring
    /// hold no card. Each card covers the one after it, so a slot ends where its own card does.
    func slot(right: CGFloat, up: CGFloat) -> Int? {
        let hole = radius - cardSize.cardHeight / 2 * OrbitConfig.selectedCardScale
        guard totalCount > 0, hypot(right, up) >= hole else { return nil }
        let halfCard = asin(halfWidth / radius) * 180 / .pi
        let clockwise = atan2(right, up) * 180 / .pi
        let fromFirstEdge = (clockwise + halfCard + 360).truncatingRemainder(dividingBy: 360)
        let slot = Int(max(0, ((fromFirstEdge - 2 * halfCard) / anglePerCard).rounded(.up)))
        return slot < totalCount ? slot : nil
    }
}

/// C形环布局 - 第一个在正上方，支持扇形展开动画（沿圆弧路径）
struct ArcLayout {
    let index: Int
    let totalCount: Int
    let selectedIndex: Int
    /// 动画进度 0-1，用于扇形展开
    let animationProgress: Double
    /// 半径（根据弧长动态调整，避免首尾重叠）
    let radius: CGFloat
    /// 当前轨道角度（卡片绕中心旋转的角度，用于 rotationEffect）
    /// 从 0（正上方）平滑过渡到最终位置
    let orbitAngle: Double
    /// 卡片自身的旋转角度
    /// 需要抵消外层 rotationEffect 带来的旋转，保持原来的扇形朝向
    let cardRotation: Double
    /// Z轴层级 - 像楼梯一样，后面的在上面
    let zIndex: Double
    /// 卡片中心到未被相邻卡片盖住部分的中心的距离，让内容落在看得见的区域
    let contentShift: CGFloat

    init(index: Int, totalCount: Int, selectedIndex: Int, animationProgress: Double) {
        self.init(
            index: index,
            metrics: RingMetrics(totalCount: totalCount),
            selectedIndex: selectedIndex,
            animationProgress: animationProgress
        )
    }

    init(index: Int, metrics: RingMetrics, selectedIndex: Int, animationProgress: Double) {
        self.index = index
        self.totalCount = metrics.totalCount
        self.selectedIndex = selectedIndex
        self.animationProgress = animationProgress
        self.radius = metrics.radius

        let finalOrbitAngle = metrics.totalCount > 1 ? metrics.anglePerCard * Double(index) : 0
        let orbit = finalOrbitAngle * animationProgress
        self.orbitAngle = orbit
        // 外层 rotationEffect(orbitAngle) 会让卡片旋转 orbitAngle 度
        // 原来的朝向是 orbitAngle * 0.96
        // 所以这里需要：-orbitAngle + orbitAngle * 0.96 = -orbitAngle * 0.04
        self.cardRotation = -orbit * 0.04

        if index == selectedIndex {
            self.zIndex = 1000
            self.contentShift = 0
        } else {
            // 让前面的卡片压住后面的卡片
            self.zIndex = Double(metrics.totalCount - index)
            let half = metrics.halfWidth
            let enlarged = metrics.enlargedHalfWidth
            let spacing = metrics.spacing
            // 前一张卡片盖住左侧，紧随其后的选中卡片盖住右侧
            let left = index == 0 ? -half : (index - 1 == selectedIndex ? enlarged : half) - spacing
            let right = index + 1 == selectedIndex ? spacing - enlarged : half
            let lower = max(-half, left)
            let upper = min(half, right)
            self.contentShift = (lower + upper) * 0.5
        }
    }

    /// 计算卡片在窗口中的实际位置
    /// - Parameter center: 窗口中心点
    /// - Returns: 卡片中心的实际位置
    func cardPosition(relativeTo center: CGPoint) -> CGPoint {
        // 卡片先放在正上方（offset y: -radius），然后绕中心旋转 orbitAngle 度
        // 旋转后的位置计算：
        // x = center.x + radius * sin(orbitAngle)
        // y = center.y - radius * cos(orbitAngle)
        let angleInRadians = orbitAngle * .pi / 180
        let x = center.x + radius * CGFloat(sin(angleInRadians))
        let y = center.y - radius * CGFloat(cos(angleInRadians))
        return CGPoint(x: x, y: y)
    }

    /// 根据应用数量计算需要的窗口大小
    static func windowSize(forAppCount count: Int) -> CGFloat {
        let metrics = RingMetrics(totalCount: count)
        // 窗口大小 = 半径 * 2 + 卡片高度 + 边距
        return (metrics.radius + metrics.cardSize.cardHeight) * 2 + 50
    }
}
