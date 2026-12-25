import FleetAdapters
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var scheduler: RefreshScheduler
    @State private var launchAtLogin = false
    @State private var launchError: String?
    @State private var museConnecting = false
    @State private var museConnectionMessage: String?
    @AppStorage("museUseWebSession") private var museUseWebSession = false
    @State private var workBuddyConnecting = false
    @State private var workBuddyConnectionMessage: String?
    @State private var qwenWorkConnecting = false
    @State private var qwenWorkConnectionMessage: String?
    @State private var grokConnecting = false
    @State private var grokConnectionMessage: String?
    @State private var geminiConnecting = false
    @State private var geminiConnectionMessage: String?

    var body: some View {
        Form {
            Section("任务监控") {
                Text("自动读取 Codex 与 WorkBuddy 的本机任务；仅显示最近两周的记录，可在任务行末手动清除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Codex 刷新") {
                Picker("刷新间隔", selection: $settings.codexRefreshInterval) {
                    Text("1 分钟").tag(60.0)
                    Text("5 分钟").tag(300.0)
                    Text("15 分钟").tag(900.0)
                }
            }
            Section("Gemini") {
                Text("读取 Gemini 桌面 App 当前账号的额度与 Agent 任务。额度每 5 分钟刷新，任务每 30 秒查询。首次连接需要钥匙串授权；查询令牌仅保存在内存中。")
                    .font(.caption).foregroundStyle(.secondary)
                Button(geminiConnecting ? "正在连接…" : "连接 Gemini") {
                    geminiConnecting = true
                    Task {
                        let connected = await GeminiAdapter.authorizeAccess()
                        geminiConnectionMessage = connected ? "钥匙串已连接，正在读取额度与任务" : "未取得访问权限，请在系统授权框中允许访问"
                        geminiConnecting = false
                        await scheduler.refreshAll()
                    }
                }
                .disabled(geminiConnecting)
                if let geminiConnectionMessage { Text(geminiConnectionMessage).font(.caption) }
            }
            Section("Antigravity") {
                Text("读取 Antigravity App 当前账号的各模型额度，每 5 分钟刷新。请保持 App 运行；无需打开其设置页。卡片可展开全部模型及重置时间。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Grok Bot") {
                Text("读取当前登录账号的周额度，每 5 分钟自动刷新。首次连接可能需要钥匙串授权。")
                    .font(.caption).foregroundStyle(.secondary)
                Button(grokConnecting ? "正在连接…" : "连接 Grok Bot") {
                    grokConnecting = true
                    Task {
                        let connected = await GrokBotAdapter.authorizeAccess()
                        grokConnectionMessage = connected ? "钥匙串已连接" : "未取得访问权限，请检查钥匙串是否已解锁"
                        grokConnecting = false
                        await scheduler.refreshAll()
                    }
                }
                .disabled(grokConnecting)
                if let grokConnectionMessage { Text(grokConnectionMessage).font(.caption) }
            }
            Section("千问办公") {
                Text("读取千问办公当前登录账号的积分余额，每 5 分钟自动刷新；不改写其登录信息。首次连接可能需要钥匙串授权。")
                    .font(.caption).foregroundStyle(.secondary)
                Button(qwenWorkConnecting ? "正在连接…" : "连接千问办公") {
                    qwenWorkConnecting = true
                    Task {
                        let connected = await QwenWorkAdapter.authorizeAccess()
                        qwenWorkConnectionMessage = connected ? "钥匙串已连接，正在查询积分" : "未取得访问权限，请检查钥匙串是否已解锁"
                        qwenWorkConnecting = false
                        await scheduler.refreshAll()
                    }
                }
                .disabled(qwenWorkConnecting)
                if let qwenWorkConnectionMessage { Text(qwenWorkConnectionMessage).font(.caption) }
            }
            Section("Muse") {
                Text("Muse 7 的客户端会话受专属钥匙串保护，目前尚未接入。网页连接可作为可选备用，与客户端登录独立。")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("启用网页备用连接", isOn: $museUseWebSession)
                    .onChange(of: museUseWebSession) { _, _ in Task { await scheduler.refreshAll() } }
                if museUseWebSession {
                    Button(museConnecting ? "正在连接…" : "连接 Muse") {
                        museConnecting = true
                        Task {
                            let connected = await MuseAdapter.authorizeAccess()
                            museConnectionMessage = connected ? "钥匙串已连接，正在查询用量" : "未取得访问权限，请检查钥匙串是否已解锁"
                            museConnecting = false
                            await scheduler.refreshAll()
                        }
                    }
                    .disabled(museConnecting)
                    if let museConnectionMessage { Text(museConnectionMessage).font(.caption) }
                }
            }
            Section("WorkBuddy") {
                Text("读取 Chrome 默认用户的 WorkBuddy 官网会话，每 5 分钟后台查询。登录后可关闭网页和客户端；首次连接可能需要钥匙串授权。请使用与客户端相同的账号。")
                    .font(.caption).foregroundStyle(.secondary)
                Button(workBuddyConnecting ? "正在连接…" : "连接 WorkBuddy") {
                    workBuddyConnecting = true
                    Task {
                        let connected = await WorkBuddyAdapter.authorizeAccess()
                        workBuddyConnectionMessage = connected ? "钥匙串已连接，正在查询积分" : "未取得钥匙串访问权限，请检查是否已解锁"
                        workBuddyConnecting = false
                        await scheduler.refreshAll()
                    }
                }
                .disabled(workBuddyConnecting)
                Button("在 Chrome 中登录") {
                    let chrome = Process()
                    chrome.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
                    chrome.arguments = ["--profile-directory=Default", "https://www.workbuddy.cn/profile/plans-usage"]
                    do { try chrome.run() }
                    catch { workBuddyConnectionMessage = "未能打开 Chrome，请确认已安装 Google Chrome" }
                }
                if let workBuddyConnectionMessage { Text(workBuddyConnectionMessage).font(.caption) }
            }
            Section("显示") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("告警阈值：剩余低于 \(Int(settings.remainingWarnThreshold))%")
                    Slider(value: $settings.remainingWarnThreshold, in: 5...50, step: 5)
                }
                Text("剩余额度低于阈值时图标与进度条变红。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("菜单栏显示 logo 与剩余额度", isOn: $settings.showMiniText)
                Toggle("保持悬浮窗", isOn: $settings.keepFloating)
                    .onChange(of: settings.keepFloating) { _, newValue in
                        FloatingPanelController.shared.setVisible(
                            newValue, scheduler: scheduler, settings: settings
                        )
                    }
            }
            Section("通用") {
                Toggle("开机启动", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, newValue in
                        setLaunchAtLogin(newValue)
                    }
                if let launchError {
                    Text(launchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Text("开机启动需要在打包为 .app 后才能生效。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("数据来源") {
                Text("Codex：读取 ~/.codex/auth.json 的登录凭证，仅调用用量接口。")
                Text("Gemini：读取桌面 App 的当前账号；连接授权后换取内存查询令牌，不回写登录文件。")
                Text("Antigravity：只读运行中的 App 后台服务，不兑换令牌、不改写登录文件。")
                Text("Grok Bot：在内存中解密当前账号凭据，仅请求周用量；不保存凭据副本。")
                Text("千问办公：在内存中解密当前登录凭据，仅请求积分余额；不保存凭据副本。")
                Text("WorkBuddy：读取 Chrome 默认用户的官网会话，仅查询积分及处理手动领取。Muse 网页备用连接仅在主动启用后读取 Chrome 会话。")
                Text("登录文件由各自的官方客户端管理；监控不额外保存或打印凭证。")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background { FleetGlassPanel() }
        .tint(FleetTheme.fill)
        .frame(width: 400)
        .onAppear {
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchError = nil
        } catch {
            launchError = "设置失败：\(error.localizedDescription)"
            // 回读真实状态，避免开关与实际不一致
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}
