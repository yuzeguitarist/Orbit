//
//  OrbitRingView.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import SwiftUI

/// C形环布局 - 卡片像旋转楼梯层叠
struct OrbitRingView: View {
    let viewModel: OrbitViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onCommit: () -> Void
    private static let dragCoordinateSpaceName = "OrbitRingDragSpace"

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)

            ZStack {
                // 卡片在旋涡上方卷入，操作提示保持在最前。
                OrbitVortexOverlay(viewModel: viewModel, center: center, reduceMotion: reduceMotion)

                // AirDrop 指示器（文件拖拽时显示）
                OrbitAirDropOverlay(viewModel: viewModel, center: center)

                OrbitCardsLayer(
                    viewModel: viewModel,
                    center: center,
                    windowBounds: CGRect(origin: .zero, size: geometry.size),
                    dragCoordinateSpaceName: Self.dragCoordinateSpaceName,
                    onCommit: onCommit
                )

                // 中心应用名称（仅当无拖拽且无文件拖拽时显示）
                OrbitCenterLabelLayer(viewModel: viewModel)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .position(center)
            .coordinateSpace(name: Self.dragCoordinateSpaceName)
        }
    }
}

private struct OrbitVortexOverlay: View {
    let viewModel: OrbitViewModel
    let center: CGPoint
    let reduceMotion: Bool

    var body: some View {
        if viewModel.isVortexVisible {
            VortexView(proximity: viewModel.vortexProximity, collapse: viewModel.cardDissolveProgress.values.first ?? 0)
                .position(center)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                .zIndex(1200)
            if case .nearVortex = viewModel.cardDragStates.values.first {
                VortexPrompt(action: "ring.drop_quit")
                    .position(center)
                    .zIndex(2000)
            }
        }
    }
}

private struct OrbitAirDropOverlay: View {
    let viewModel: OrbitViewModel
    let center: CGPoint

    var body: some View {
        if viewModel.airDropIndicatorState != .hidden {
            AirDropIndicatorView(state: viewModel.airDropIndicatorState)
                .position(center)
                .zIndex(2001)
            if viewModel.airDropIndicatorState == .vortex {
                VortexPrompt(action: "ring.drop_trash")
                    .onAppear { viewModel.trashPromptShown = true }
                    .position(center)
                    .zIndex(2002)
            }
        }
    }
}

private struct OrbitCardsLayer: View {
    let viewModel: OrbitViewModel
    let center: CGPoint
    let windowBounds: CGRect
    let dragCoordinateSpaceName: String
    let onCommit: () -> Void

    var body: some View {
        let displayApps = viewModel.visibleApps
        let displayCount = displayApps.count
        let metrics = RingMetrics(totalCount: displayCount)
        let selectedSlot = viewModel.selectedIndex - displayApps.startIndex
        let duplicateNames = Self.duplicateNames(in: displayApps)

        ForEach(Array(displayApps.enumerated()), id: \.element.processIdentifier) { index, app in
            let appIndex = displayApps.startIndex + index
            let pid = app.processIdentifier
            let selected = index == selectedSlot
            let progress = viewModel.getCardAnimationProgress(index: index)

            // 将动画进度传入 ArcLayout，实现扇形展开
            let layout = ArcLayout(
                index: index,
                metrics: metrics,
                selectedIndex: selectedSlot,
                animationProgress: progress
            )

            // 计算卡片的原始位置（用于拖拽距离计算）
            let cardPosition = layout.cardPosition(relativeTo: center)
            let dragState = viewModel.getCardDragState(pid: pid)
            let choose: () -> Void = {
                // 只有在非拖拽状态下才响应点击
                guard !viewModel.isVortexVisible, viewModel.visibleApps.indices.contains(appIndex),
                      viewModel.apps[appIndex] == app else { return }
                viewModel.selectByIndex(appIndex)
                onCommit()
            }

            // 使用旋转方式实现圆弧路径动画
            // 卡片先放到正上方（offset），然后绕中心旋转到目标角度
            AppCardView(
                app: app,
                index: index,
                isSelected: selected,
                animationProgress: progress,
                rotation: layout.cardRotation,
                orbitAngle: layout.orbitAngle,
                contentShift: layout.contentShift,
                dragState: Binding(
                    get: { viewModel.getCardDragState(pid: pid) },
                    set: { viewModel.updateCardDragState(pid: pid, state: $0) }
                ),
                dissolveProgress: viewModel.getCardDissolveProgress(pid: pid),
                originalPosition: cardPosition,
                windowCenter: center,
                windowBounds: windowBounds,
                dragCoordinateSpaceName: dragCoordinateSpaceName
            )
            .offset(y: -layout.radius) // 卡片放在正上方，距离中心 radius
            .rotationEffect(.degrees(layout.orbitAngle)) // 绕中心旋转到目标位置
            .offset(dragState.offset)
            .zIndex(dragState == .idle ? layout.zIndex : 1500)
            .onTapGesture(perform: choose)
            .onHover { viewModel.hover(appIndex, isInside: $0) }
            .onContinuousHover { if case .active = $0 { viewModel.pointerMoved() } }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, choose)
            .accessibilityLabel(duplicateNames.contains(app.name) ? "\(app.name) (\(pid))" : app.name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("orbit.app.\(app.id)")
        }
    }

    private static func duplicateNames(in apps: ArraySlice<AppInfo>) -> Set<String> {
        var seen = Set<String>()
        var duplicates = Set<String>()
        for app in apps {
            if !seen.insert(app.name).inserted {
                duplicates.insert(app.name)
            }
        }
        return duplicates
    }
}

private struct OrbitCenterLabelLayer: View {
    let viewModel: OrbitViewModel

    var body: some View {
        if viewModel.isExpanding || viewModel.isFullyExpanded,
           !viewModel.isVortexVisible,
           viewModel.airDropIndicatorState == .hidden
        {
            centerLabel
                .zIndex(2000)
        }
    }

    @ViewBuilder
    private var centerLabel: some View {
        let cardSize = OrbitConfig.cardSize
        let fontSize = cardSize.previewFontSize + 0.5
        if viewModel.selectedApp != nil || viewModel.pageCount > 1 || viewModel.apps.isEmpty {
            VStack(spacing: 5) {
                if let app = viewModel.selectedApp {
                    Text(app.name)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("orbit.selectedAppName")
                } else if viewModel.apps.isEmpty {
                    Text("ring.no_apps")
                    Text("ring.open_clipboard")
                        .font(.system(size: fontSize - 2))
                        .foregroundStyle(.secondary)
                }
                if viewModel.pageCount > 1 {
                    HStack(spacing: 10) {
                        Button { viewModel.changePage(by: -1) } label: {
                            Image(systemName: "chevron.left").frame(width: 20, height: 20)
                        }
                        .accessibilityLabel("ring.previous_page")
                        Text(verbatim: "\(viewModel.pageIndex + 1) / \(viewModel.pageCount)")
                            .monospacedDigit()
                        Button { viewModel.changePage(by: 1) } label: {
                            Image(systemName: "chevron.right").frame(width: 20, height: 20)
                        }
                        .accessibilityLabel("ring.next_page")
                    }
                    .font(.system(size: fontSize - 1, weight: .medium))
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .ringCenterGlass()
            .frame(maxWidth: cardSize.innerRadius * 1.55)
            .transition(.opacity.animation(.easeOut(duration: 0.12)))
        }
    }
}
