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
                        thumbnail: viewModel.thumbnails[item.uniqueId],
                        index: index,
                        isSelected: index == viewModel.selectedIndex,
                        animationProgress: progress,
                        rotation: layout.cardRotation,
                        orbitAngle: layout.orbitAngle,
                        contentShift: layout.contentShift,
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
                    .onHover { viewModel.hover(index, isInside: $0) }
                    .onContinuousHover { if case .active = $0 { viewModel.pointerMoved() } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.spokenDescription)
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

                if showsStatus {
                    DeckStatusView(state: viewModel.loadState) { viewModel.recover() }
                        .position(center)
                        .zIndex(2002)
                        // A quick answer from Deck should not flash the connecting state.
                        .transition(.opacity.animation(.easeOut(duration: 0.2).delay(viewModel.loadState == .loading ? 0.15 : 0)))
                } else if let item = viewModel.selectedItem, viewModel.isExpanding || viewModel.isFullyExpanded,
                          viewModel.cardDragStates.isEmpty {
                    ClipboardPreviewView(item: item, thumbnail: viewModel.thumbnails[item.uniqueId])
                        .position(center)
                        .zIndex(2000)
                        .transition(.opacity.animation(.easeOut(duration: 0.12)))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .position(center)
            .coordinateSpace(name: Self.dragCoordinateSpaceName)
        }
    }

    private var showsStatus: Bool {
        if case .failed = viewModel.loadState { return true }
        return viewModel.items.isEmpty
    }
}
