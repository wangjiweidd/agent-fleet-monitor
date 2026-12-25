import Combine
import Foundation

/// 本地设置：UserDefaults 持久化。无账号、无云端。
@MainActor
final class AppSettings: ObservableObject {
    @Published var codexRefreshInterval: TimeInterval { didSet { save() } }
    /// 剩余额度低于此百分比标红（默认 15）
    @Published var remainingWarnThreshold: Double { didSet { save() } }
    @Published var showMiniText: Bool { didSet { save() } }
    @Published var keepFloating: Bool { didSet { save() } }
    @Published var autoRefreshEnabled: Bool { didSet { save() } }

    private let defaults = UserDefaults.standard

    init() {
        let interval = defaults.double(forKey: Keys.codexRefreshInterval)
        self.codexRefreshInterval = interval > 0 ? interval : 300
        let threshold = defaults.double(forKey: Keys.remainingWarnThreshold)
        self.remainingWarnThreshold = threshold > 0 ? threshold : 15
        self.showMiniText = defaults.bool(forKey: Keys.showMiniText)
        self.keepFloating = defaults.bool(forKey: Keys.keepFloating)
        // bool(forKey:) 在从未设置时返回 false，所以用 object 判空，默认 true
        self.autoRefreshEnabled = defaults.object(forKey: Keys.autoRefreshEnabled) == nil
            ? true
            : defaults.bool(forKey: Keys.autoRefreshEnabled)
    }

    private func save() {
        defaults.set(codexRefreshInterval, forKey: Keys.codexRefreshInterval)
        defaults.set(remainingWarnThreshold, forKey: Keys.remainingWarnThreshold)
        defaults.set(showMiniText, forKey: Keys.showMiniText)
        defaults.set(keepFloating, forKey: Keys.keepFloating)
        defaults.set(autoRefreshEnabled, forKey: Keys.autoRefreshEnabled)
    }

    private enum Keys {
        static let codexRefreshInterval = "codexRefreshInterval"
        static let remainingWarnThreshold = "remainingWarnThreshold"
        static let showMiniText = "showMiniText"
        static let keepFloating = "keepFloating"
        static let autoRefreshEnabled = "autoRefreshEnabled"
    }
}
