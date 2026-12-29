import AppKit
import SwiftUI

@MainActor @main
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
    private let model = QueueModel()
    private var closing = false

    static func main() {
        let app = NSApplication.shared
        let controller = AppController()
        app.delegate = controller
        app.setActivationPolicy(.regular)
        withExtendedLifetime(controller) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 568, height: 558),
                          styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView, .resizable],
                          backing: .buffered, defer: false)
        window.title = "轻取"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.delegate = self
        let content = NSHostingView(rootView: Home(model: model))
        content.sizingOptions = []
        window.contentView = content
        window.minSize = NSSize(width: 480, height: 488)
        window.center()
        window.setFrameAutosaveName("QingquWindow")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if model.busy {
            NSApp.terminate(nil)
            return false
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !model.busy { return .terminateNow }
        if closing { return .terminateLater }
        let alert = NSAlert()
        alert.messageText = "还有任务未完成"
        alert.informativeText = "退出会停止下载和转写，已保存的视频和逐字稿会保留。"
        alert.addButton(withTitle: "继续处理")
        alert.addButton(withTitle: "停止并退出")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        closing = true
        model.shutdown { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    @objc private func chooseFolder() { model.chooseFolder() }
    @objc private func openFolder() { model.openFolder() }
    @objc private func download() { model.enqueue() }
    @objc private func showHelp() {
        let alert = NSAlert()
        alert.messageText = "使用轻取"
        alert.informativeText = """
        复制小红书、抖音或 B 站视频的分享链接，粘贴到输入框。可以同时粘贴多条分享文案，也可输入 BV 号。按 ⌘↩ 开始下载。

        在 macOS 26 上，勾选「生成逐字稿」并选择视频的语言。每条视频保存后，轻取会在本机识别语音，在视频旁生成 TXT 文件。首次使用某种语言可能需要下载系统语音资源。请核对同音字、人名和标点。

        点文件夹名称更改保存位置。遇到平台验证，可点任务旁的「网页辅助」，在官网正常登录并播放原视频后点「读取视频」。

        请只下载有权保存的内容。支持单条视频，不支持图文、直播和受保护的内容。
        """
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private func makeMenu() {
        let bar = NSMenu()
        func menu(_ title: String, _ entries: [(String, Selector, String)]) -> NSMenu {
            let entry = NSMenuItem()
            bar.addItem(entry)
            let menu = NSMenu(title: title)
            entry.submenu = menu
            for (name, action, key) in entries {
                if name.isEmpty { menu.addItem(.separator()); continue }
                let item = menu.addItem(withTitle: name, action: action, keyEquivalent: key.lowercased())
                if key != key.lowercased() { item.keyEquivalentModifierMask = [.command, .shift] }
                if responds(to: action) { item.target = self }
            }
            return menu
        }
        let sep = ("", #selector(showHelp), "")
        _ = menu("轻取", [
            ("关于轻取", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""), sep,
            ("隐藏轻取", #selector(NSApplication.hide(_:)), "h"),
            ("显示全部", #selector(NSApplication.unhideAllApplications(_:)), ""), sep,
            ("退出轻取", #selector(NSApplication.terminate(_:)), "q")
        ])
        _ = menu("下载", [
            ("开始下载", #selector(download), "\r"),
            ("打开文件夹", #selector(openFolder), "o"),
            ("更改保存位置…", #selector(chooseFolder), "O")
        ])
        _ = menu("编辑", [
            ("撤销", Selector(("undo:")), "z"), ("重做", Selector(("redo:")), "Z"), sep,
            ("剪切", #selector(NSText.cut(_:)), "x"), ("复制", #selector(NSText.copy(_:)), "c"),
            ("粘贴", #selector(NSText.paste(_:)), "v"), ("全选", #selector(NSText.selectAll(_:)), "a")
        ])
        NSApp.windowsMenu = menu("窗口", [
            ("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"),
            ("关闭", #selector(NSWindow.performClose(_:)), "w")
        ])
        NSApp.helpMenu = menu("帮助", [("使用轻取", #selector(showHelp), "?")])
        NSApp.mainMenu = bar
    }
}
