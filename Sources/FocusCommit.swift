// 焦点提交（focus commit）
//
// macOS 上一个老问题：后台进程调用 TISSelectInputSource 切到第三方输入法（比如微信输入法）时，
// 系统全局状态和菜单栏图标都换了，但键盘焦点所在 App 的输入上下文没跟上 ——
// 还是打英文字母；打开系统输入法菜单，该输入法那一栏也只显示灰色省略号。
//
// 变通做法（与 macism、mac_inputswitcher 的 TemporaryWindow 思路一致）：
// 切完之后让本 App 短暂成为活动 App（一个 3×3 的 key 面板），约 150ms 后再把焦点
// 还给原来的 App。原 App 重新激活时会重建输入会话，输入法就真的被唤起了。
// macOS 26 上 150ms 是实测能稳定生效的时长（50ms 还有约 5% 失败）。
//
// 注意：nonactivatingPanel（只拿 key、不激活 App）不够，必须真的 activate。

import AppKit

/// 3×3 的临时面板：只为了短暂拿到 key window 并激活本 App。
final class CommitPanel: NSPanel {
    var onKeyDown: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // 快捷键按住不放产生的重复事件不算用户输入；⌘ / ⌃ 组合键也不算
        if event.isARepeat
            || event.modifierFlags.contains(.command)
            || event.modifierFlags.contains(.control) {
            return
        }
        onKeyDown?()
    }

    override func insertText(_ insertString: Any) {
        // 用户开始打字 → 立刻让位，避免吞掉第一个字符
        onKeyDown?()
    }
}

enum FocusCommit {

    /// 让本 App 短暂激活再还焦点。`previous` 是切换前的 frontmost App。
    /// 返回 false 表示跳过（比如当前开着 Spotlight / Raycast 这类临时面板）。
    @discardableResult
    static func run(previous: NSRunningApplication?, wait: TimeInterval = 0.15) -> Bool {
        guard !transientPanelIsOpen() else { return false }

        let panel = CommitPanel(contentRect: NSRect(x: -300, y: -300, width: 3, height: 3),
                                styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.titlebarAppearsTransparent = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.onKeyDown = { [weak panel] in panel?.orderOut(nil) }

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            panel.orderOut(nil)
            if let previous = previous,
               previous.bundleIdentifier != Bundle.main.bundleIdentifier {
                previous.activate()
            }
        }
        return true
    }

    /// 有没有开着 Spotlight / Raycast 之类的临时面板？有的话不要去抢焦点（会把它们关掉）。
    private static func transientPanelIsOpen() -> Bool {
        if let front = NSWorkspace.shared.frontmostApplication, front.activationPolicy != .regular {
            return true
        }
        let owners: Set<String> = ["Spotlight", "Raycast", "Alfred"]
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        for w in windows {
            guard let owner = w[kCGWindowOwnerName as String] as? String, owners.contains(owner) else { continue }
            if owner == "Spotlight" { return true }
            if (w[kCGWindowLayer as String] as? Int ?? 0) > 0 { return true }
        }
        return false
    }
}
