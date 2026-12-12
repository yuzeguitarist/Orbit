//
//  AirDropIndicatorView.swift
//  Orbit
//
//  Created by Claude on 1/8/26.
//

import SwiftUI

/// AirDrop 指示器视图
/// 显示系统 AirDrop 图标，支持脉冲动画和渐变到旋涡的过渡
struct AirDropIndicatorView: View {
    let state: AirDropIndicatorState
    var collapse: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if state == .airdrop {
                VStack(spacing: 10) {
                    Image(systemName: "airdrop")
                        .font(.system(size: 48, weight: .regular))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                        .frame(width: 92, height: 92)
                        .ringCenterGlass(in: Circle())
                    Text("ring.drop_share")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .ringCenterGlass()
                }
                .transition(.opacity)
            } else if state == .morphingToVortex || state == .vortex {
                VortexView(proximity: 1, collapse: collapse)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: state == .airdrop)
        .allowsHitTesting(false)
    }
}

#Preview {
    struct PreviewWrapper: View {
        @State private var state: AirDropIndicatorState = .hidden

        var body: some View {
            VStack(spacing: 20) {
                ZStack {
                    Color.black.opacity(0.8)
                    AirDropIndicatorView(state: state)
                }
                .frame(width: 250, height: 250)

                HStack {
                    Button("Hidden") { state = .hidden }
                    Button("AirDrop") { state = .airdrop }
                    Button("Morphing") { state = .morphingToVortex }
                    Button("Vortex") { state = .vortex }
                }
            }
            .padding()
        }
    }

    return PreviewWrapper()
}
