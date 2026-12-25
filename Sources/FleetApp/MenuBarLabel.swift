import AppKit
import FleetCore
import SwiftUI

/// A stable brand entry, rotating current quotas, and explicit failures with no historical numbers.
struct MenuBarLabel: View {
    @EnvironmentObject private var scheduler: RefreshScheduler
    @EnvironmentObject private var settings: AppSettings
    @State private var rotationIndex = 0
    private let rotationInterval: TimeInterval = 3
    var onSummaryChange: (String) -> Void = { _ in }

    private var presentation: MenuBarPresentation {
        MenuBarPresentation(snapshots: scheduler.snapshots, warnBelow: settings.remainingWarnThreshold)
    }

    var body: some View {
        MenuBarContents(item: settings.showMiniText ? currentItem : nil,
                        hasIssue: presentation.hasIssue,
                        amountWidth: settings.showMiniText ? amountWidth : nil)
        .onChange(of: presentation.tooltip, initial: true) { _, summary in onSummaryChange(summary) }
        .onReceive(
            Timer.publish(every: rotationInterval, on: .main, in: .common).autoconnect()
        ) { _ in
            let count = presentation.rotationItems.count
            guard count > 1 else { return }
            rotationIndex = (rotationIndex + 1) % count
        }
    }

    /// 当前轮播到的 App；数据变化时把下标钳在范围内
    private var currentItem: MenuBarPresentation.Item? {
        let items = presentation.rotationItems
        guard !items.isEmpty else { return nil }
        return items[rotationIndex % items.count]
    }

    /// Keep neighboring menu-bar items still while the selected agent rotates.
    private var amountWidth: CGFloat? {
        presentation.rotationItems.map {
            ceil(($0.text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)]).width) + 2
        }.max()
    }
}

struct MenuBarContents: View {
    let item: MenuBarPresentation.Item?
    let hasIssue: Bool
    var amountWidth: CGFloat? = nil

    private var valueColor: Color {
        switch item?.state {
        case .exhausted: return .red
        case .low, .issue: return .orange
        default: return Color(nsColor: .labelColor)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            FleetMark().fill(Color(nsColor: .labelColor)).frame(width: 16, height: 16)
                .accessibilityLabel("Agent Fleet")
            if hasIssue {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
                    .accessibilityLabel("有 Agent 需要处理")
            }
            if let item {
                ProviderLogo(provider: item.provider, size: 14)
                Text(item.text).font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(valueColor)
                    .frame(width: amountWidth, alignment: .leading)
                    .accessibilityLabel("\(item.provider.displayName)，\(item.detail)")
            }
        }
    }
}
