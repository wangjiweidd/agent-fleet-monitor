import AppKit
import FleetCore
import SwiftUI

/// Content determines card width and density; quotas and daily actions stay visible.
struct QuotaCardView: View {
    let provider: Provider
    let snapshot: ProviderQuotaSnapshot?
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var scheme

    private var historical: Bool { snapshot?.status != .ok }
    /// Low/exhausted quota or a failed reading, surfaced as a semantic card border.
    /// Judge only the windows this card actually displays, so a warning always has a visible cause.
    private var attentionTint: Color? {
        if historical { return FleetTheme.warning }
        if isCredit { return credit == "0" ? FleetTheme.critical : nil }
        let observed = provider == .antigravity && !quotaGroups.isEmpty
            ? quotaGroups.flatMap { $0.windows }
            : windows
        for window in observed {
            guard let remaining = FleetTheme.remaining(window) else { continue }
            if remaining <= settings.remainingWarnThreshold { return FleetTheme.critical }
            if remaining <= settings.remainingWarnThreshold + 15 { return FleetTheme.warning }
        }
        return nil
    }
    private var isCredit: Bool { provider == .workBuddy || provider == .qwenWork }
    private var isWeekly: Bool { provider == .muse || provider == .grokBot }
    private var isMultiQuota: Bool { [.codex, .gemini, .antigravity].contains(provider) }
    private var windows: [QuotaWindow] {
        (snapshot?.windows ?? []).filter { $0.name != "额外额度" && $0.name != "积分" && (provider != .antigravity || isVisibleAntigravityModel($0.name)) }
    }
    private var credit: String? { snapshot?.windows.first { $0.name == "积分" }?.remainingAmountText }
    private var quotaGroups: [QuotaGroup] { provider == .antigravity ? snapshot?.quotaGroups ?? [] : [] }

    private func isVisibleAntigravityModel(_ name: String) -> Bool {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !normalized.hasPrefix("orchestrator ") && !["gemini 4 argon", "gemini 3.8 flash", "gpt-oss 120b"].contains(normalized)
    }

