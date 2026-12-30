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

    private static let airDropImage: NSImage? = NSSharingService(named: .sendViaAirDrop)?.image

    /// SF Symbols has no AirDrop symbol. The system's sharing service provides the real icon.
    @ViewBuilder
    private var airDropIcon: some View {
        if let image = Self.airDropImage {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
        } else {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 36))
        }
    }

    var body: some View {
        ZStack {
            if state == .airdrop {
                VStack(spacing: 10) {
                    airDropIcon
                        .frame(width: 52, height: 52)
                        // Symbol effects draw through Metal and add about 110 MB to the peak footprint.
                        .phaseAnimator(reduceMotion ? [1] : [1, 0.45]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.8) }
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
