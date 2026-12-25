import AppKit
import FleetCore
import SwiftUI

/// 两家 App 的官方图标：packaging/extract_logos.py 从本机
/// Claude.app / ChatGPT.app 的 .icns 提取 128px PNG，
/// 放在 Sources/FleetApp/Resources/（SPM target resources）。
enum LogoAssets {
    static func image(for provider: Provider) -> NSImage? {
        if provider == .gemini { return NSWorkspace.shared.icon(forFile: "/Applications/Gemini.app") }
        if provider == .antigravity { return NSWorkspace.shared.icon(forFile: "/Applications/Antigravity.app") }
        if provider == .grokBot {
            return NSWorkspace.shared.icon(forFile: "/Applications/Grok Bot.app")
        }
        if provider == .workBuddy { return NSWorkspace.shared.icon(forFile: "/Applications/WorkBuddy.app") }
        if provider == .qwenWork { return NSWorkspace.shared.icon(forFile: "/Applications/QwenWorkCN.app") }
        if provider == .muse { return NSWorkspace.shared.icon(forFile: "/Applications/Muse.app") }
        let name = provider == .claude ? "claude" : "codex"
        guard let url = FleetResources.url(name, "png") else { return nil }
        return NSImage(contentsOf: url)
    }
}

/// Provider logo，菜单栏和卡片共用。
struct ProviderLogo: View {
    let provider: Provider
    var size: CGFloat = 16

    var body: some View {
        if let nsImage = LogoAssets.image(for: provider) {
            Image(nsImage: sized(nsImage))
        }
    }

    /// 直接把 NSImage 的 point 尺寸设好。SwiftUI 的 resizable+frame 在
    /// MenuBarExtra 里会被按原图尺寸渲染，导致图标“爆掉”。
    private func sized(_ image: NSImage) -> NSImage {
        let copy = image.copy() as? NSImage ?? image
        copy.size = NSSize(width: size, height: size)
        return copy
    }
}

/// The app and the content header consume the same brand artwork.
struct FleetBrandLogo: View {
    var size: CGFloat = 28
    private var artwork: NSImage? {
        guard let url = FleetResources.url("agent-fleet", "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: size, height: size)
        return image
    }
    var body: some View {
        if let image = artwork {
            Image(nsImage: image).accessibilityHidden(true)
        } else {
            FleetMark().fill(FleetTheme.accent).frame(width: size, height: size)
        }
    }
}