    private func antigravityModelNames(_ group: QuotaGroup) -> [String] {
        let aliases: [(full: String, short: String)] = [
            ("gemini 4 carbon", "Carbon"),
            ("gemini 4 neon", "Neon"),
            ("gemini 4 hydrogen", "Hydrogen"),
            ("claude opus 5.5", "Opus 5.5"),
            ("claude sonnet 5.5", "Sonnet 5.5")
        ]
        return (group.modelNames ?? []).filter(isVisibleAntigravityModel).map { name in
            let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return aliases.first { $0.full == normalized }?.short ?? name
        }.sorted { lhs, rhs in
            let left = aliases.firstIndex { $0.short == lhs } ?? aliases.count
            let right = aliases.firstIndex { $0.short == rhs } ?? aliases.count
            return left < right
        }.map { name in
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let prefix = ["gemini ", "claude "].first(where: { trimmed.lowercased().hasPrefix($0) }) else { return name }
            return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            Group {
                if isCredit {
                    QuotaValueLine {
                        Text(credit ?? "—")
                            .font(.system(size: 30, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(historical ? FleetTheme.muted : credit == "0" ? FleetTheme.critical : FleetTheme.providerTint(provider))
                            .lineLimit(1).minimumScaleFactor(0.65)
                        Text("剩余积分").font(.system(size: 12, weight: .medium)).foregroundStyle(FleetTheme.text).fixedSize()
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if provider == .antigravity && !quotaGroups.isEmpty {
                    groupQuotaSummary
                } else if provider == .antigravity && !windows.isEmpty {
                    modelGroups
                } else if isWeekly, let window = windows.first {
                    QuotaValueLine {
                        Text(value(window)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(quotaTint(window))
                        Text("本周").font(.system(size: 12, weight: .medium)).foregroundStyle(FleetTheme.muted).fixedSize()
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if !windows.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                        ForEach(windows, id: \.name) { window in periodQuota(window) }
                    }.frame(maxHeight: .infinity, alignment: .bottom)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("—").font(.system(size: 32, weight: .semibold)).foregroundStyle(FleetTheme.muted)
                        Text(snapshot == nil ? "等待刷新" : "尚未取得额度")
                            .font(.system(size: 12)).foregroundStyle(FleetTheme.muted)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }.frame(minHeight: isMultiQuota ? 0 : 44, maxHeight: .infinity, alignment: isMultiQuota ? .bottomLeading : .topLeading)
            if isCredit {
                DailyCreditButton(provider: provider)
            }
            if isWeekly, let window = windows.first {
                resetLine(window, size: 11).frame(height: 26, alignment: .leading)
            }
            if let snapshot, snapshot.status != .ok {
                Text(statusText(snapshot)).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FleetTheme.warning).lineLimit(2).help(snapshot.note ?? "")
            }
        }
        .padding(FleetPanelLayout.cardPadding)
        .frame(maxWidth: .infinity,
               minHeight: isMultiQuota ? FleetPanelLayout.primaryCardMinHeight : FleetPanelLayout.secondaryCardMinHeight,
               maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(FleetTheme.text)
        .background { FleetQuotaSurface(tint: FleetTheme.providerSurfaceTint(provider), attention: attentionTint) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(provider.displayName)
    }

    private var header: some View {
        HStack(spacing: 9) {
            ProviderLogo(provider: provider, size: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(width: 36, height: 36)
                .background(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.16 : 0.56), FleetTheme.providerSurfaceTint(provider).opacity(0.18)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.06), radius: 3, x: 0, y: 1)
            Text(provider.displayName).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            if let snapshot, !snapshot.windows.isEmpty {
                TimelineView(.periodic(from: .now, by: 30)) { timeline in
                    let seconds = max(0, Int(timeline.date.timeIntervalSince(snapshot.fetchedAt)))
                    let time = seconds < 60 ? "刚刚" : seconds < 3600 ? "\(seconds / 60) 分前" : "\(seconds / 3600) 小时前"
                    // Fresh reads stay quiet; the panel header carries the unified update time.
                    // A failed read must still show its original "上次" time explicitly.
                    if historical {
                        Text("上次 · " + time)
                            .font(.system(size: 11)).foregroundStyle(FleetTheme.muted).fixedSize()
                    } else {
                        Circle().fill(FleetTheme.muted.opacity(0.45)).frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                    }
                }
                .help("\(historical ? "上次成功" : "更新时间")：\(snapshot.fetchedAt.formatted(date: .abbreviated, time: .standard))")
                .accessibilityLabel("\(provider.displayName) \(historical ? "上次成功" : "更新")于 \(snapshot.fetchedAt.formatted(date: .abbreviated, time: .standard))")
            }
        }.frame(height: 36)
    }

    private func periodQuota(_ window: QuotaWindow, compact: Bool = false, normalTint: Color? = nil) -> some View {
        let weekly = ["7天", "周", "周额度"].contains(window.name)
        let name = weekly ? "本周" : window.name == "5小时" ? "5 小时" : window.name
        return VStack(spacing: 8) {
            QuotaDial(remaining: FleetTheme.remaining(window), value: value(window), title: name, tint: quotaTint(window, normalTint: normalTint), weekly: weekly, compact: compact)
            resetLine(window, size: 11, lines: compact ? 1 : 2, compact: compact).frame(height: 28, alignment: .bottom)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    /// These are source-declared pools, rather than categories inferred from model names.
    private var groupQuotaSummary: some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(quotaGroups, id: \.name) { group in
                VStack(alignment: .leading, spacing: 0) {
                    let modelNames = antigravityModelNames(group)
                    if !modelNames.isEmpty {
                        Text(modelNames.joined(separator: " • "))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(FleetTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
                    }
                    Spacer(minLength: 0)
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(group.windows.sorted { $0.name == "5小时" && $1.name != "5小时" }, id: \.name) { window in
                            periodQuota(window, compact: true, normalTint: group.name == "Gemini Models" ? FleetTheme.providerTint(.gemini) : nil)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityElement(children: .contain)
                if group.name != quotaGroups.last?.name {
                    Rectangle().fill(FleetTheme.text.opacity(0.12)).frame(width: 1).padding(.vertical, 4)
                }
            }
        }.frame(maxHeight: .infinity, alignment: .bottom)
    }

    private var modelGroups: some View {
        let shared = ModelResetSection.make(windows).filter(\.sharesReset)
        let sharedKeys = Set(shared.map(\.id))
        let individual = windows.filter { !sharedKeys.contains(ModelResetSection.Key($0)) }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(shared) { section in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "clock").font(.system(size: 10, weight: .medium))
                            .foregroundStyle(FleetTheme.muted).accessibilityHidden(true)
                        resetLine(section.windows[0], size: 11, lines: 2)
                    }
                    modelGrid(section.windows, showsReset: false)
                }
            }
            if !individual.isEmpty {
                modelGrid(individual, showsReset: true)
            }
        }.frame(maxHeight: .infinity, alignment: .center)
    }

    private func modelGrid(_ models: [QuotaWindow], showsReset: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible())], alignment: .leading, spacing: 4) {
            ForEach(models, id: \.name) { window in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(window.name).font(.system(size: 11, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(value(window)).font(.system(size: 14, weight: .semibold)).monospacedDigit().fixedSize()
                                .foregroundStyle(quotaTint(window))
                            if showsReset && !quotaGroups.isEmpty { resetLine(window, size: 10).fixedSize() }
                        }
                    }
                    if showsReset && quotaGroups.isEmpty { resetLine(window, size: 10) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(window.resetsAt.map {
                        "\(window.resetsAtIsEstimate ? "预计" : "")重置时间：\($0.formatted(date: .abbreviated, time: .shortened))"
                    } ?? "重置时间未提供")
            }
        }
    }

    private func quotaTint(_ window: QuotaWindow, normalTint: Color? = nil) -> Color {
        let remaining = FleetTheme.remaining(window)
        if historical { return FleetTheme.muted }
        if let remaining, remaining > settings.remainingWarnThreshold + 15 { return normalTint ?? FleetTheme.providerTint(provider) }
        return FleetTheme.quotaColor(remaining: remaining, warnAt: settings.remainingWarnThreshold)
    }

    private func value(_ window: QuotaWindow) -> String {
        window.remainingAmountText ?? FleetTheme.remaining(window).map { $0 > 0 && $0 < 1 ? "<1%" : "\(Int($0))%" } ?? "—"
    }

    @ViewBuilder private func resetLine(_ window: QuotaWindow, size: CGFloat, lines: Int = 1, compact: Bool = false) -> some View {
        if let reset = window.resetsAt {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                Text(historical && reset < timeline.date
                     ? "原重置时间 \(reset.formatted(date: .abbreviated, time: .shortened))"
                     : Format.resetSummary(to: reset, relativeTo: timeline.date, estimated: window.resetsAtIsEstimate, compact: compact))
                    .font(.system(size: size)).foregroundStyle(FleetTheme.muted)
                    .lineLimit(lines).minimumScaleFactor(0.8)
                    .help("\(window.resetsAtIsEstimate ? "预计重置时间" : "重置时间")：\(reset.formatted(date: .abbreviated, time: .shortened))")
                    .accessibilityLabel("\(window.resetsAtIsEstimate ? "预计重置时间" : "重置时间")：\(reset.formatted(date: .abbreviated, time: .shortened))")
            }
        } else if window.remainingAmountText == nil {
            Text("重置时间未提供").font(.system(size: size)).foregroundStyle(FleetTheme.muted)
        }
    }

    private func statusText(_ snapshot: ProviderQuotaSnapshot) -> String {
        let note = snapshot.note ?? ""
        if note.contains("限流") || note.contains("429") { return "查询受限，稍后自动重试" }
        if note.contains("403") { return "请求被拒绝" }
        if note.contains("格式变化") { return "响应格式变化，等待适配" }
        if note.contains("正在切换") { return "账号或服务切换中，稍后重试" }
        if note.contains("本机访问权限") { return "请检查本机访问权限" }
        if note.contains("网络请求超时") { return "网络超时，稍后自动重试" }
        if note.contains("网络未连接") { return "网络未连接，恢复后重试" }
        if note.contains("网络域名解析失败") { return "域名解析失败，稍后重试" }
        if note.contains("网络连接中断") { return "网络连接中断，稍后重试" }
        if note.contains("网络安全连接失败") { return "安全连接失败，稍后重试" }
        if note.contains("额度字段异常") { return "额度信息异常，稍后重试" }
        switch snapshot.status {
        case .authRequired:
            if note.contains("钥匙串") || note.contains("授权") { return "请在设置中连接授权" }
            if note.contains("未通过验证") { return "当前请求未通过验证" }
            if note.contains("登录") {
                if provider == .muse { return "请在 Chrome 中登录 Muse" }
                return provider == .workBuddy ? "请在官网确认登录" : "请在来源 App 中登录"
            }
            return "请在设置中连接"
        case .stale: return "等待刷新"
        case .unavailable: return provider == .antigravity && note.contains("运行") ? "请保持 Antigravity App 运行" : "暂不可读，稍后自动重试"
        case .error: return "读取失败，稍后自动重试"
        case .ok: return ""
        }
    }
}

/// Reserve the unscaled number's baseline so long credit balances cannot lift their unit label.
private struct QuotaValueLine: Layout {
    private let spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let value = subviews[0].sizeThatFits(.unspecified)
        let label = subviews[1].sizeThatFits(.unspecified)
        return CGSize(width: proposal.width ?? value.width + spacing + label.width,
                      height: max(value.height, label.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let label = subviews[1].dimensions(in: .unspecified)
        let baseline = subviews[0].dimensions(in: .unspecified)[.firstTextBaseline]
        let valueProposal = ProposedViewSize(width: max(0, bounds.width - label.width - spacing), height: bounds.height)
        let value = subviews[0].dimensions(in: valueProposal)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + baseline - value[.firstTextBaseline]),
                          anchor: .topLeading, proposal: valueProposal)
        subviews[1].place(at: CGPoint(x: bounds.minX + value.width + spacing,
                                     y: bounds.minY + baseline - label[.firstTextBaseline]),
                          anchor: .topLeading, proposal: .unspecified)
    }
}

/// Share only the displayed reset caption; each model retains its own quota and identity.
struct ModelResetSection: Identifiable {
    struct Key: Hashable {
        let reset: Date?
        let estimated: Bool
        init(_ window: QuotaWindow) {
            reset = window.resetsAt
            estimated = window.resetsAtIsEstimate
        }
    }
    let id: Key
    var windows: [QuotaWindow]
    var sharesReset: Bool { id.reset != nil && windows.count > 1 }

