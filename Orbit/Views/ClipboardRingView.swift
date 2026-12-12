//
//  ClipboardRingView.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import SwiftUI

struct ClipboardRingView: View {
    @ObservedObject var viewModel: ClipboardRingViewModel
    let onCommit: () -> Void
    private static let dragCoordinateSpaceName = "ClipboardRingDragSpace"

    var body: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let displayItems = Array(viewModel.items.prefix(ClipboardRingViewModel.maxVisibleCards))
            let displayCount = displayItems.count
            let cardsLayer = Group {
                ForEach(Array(displayItems.enumerated()), id: \.element.uniqueId) { index, item in
                    let progress = viewModel.getCardAnimationProgress(index: index)
                    let layout = ArcLayout(
                        index: index,
                        totalCount: displayCount,
                        selectedIndex: viewModel.selectedIndex,
                        animationProgress: progress
                    )
                    let cardPosition = layout.cardPosition(relativeTo: center)
                    let dragState = viewModel.getCardDragState(itemId: item.uniqueId)
                    let choose: () -> Void = {
                        guard viewModel.getCardDragState(itemId: item.uniqueId) == .idle,
                              viewModel.items.indices.contains(index), viewModel.items[index].uniqueId == item.uniqueId else { return }
                        guard viewModel.selectByIndex(index) else { return }
                        onCommit()
                    }

                    ClipboardCardView(
                        item: item,
                        index: index,
                        isSelected: index == viewModel.selectedIndex,
                        animationProgress: progress,
                        rotation: layout.cardRotation,
                        dragState: Binding(
                            get: { viewModel.getCardDragState(itemId: item.uniqueId) },
                            set: { viewModel.updateCardDragState(itemId: item.uniqueId, state: $0) }
                        ),
                        dissolveProgress: viewModel.getCardDissolveProgress(itemId: item.uniqueId),
                        originalPosition: cardPosition,
                        windowCenter: center,
                        windowBounds: CGRect(origin: .zero, size: geometry.size),
                        dragCoordinateSpaceName: Self.dragCoordinateSpaceName,
                        vortexActive: viewModel.airDropIndicatorState == .vortex
                    )
                    .offset(y: -layout.radius)
                    .rotationEffect(.degrees(layout.orbitAngle))
                    .offset(dragState.offset)
                    .zIndex(dragState == .idle ? layout.zIndex : 1500)
                    .onTapGesture(perform: choose)
                    .onHover { isHovering in
                        guard isHovering, viewModel.isFullyExpanded, viewModel.selectedIndex != index,
                              viewModel.getCardDragState(itemId: item.uniqueId) == .idle else { return }
                        viewModel.hoverByIndex(index)
                        if viewModel.selectedIndex == index { playHoverFeedback() }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, choose)
                    .accessibilityAddTraits(index == viewModel.selectedIndex ? .isSelected : [])
                }
            }

            ZStack {
                if viewModel.airDropIndicatorState != .hidden {
                    AirDropIndicatorView(state: viewModel.airDropIndicatorState, collapse: viewModel.dropProgress)
                        .position(center)
                        .zIndex(viewModel.airDropIndicatorState == .airdrop ? 2000 : 1200)
                    if viewModel.airDropIndicatorState == .vortex, !viewModel.isDeletingDrop {
                        VortexPrompt(action: "ring.drop_delete")
                            .onAppear { viewModel.deletePromptShown = true }
                            .position(center)
                            .zIndex(2000)
                    }
                }

                cardsLayer

                if shouldShowStatus {
                    emptyStateView
                        .position(center)
                        .allowsHitTesting(false)
                        .zIndex(2002)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .position(center)
            .coordinateSpace(name: Self.dragCoordinateSpaceName)
        }
    }

    // MARK: - Empty State

    private var shouldShowStatus: Bool {
        if case .failed = viewModel.loadState { return true }
        return viewModel.items.isEmpty
    }

    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 8) {
            if viewModel.loadState == .loading {
                ProgressView()
                Text("clipboard.deck.connecting")
            } else if viewModel.loadState == .empty {
                Text("clipboard.deck.empty")
            } else if case .failed(let message) = viewModel.loadState {
                Text(message)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.primary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .ringCenterGlass()
        .frame(maxWidth: OrbitConfig.cardSize == .small ? 154 : 192)
    }
}
