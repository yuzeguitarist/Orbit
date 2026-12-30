//
//  DragState.swift
//  Orbit
//
//  Created by Claude on 1/8/26.
//

import SwiftUI

/// 卡片拖拽状态
enum CardDragState: Equatable {
    /// 默认状态
    case idle
    /// 拖拽中，带有偏移量
    case dragging(offset: CGSize)
    /// 卡片中心已进入放置范围
    case nearVortex(offset: CGSize)
    /// 在旋涡区域释放（保留最终偏移量，不弹回）
    case releasedInVortex(offset: CGSize)
    /// 正在执行消散动画（保留偏移量）
    case dissolving(offset: CGSize)

    /// 是否正在拖拽（包括接近旋涡状态）
    var isDragging: Bool {
        switch self {
        case .dragging, .nearVortex:
            return true
        default:
            return false
        }
    }

    /// 检查是否是 releasedInVortex 状态（忽略 offset 值）
    var isReleasedInVortex: Bool {
        if case .releasedInVortex = self { return true }
        return false
    }

    /// 检查是否是 dissolving 状态（忽略 offset 值）
    var isDissolving: Bool {
        if case .dissolving = self { return true }
        return false
    }

    /// 获取当前偏移量
    var offset: CGSize {
        switch self {
        case .dragging(let offset), .nearVortex(let offset),
             .releasedInVortex(let offset), .dissolving(let offset):
            return offset
        default:
            return .zero
        }
    }

    /// 高频拖拽会在一帧内产生大量 sub-pixel offset 更新。
    /// 对拖拽中的连续 offset 做轻量去抖，避免整圈 SwiftUI ForEach 被无意义刷新。
    nonisolated func isEquivalentForRendering(to other: CardDragState, movementThreshold: CGFloat = 0.5) -> Bool {
        switch (self, other) {
        case (.idle, .idle):
            return true
        case (.dragging(let lhs), .dragging(let rhs)),
             (.nearVortex(let lhs), .nearVortex(let rhs)):
            return abs(lhs.width - rhs.width) < movementThreshold
                && abs(lhs.height - rhs.height) < movementThreshold
        case (.releasedInVortex(let lhs), .releasedInVortex(let rhs)),
             (.dissolving(let lhs), .dissolving(let rhs)):
            // 释放和消散需要保留精确落点，不能按阈值吞掉。
            return lhs == rhs
        default:
            return false
        }
    }
}

/// Cards sweep under the pointer while a ring opens, so hovering selects nothing until they settle.
/// Remember the card the pointer ended up on, and use it only if the pointer actually travelled there.
struct OpeningHover {
    static let minimumTravel: CGFloat = 24

    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    private var origin: CGPoint = .zero
    private var index: Int?

    /// Starts over when a ring opens and when the keyboard selects a card while opening.
    mutating func reset() {
        origin = pointer()
        index = nil
    }

    /// Discards any pending opening-hover target once the ring is already open.
    mutating func clear() {
        index = nil
    }

    mutating func update(_ index: Int, isInside: Bool) {
        if isInside {
            self.index = index
        } else if self.index == index {
            self.index = nil
        }
    }

    /// Keeps the card until the pointer has travelled far enough. Near a screen edge the ring can open with a card
    /// already under the pointer, which then never enters it again.
    mutating func take() -> Int? {
        guard let index else { return nil }
        let location = pointer()
        guard hypot(location.x - origin.x, location.y - origin.y) >= Self.minimumTravel else { return nil }
        self.index = nil
        return index
    }
}

/// 文件拖拽状态
struct FileDragState: Equatable {
    static let idle = FileDragState(urls: [])

    let urls: [URL]
    var centerOperations: NSDragOperation = []

    var hasFiles: Bool { !urls.isEmpty }
}

/// AirDrop 指示器状态
enum AirDropIndicatorState: Equatable {
    /// 隐藏
    case hidden
    /// 显示 AirDrop 图标
    case airdrop
    /// 正在变形为旋涡
    case morphingToVortex
    /// 已变为旋涡
    case vortex
}

/// Keep both phases on the main run loop while AppKit is tracking a drag.
@MainActor
final class CenterDropTimer {
    private var timer: Timer?

    func start(_ update: @escaping @MainActor (AirDropIndicatorState) -> Void) {
        cancel()
        schedule(after: OrbitConfig.airDropToVortexDelay) { [weak self] in
            guard let self else { return }
            // Install the next phase first so update may cancel or restart the transition.
            self.schedule(after: 0.5) { update(.vortex) }
            update(.morphingToVortex)
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
    }

    private func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                action()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
