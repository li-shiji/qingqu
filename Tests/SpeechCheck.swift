import Foundation

@main struct SpeechCheck {
    @MainActor
    static func main() async throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        let sources = ["mandarin", "long", "silent", "mute"]
        let model = QueueModel()
        let link = ShareLink.extract("BV17E411V7mB")[0]
        let local = dir.appendingPathComponent("speech-" + UUID().uuidString)
        try fm.createDirectory(at: local, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: local) }
        for name in sources {
            let clip = local.appendingPathComponent(name + ".mp4")
            try fm.copyItem(at: dir.appendingPathComponent(name + ".mp4"), to: clip)
            model.items.append(DownloadItem(input: link, state: .done, title: name, file: clip, size: "测试"))
        }
        model.language = .mandarin
        let files = model.items
        for item in files { model.transcribe(item.id) }
        guard model.items[0].state == .transcribing, model.items[1].state == .waitingForText else { exit(2) }
        model.cancel(files[1].id)
        precondition(model.items[1].state == .done && model.items[1].file != nil)
        model.transcribe(files[1].id)
        for _ in 0..<1000 where model.busy { try await Task.sleep(for: .milliseconds(100)) }
        guard !model.busy else { print("转写超时"); exit(3) }
        for item in model.items {
            print(item.title, item.detail)
            guard item.state == .done, fm.fileExists(atPath: item.file!.path) else { exit(4) }
        }
        guard let short = model.items[0].transcript, let long = model.items[1].transcript,
              model.items[2].textError, model.items[3].textError else { exit(5) }
        let text = try String(contentsOf: short, encoding: .utf8)
        let longer = try String(contentsOf: long, encoding: .utf8)
        print("短视频", text, "长视频字数", longer.count)
        guard text.contains("视频下载"), longer.count > 250 else { exit(6) }
        let cancellation = Task { try await Transcript.generate(for: files[1].file!, language: .mandarin) { _, _ in } }
        try await Task.sleep(for: .milliseconds(100))
        cancellation.cancel()
        do { _ = try await cancellation.value; exit(7) } catch is CancellationError {}
        let results = try fm.contentsOfDirectory(atPath: local.path)
        guard results.filter({ $0.hasSuffix(".txt") }).sorted() == ["long.txt", "mandarin.txt"],
              results.count == sources.count + 2 else { exit(8) }
        print("转写、无音轨、无人声、取消、补写、文件保留检查通过")
    }
}