    static func make(_ windows: [QuotaWindow]) -> [Self] {
        var sections: [Self] = []
        var indices: [Key: Int] = [:]
        for window in windows {
            let key = Key(window)
            if let index = indices[key] { sections[index].windows.append(window) }
            else {
                indices[key] = sections.count
                sections.append(Self(id: key, windows: [window]))
            }
        }
        return sections
    }
}

/// Two open arcs distinguish the independent short and weekly quota windows.
private struct QuotaDial: View {
    let remaining: Double?
    let value: String
    let title: String
    let tint: Color
    var weekly = false
    var compact = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var diameter: CGFloat { compact ? FleetPanelLayout.groupDialSize : FleetPanelLayout.primaryDialSize }
    private var arcDiameter: CGFloat { diameter - 18 }
    private var alignedHeight: CGFloat {
        let primary = FleetPanelLayout.primaryDialSize
        let diagonal = CGFloat(0.5).squareRoot()
        let primaryInset = (primary - (primary - 18) * diagonal) / 2 - FleetPanelLayout.primaryDialStrokeWidth / 2
        let ownInset = (diameter - arcDiameter * diagonal) / 2 - strokeStyle.lineWidth / 2
        return diameter + max(0, primaryInset - ownInset)
    }

    private var strokeStyle: StrokeStyle {
        let lineWidth = compact ? FleetPanelLayout.groupDialStrokeWidth : FleetPanelLayout.primaryDialStrokeWidth
        let gap = lineWidth * 2
        let segment = (arcDiameter * .pi * 0.75 - gap * 6) / 7
        return StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: weekly ? [segment, gap] : [])
    }

