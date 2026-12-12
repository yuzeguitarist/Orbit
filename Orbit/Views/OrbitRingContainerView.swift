//
//  OrbitRingContainerView.swift
//  Orbit
//
//  Created by Yuze Pan on 1/10/26.
//

import SwiftUI

struct OrbitRingContainerView: View {
    @ObservedObject var coordinator: OrbitRingCoordinator
    let onCommit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onCancel)
            switch coordinator.mode {
            case .apps:
                OrbitRingView(viewModel: coordinator.appViewModel, onCommit: onCommit)
            case .clipboard:
                ClipboardRingView(viewModel: coordinator.clipboardViewModel, onCommit: onCommit)
            }
        }
    }
}

extension View {
    @ViewBuilder
    func ringCenterGlass(in shape: some Shape = RoundedRectangle(cornerRadius: 16, style: .continuous)) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

func playHoverFeedback() {
    guard OrbitConfig.defaults.bool(forKey: OrbitConfig.DefaultsKey.hoverFeedback) else { return }
    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
}
