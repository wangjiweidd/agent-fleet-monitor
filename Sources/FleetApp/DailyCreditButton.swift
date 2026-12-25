import FleetCore
import SwiftUI

/// User-triggered free daily credits, separate from automatic quota polling.
struct DailyCreditButton: View {
    let provider: Provider
    @EnvironmentObject private var scheduler: RefreshScheduler
    @State private var receipt: String?
    @State private var hovered = false

    private var status: DailyCreditStatus? { scheduler.dailyCredits[provider] }
    private var loading: Bool { scheduler.claimingCredits.contains(provider) }
    private var disabled: Bool { loading || status?.state == .claimed || status?.state == .unavailable }
    private var title: String {
        if loading { return "领取中…" }
        switch status?.state {
        case .claimed: return "已领取"
        case .unavailable: return "暂不可领"
        case .error: return "重试领取"
        default: return "领取今日积分"
        }
    }
    var body: some View {
        Button {
            Task {
                let result = await scheduler.claimDailyCredit(for: provider)
                receipt = result.note ?? (result.state == .claimed ? "今日积分已领取" : "当前暂不可领取")
            }
        } label: {
            HStack(spacing: 4) {
                if loading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: status?.state == .claimed ? "checkmark" : "gift")
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: 30)
            .padding(.horizontal, 8)
            .foregroundStyle(disabled && !loading ? FleetTheme.muted : FleetTheme.onTint)
            .background(disabled && !loading ? FleetTheme.text.opacity(0.055) : FleetTheme.providerTint(provider).opacity(hovered ? 0.88 : 1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(DailyCreditButtonStyle())
        .disabled(disabled)
        .onHover { hovered = $0 }
        .help(status?.note ?? "点击后先核对领取状态，再领取免费积分")
        .accessibilityLabel("\(provider.displayName)，\(title)")
        .alert("积分领取", isPresented: Binding(get: { receipt != nil }, set: { if !$0 { receipt = nil } })) {
            Button("好", role: .cancel) { receipt = nil }
        } message: { Text(receipt ?? "") }
    }
}

/// State colors already communicate availability; avoid an additional native opacity reduction.
private struct DailyCreditButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.75 : 1)
    }
}