    /// Both continuous and dashed meters use the same native material and translucent coating.
    private func glassArc(to end: Double, track: Bool) -> some View {
        // Keep the material plane large enough for the entire centred stroke.
        // Insetting the path preserves its diameter without clipping the outer half.
        let arc = Circle().inset(by: 9).trim(from: 0.125, to: end)
        return Group {
            if reduceTransparency {
                arc.stroke(track ? tint.opacity(0.24) : tint, style: strokeStyle)
            } else {
                ZStack {
                    Rectangle().fill(.regularMaterial)
                    // A strong colour coating lifts the arc above its tinted glass card.
                    LinearGradient(colors: [tint.opacity(track ? 0.24 : scheme == .dark ? 0.995 : 0.98),
                                            tint.opacity(track ? 0.16 : scheme == .dark ? 0.96 : 0.94),
                                            tint.opacity(track ? 0.26 : scheme == .dark ? 0.995 : 0.98)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    LinearGradient(colors: [.white.opacity(track ? 0.12 : scheme == .dark ? 0.20 : 0.12),
                                            .clear, .white.opacity(track ? 0.05 : scheme == .dark ? 0.10 : 0.05)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .mask(arc.stroke(style: strokeStyle))
                .overlay {
                    arc.stroke(LinearGradient(colors: [.white.opacity(track ? 0.18 : 0.50), .clear,
                                                       .white.opacity(track ? 0.08 : 0.22)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing),
                               style: StrokeStyle(lineWidth: track ? 0.4 : 0.75, lineCap: .round, dash: strokeStyle.dash))
                        .offset(x: -0.5, y: -0.5)
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.10 : 0.05), radius: 0.75, x: 0, y: 0.5)
            }
        }
        .rotationEffect(.degrees(90))
        .accessibilityHidden(true)
    }

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: reduceTransparency ? [FleetTheme.card, FleetTheme.card] : [
                        .white.opacity(scheme == .dark ? 0.10 : 0.60),
                        tint.opacity(scheme == .dark ? 0.07 : 0.055)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .padding(12)
                    .shadow(color: .black.opacity(reduceTransparency ? 0 : scheme == .dark ? 0.10 : 0.04), radius: 2, x: 0, y: 1)
                    .accessibilityHidden(true)
                glassArc(to: 0.875, track: true)
                if let remaining, remaining > 0 {
                    glassArc(to: 0.125 + 0.75 * remaining / 100, track: false)
                }
                Text(value).font(.system(size: compact ? min(17, diameter * 0.26) : min(23, diameter * 0.27), weight: .semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: arcDiameter - 12)
                    .foregroundStyle(tint).offset(y: -3)
            }.frame(width: diameter, height: diameter)
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(FleetTheme.muted)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
        }.frame(width: diameter, height: alignedHeight)
    }
}

enum FleetTheme {
    static let surfaceAccent = Color(red: 0.12, green: 0.52, blue: 1)
    static func providerSurfaceTint(_ provider: Provider) -> Color {
        switch provider {
        case .codex: return Color(red: 0.48, green: 0.24, blue: 1)
        case .gemini: return Color(red: 0, green: 0.82, blue: 0.91)
        case .muse: return Color(red: 1, green: 0.24, blue: 0.64)
        case .grokBot: return Color(red: 0.16, green: 0.53, blue: 1)
        case .workBuddy: return Color(red: 0, green: 0.85, blue: 0.57)
        case .qwenWork: return Color(red: 0, green: 0.78, blue: 0.34)
        default: return surfaceAccent
        }
    }
    static func providerTint(_ provider: Provider) -> Color {
        let light: NSColor, dark: NSColor
        switch provider {
        case .codex:
            light = NSColor(srgbRed: 0.32, green: 0.20, blue: 0.90, alpha: 1)
            dark = NSColor(srgbRed: 0.83, green: 0.76, blue: 1, alpha: 1)
        case .gemini:
            light = NSColor(srgbRed: 0, green: 0.46, blue: 0.54, alpha: 1)
            dark = NSColor(srgbRed: 0.25, green: 0.96, blue: 1, alpha: 1)
        case .muse:
            light = NSColor(srgbRed: 0.72, green: 0.12, blue: 0.54, alpha: 1)
            dark = NSColor(srgbRed: 1, green: 0.68, blue: 0.90, alpha: 1)
        case .grokBot:
            light = NSColor(srgbRed: 0.02, green: 0.35, blue: 0.88, alpha: 1)
            dark = NSColor(srgbRed: 0.55, green: 0.84, blue: 1, alpha: 1)
        case .workBuddy:
            light = NSColor(srgbRed: 0, green: 0.43, blue: 0.29, alpha: 1)
            dark = NSColor(srgbRed: 0.35, green: 0.96, blue: 0.73, alpha: 1)
        case .qwenWork:
            light = NSColor(srgbRed: 0, green: 0.43, blue: 0.19, alpha: 1)
            dark = NSColor(srgbRed: 0.48, green: 1, blue: 0.68, alpha: 1)
        default:
            light = NSColor(srgbRed: 0.10, green: 0.28, blue: 0.86, alpha: 1)
            dark = NSColor(srgbRed: 0.75, green: 0.93, blue: 1, alpha: 1)
        }
        return adaptive(light: light, dark: dark)
    }
    static let background = adaptive(light: NSColor(srgbRed: 0.98, green: 0.99, blue: 1, alpha: 1), dark: NSColor(srgbRed: 0.06, green: 0.14, blue: 0.25, alpha: 1))
    static let card = adaptive(light: .white, dark: NSColor(srgbRed: 0.13, green: 0.22, blue: 0.36, alpha: 1))
    static let border = Color(nsColor: .separatorColor)
    static let track = Color(nsColor: .quaternaryLabelColor)
    static let text = adaptive(light: NSColor(srgbRed: 0.08, green: 0.13, blue: 0.24, alpha: 1), dark: NSColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1))
    static let muted = adaptive(light: NSColor(srgbRed: 0.20, green: 0.27, blue: 0.40, alpha: 1), dark: NSColor(srgbRed: 0.85, green: 0.93, blue: 1, alpha: 1))
    static let placeholder = adaptive(light: NSColor(srgbRed: 0.27, green: 0.34, blue: 0.46, alpha: 1), dark: NSColor(srgbRed: 0.73, green: 0.83, blue: 0.94, alpha: 1))
    static let taskActive = adaptive(light: NSColor(srgbRed: 0.04, green: 0.28, blue: 0.70, alpha: 1), dark: NSColor(srgbRed: 0.67, green: 0.90, blue: 1, alpha: 1))
    static let onTint = adaptive(light: .white, dark: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.17, alpha: 1))
    static let accent = Color.accentColor
    static let violet = Color.purple
    static let fill = adaptive(light: NSColor(srgbRed: 0.06, green: 0.36, blue: 0.89, alpha: 1),
                               dark: NSColor(srgbRed: 0.67, green: 0.90, blue: 1, alpha: 1))
    static let critical = adaptive(light: NSColor(srgbRed: 0.70, green: 0.06, blue: 0.09, alpha: 1),
                                   dark: NSColor(srgbRed: 1, green: 0.83, blue: 0.85, alpha: 1))

    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static func remaining(_ window: QuotaWindow) -> Double? {
        guard let used = window.usedPercent, used.isFinite else { return nil }
        return min(100, max(0, 100 - used))
    }

    static func quotaColor(remaining: Double?, warnAt: Double) -> Color {
        guard let remaining else { return muted }
        if remaining <= max(0, warnAt) { return critical }
        if remaining <= warnAt + 15 { return warning }
        return fill
    }
    static let warning = adaptive(light: NSColor(srgbRed: 0.50, green: 0.18, blue: 0, alpha: 1),
                                  dark: NSColor(srgbRed: 1, green: 0.94, blue: 0.70, alpha: 1))
}
