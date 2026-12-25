import AppKit
import SwiftUI

/// The native backdrop blurs windows behind the panel; tints leave that material visible.
struct FleetGlassPanel: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var dark: Bool { scheme == .dark }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack {
            if reduceTransparency {
                FleetTheme.background
            } else {
                FleetBackdrop().allowsHitTesting(false)
                FleetTheme.background.opacity(dark ? 0.34 : 0.22)
                GeometryReader { geometry in
                    RadialGradient(colors: [.cyan.opacity(dark ? 0.20 : 0.18), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: geometry.size.width * 0.75)
                    RadialGradient(colors: [.purple.opacity(dark ? 0.16 : 0.13), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: geometry.size.width * 0.65)
                    RadialGradient(colors: [.mint.opacity(dark ? 0.13 : 0.14), .clear],
                                   center: .bottomTrailing, startRadius: 0, endRadius: geometry.size.width * 0.70)
                    RadialGradient(colors: [.orange.opacity(0.06), .clear],
                                   center: .bottomLeading, startRadius: 0, endRadius: geometry.size.width * 0.40)
                }
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.30 : 0.78),
                .white.opacity(0.08), .white.opacity(dark ? 0.24 : 0.75)],
                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }
}

private struct FleetBackdrop: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = FleetBackdropView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    }
}

/// A native background must never become the mouse-event target for transparent controls above it.
private final class FleetBackdropView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Bright frosted panes retain a clear reading surface and each App's distinct color.
struct FleetQuotaSurface: View {
    var tint: Color = FleetTheme.surfaceAccent
    var radius: CGFloat = 12
    /// A semantic state color drawn as a thin border so an abnormal card stands out in the grid.
    var attention: Color? = nil
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if reduceTransparency {
                shape.fill(FleetTheme.card)
            } else {
                shape.fill(.regularMaterial)
                shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.12 : 0.62),
                    .white.opacity(dark ? 0.04 : 0.24)], startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.fill(LinearGradient(colors: [tint.opacity(dark ? 0.40 : 0.46), tint.opacity(dark ? 0.18 : 0.20)],
                    startPoint: .topTrailing, endPoint: .bottomLeading))
                shape.fill(RadialGradient(colors: [.white.opacity(dark ? 0.15 : 0.40), .clear],
                                          center: .topLeading, startRadius: 0, endRadius: 220))
                shape.fill(LinearGradient(colors: [.clear, .black.opacity(dark ? 0.04 : 0.015)],
                                          startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay {
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.32 : 0.70),
                .white.opacity(dark ? 0.06 : 0.24), tint.opacity(dark ? 0.20 : 0.24)],
                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
            if let attention {
                shape.strokeBorder(attention.opacity(dark ? 0.85 : 0.7), lineWidth: 1.6)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct FleetGlassCard: View {
    var body: some View { FleetQuotaSurface(radius: 14) }
}

/// A thicker glass meter retains the numeric value as the sole quota label.
struct FleetGlassMeter: View {
    let remaining: Double
    let tint: Color
    var historical: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(scheme == .dark ? Color.white.opacity(0.10) : Color.blue.opacity(0.085))
                if remaining > 0 {
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(historical ? 0.7 : 0.82), tint],
                                             startPoint: .leading, endPoint: .trailing))
                        .overlay(alignment: .top) {
                            if !reduceTransparency {
                                Capsule().fill(.white.opacity(0.42)).frame(height: 2).padding(.horizontal, 3).padding(.top, 1)
                            }
                        }
                        .frame(width: max(4, geometry.size.width * min(100, max(0, remaining)) / 100))
                }
            }
            .overlay { Capsule().strokeBorder(.white.opacity(scheme == .dark ? 0.13 : 0.65), lineWidth: 0.5) }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
