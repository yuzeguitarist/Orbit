//
//  OrbitRingView.swift
//  Orbit
//
//  Created by Yuze Pan on 1/7/26.
//

import SwiftUI

/// C形环布局 - 卡片像旋转楼梯层叠
struct OrbitRingView: View {
    @ObservedObject var viewModel: OrbitViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let onCommit: () -> Void
    private static let dragCoordinateSpaceName = "OrbitRingDragSpace"

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let displayApps = viewModel.visibleApps
            let displayCount = displayApps.count
            let cardsLayer = Group {
                ForEach(Array(displayApps.enumerated()), id: \.element.processIdentifier) { index, app in
                    let appIndex = displayApps.startIndex + index
                    let pid = app.processIdentifier
                    let selected = appIndex == viewModel.selectedIndex
                    let progress = viewModel.getCardAnimationProgress(index: index)

                    // 将动画进度传入 ArcLayout，实现扇形展开
                    let layout = ArcLayout(
                        index: index,
                        totalCount: displayCount,
                        selectedIndex: viewModel.selectedIndex - displayApps.startIndex,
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
                        dragState: Binding(
                            get: { viewModel.getCardDragState(pid: pid) },
                            set: { viewModel.updateCardDragState(pid: pid, state: $0) }
                        ),
                        dissolveProgress: viewModel.getCardDissolveProgress(pid: pid),
                        originalPosition: cardPosition,
                        windowCenter: center,
                        windowBounds: CGRect(origin: .zero, size: geometry.size),
                        dragCoordinateSpaceName: Self.dragCoordinateSpaceName
                    )
                    .offset(y: -layout.radius) // 卡片放在正上方，距离中心 radius
                    .rotationEffect(.degrees(layout.orbitAngle)) // 绕中心旋转到目标位置
                    .offset(dragState.offset)
                    .zIndex(dragState == .idle ? layout.zIndex : 1500)
                    .onTapGesture(perform: choose)
                    .onHover { isHovering in
                        // 只有在非拖拽状态下才响应悬停
                        guard isHovering, viewModel.isFullyExpanded, viewModel.selectedIndex != appIndex else { return }
                        viewModel.hoverByIndex(appIndex)
                        if viewModel.selectedIndex == appIndex { playHoverFeedback() }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, choose)
                    .accessibilityLabel(displayApps.contains { $0.name == app.name && $0.processIdentifier != pid }
                                        ? "\(app.name) (\(pid))" : app.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("orbit.app.\(app.id)")
                }
            }

            ZStack {
                // 卡片在旋涡上方卷入，操作提示保持在最前。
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

                // AirDrop 指示器（文件拖拽时显示）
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

                cardsLayer

                // 中心应用名称（仅当无拖拽且无文件拖拽时显示）
                if viewModel.isFullyExpanded,
                   !viewModel.isVortexVisible,
                   viewModel.airDropIndicatorState == .hidden
                {
                    centerLabel
                        .zIndex(2000)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .position(center)
            .coordinateSpace(name: Self.dragCoordinateSpaceName)
        }
    }

    @ViewBuilder
    private var centerLabel: some View {
        if viewModel.selectedApp != nil || viewModel.pageCount > 1 || viewModel.apps.isEmpty {
            VStack(spacing: 5) {
                if let app = viewModel.selectedApp {
                    Text(app.name)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("orbit.selectedAppName")
                } else if viewModel.apps.isEmpty {
                    Text("ring.no_apps")
                    Text("settings.trigger.shift_toggle_hint")
                        .font(.caption)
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
                    .font(.system(size: 12, weight: .medium))
                    .buttonStyle(.plain)
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .ringCenterGlass()
            .frame(maxWidth: OrbitConfig.cardSize == .small ? 134 : 162)
            .transition(.opacity)
        }
    }
}
