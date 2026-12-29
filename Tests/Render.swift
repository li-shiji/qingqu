import SwiftUI
import AppKit

@main @MainActor
struct Render {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        if CommandLine.arguments.contains("--icon") {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for size in [16, 32, 128, 256] {
                for scale in [1, 2] {
                    let px = CGFloat(size * scale)
                    let side = px * 0.813
                    let artwork = BrandMark().frame(width: side, height: side)
                        .shadow(color: .black.opacity(0.18), radius: px * 0.025, y: px * 0.022)
                        .frame(width: px, height: px)
                    let renderer = ImageRenderer(content: artwork)
                    renderer.scale = 1
                    guard let bitmap = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
                    let data = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
                    let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
                    try data!.write(to: directory.appendingPathComponent(name))
                }
            }
            return
        }
        #if PREVIEW
        let model = QueueModel()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 568, height: 558),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView, .resizable],
                              backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: Home(model: model))
        content.sizingOptions = []
        window.contentView = content
        window.orderBack(nil)
        func capture(_ name: String) throws {
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            let view = window.contentView!.superview!
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name + ".png"))
        }
        window.appearance = NSAppearance(named: .aqua)
        try capture("Home")
        model.text = "https://xhslink.cn/o/Example"
        let links = ShareLink.extract("https://xhslink.com/o/Example https://v.douyin.com/1234567/ BV17E411V7mB")
        model.items = [
            DownloadItem(input: links[0],state: .failed, detail: ClipError.blocked.message),
            DownloadItem(input: links[1],state: .transcribing, title: "测试视频.mp4", detail: "视频已保存 · 正在转写",progress: 0.43,file: directory),
            DownloadItem(input: links[2],state: .done,title:"视频下载和语音转写.mp4",detail:"视频与逐字稿已保存 · 3.7 MB",file: directory,transcript: directory)
        ]
        try capture("Queue")
        window.appearance = NSAppearance(named: .darkAqua)
        window.setContentSize(NSSize(width: 480, height: 488))
        try capture("Dark")
        window.orderOut(nil)
        #endif
    }
}
