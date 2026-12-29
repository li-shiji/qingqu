import AppKit
import SwiftUI

struct DownloadItem: Identifiable {
    enum State { case waiting, running, stopping, waitingForText, transcribing, stoppingText, done, failed, cancelled }
    let id = UUID()
    let input: ShareLink
    var resolved: ShareLink?
    var prepared: Movie?
    var state = State.waiting
    var title = ""
    var detail = "等待下载"
    var progress: Double?
    var file: URL?
    var language: TranscriptLanguage?
    var transcript: URL?
    var textError = false
    var size = ""
    var hasTextWork: Bool { state == .waitingForText || state == .transcribing || state == .stoppingText }
    var link: ShareLink { resolved ?? input }
    var finished: Bool { state == .done || state == .cancelled || state == .failed }
}

@MainActor
final class QueueModel: ObservableObject {
    @Published var text = ""
    @Published var items: [DownloadItem] = []
    @Published var message = ""
    @Published var folder: URL
    @Published var webItem: DownloadItem?
    @Published var autoTranscribe = Transcript.available && (UserDefaults.standard.object(forKey: "autoTranscribe") as? Bool ?? true) {
        didSet { UserDefaults.standard.set(autoTranscribe, forKey: "autoTranscribe") }
    }
    @Published var language = TranscriptLanguage(rawValue: UserDefaults.standard.string(forKey: "transcriptLocale") ?? "") ?? .mandarin {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "transcriptLocale") }
    }
    private var active: Task<Void, Never>?
    private var speechTask: Task<Void, Never>?
    private var lastMessage = UUID()
    private var onStopped: (() -> Void)?

    init() {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        folder = UserDefaults.standard.url(forKey: "saveFolder") ?? downloads.appendingPathComponent("轻取", isDirectory: true)
    }

    var folderName: String {
        let parent = folder.deletingLastPathComponent().lastPathComponent
        return (parent.isEmpty ? "" : (parent == "Downloads" ? "下载" : parent) + " / ") + folder.lastPathComponent
    }

    var busy: Bool { active != nil || speechTask != nil }
    var clearable: Bool { items.contains { $0.finished } }

    func inform(_ text: String) {
        let token = UUID()
        lastMessage = token
        message = text
        Task {
            try? await Task.sleep(for: .seconds(4))
            if token == lastMessage { message = "" }
        }
    }

    func paste() {
        guard let value = NSPasteboard.general.string(forType: .string)?.trimmed, !value.isEmpty else {
            inform("剪贴板中没有文字"); return
        }
        message = ""
        if text.trimmed.isEmpty { text = value }
        else { text += "\n" + value }
    }

    func enqueue() {
        let links = ShareLink.extract(text)
        guard !links.isEmpty else {
            inform("请粘贴视频分享链接或 BV 号"); return
        }
        let pending = Set(items.filter { !$0.finished }.map { $0.input.key })
        let new = links.filter { !pending.contains($0.key) }
        guard !new.isEmpty else { inform("这些视频已在下载列表中"); return }
        message = ""
        items += new.map { DownloadItem(input: $0, language: autoTranscribe ? language : nil) }
        text = ""
        runNext()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择视频保存位置"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.directoryURL = folder
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            UserDefaults.standard.set(url, forKey: "saveFolder")
            if active != nil { inform("从下一条视频起使用新位置") }
        }
    }

    func openFolder() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if !NSWorkspace.shared.open(folder) { inform("无法打开保存位置") }
        } catch { inform(friendlyError(error)) }
    }

    func show(_ file: URL, play: Bool) {
        guard FileManager.default.fileExists(atPath: file.path) else { inform("文件已被移动或删除"); return }
        if play {
            if !NSWorkspace.shared.open(file) { inform("没有找到能打开这个文件的应用") }
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        }
    }

    func copyText(_ file: URL) {
        guard let body = try? String(contentsOf: file, encoding: .utf8) else {
            inform("无法读取逐字稿，请检查文件"); return
        }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(body, forType: .string) {
            inform("已复制逐字稿")
        }
    }

    func clearFinished() { items.removeAll(where: \.finished) }

    func retry(_ id: UUID, prepared: Movie? = nil) {
        guard let i = index(id), items[i].finished, items[i].file == nil else { return }
        var item = items[i]
        item.prepared = prepared
        item.language = autoTranscribe ? language : nil
        item.progress = nil
        item.file = nil
        item.state = .waiting
        item.detail = "等待下载"
        items[i] = item
        runNext()
    }

    func cancel(_ id: UUID) {
        guard let i = index(id) else { return }
        if items[i].state == .transcribing {
            items[i].state = .stoppingText
            items[i].detail = "视频已保存 · 正在取消转写"
            speechTask?.cancel()
        } else if items[i].state == .waitingForText {
            items[i].state = .done
            items[i].detail = "视频已保存 · 已取消转写"
        } else if items[i].state == .running {
            items[i].state = .stopping
            items[i].detail = "正在取消"
            active?.cancel()
        } else if items[i].state != .stopping && items[i].state != .stoppingText {
            items.remove(at: i)
        }
    }

    func shutdown(_ action: @escaping () -> Void) {
        guard busy else { action(); return }
        onStopped = action
        active?.cancel()
        speechTask?.cancel()
    }

    private func advance() {
        if let stop = onStopped {
            if !busy { onStopped = nil; stop() }
            return
        }
        runText()
        runNext()
    }

    func transcribe(_ id: UUID) {
        guard let i = index(id), items[i].state == .done, items[i].file != nil else { return }
        items[i].language = language
        items[i].textError = false
        items[i].state = .waitingForText
        items[i].progress = nil
        items[i].detail = "视频已保存 · 等待转写"
        runText()
    }

    private func runText() {
        guard speechTask == nil, onStopped == nil,
              let i = items.firstIndex(where: { $0.state == .waitingForText }),
              let file = items[i].file, let selected = items[i].language else { return }
        let id = items[i].id
        items[i].state = .transcribing
        items[i].detail = "视频已保存 · 准备转写"
        speechTask = Task {
            do {
                let txt = try await Transcript.generate(for: file, language: selected) { [weak self] phase, fraction in
                    Task { @MainActor in
                        guard let self, let row = self.index(id), self.items[row].state == .transcribing else { return }
                        self.items[row].detail = "视频已保存 · " + phase
                        self.items[row].progress = fraction
                    }
                }
                if let row = index(id) {
                    items[row].transcript = txt
                    let size = items[row].size
                    items[row].detail = "视频与逐字稿已保存 · " + size
                }
            } catch {
                if let row = index(id) {
                    let reason = Task.isCancelled ? "已取消转写" : friendlyError(error)
                    items[row].detail = "视频已保存 · " + reason
                    items[row].textError = !Task.isCancelled
                }
            }
            if let row = index(id) {
                items[row].state = .done
                items[row].progress = nil
            }
            speechTask = nil
            advance()
        }
    }

    private func index(_ id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    private func apply(_ update: Update, to id: UUID) {
        guard let i = index(id), items[i].state == .running else { return }
        switch update {
        case .name(let name): items[i].title = name
        case .resolved(let link): items[i].resolved = link
        case .progress(let text, let progress):
            items[i].detail = text
            items[i].progress = progress
        }
    }

    private func runNext() {
        guard active == nil, onStopped == nil, let i = items.firstIndex(where: { $0.state == .waiting }) else { return }
        let item = items[i]
        let id = item.id
        let destination = folder
        items[i].state = .running
        items[i].detail = "准备下载"
        items[i].prepared = nil
        active = Task {
            do {
                let file = try await Transfer.save(item.input, to: destination, prepared: item.prepared, withText: item.language != nil) { [weak self] update in
                    Task { @MainActor in self?.apply(update, to: id) }
                }
                if let row = index(id) {
                    let length = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    let size = ByteCountFormatter.string(fromByteCount: Int64(length), countStyle: .file)
                    items[row].title = file.lastPathComponent
                    items[row].file = file
                    items[row].size = size
                    items[row].progress = nil
                    let shouldWrite = item.language != nil && !Task.isCancelled
                    items[row].state = shouldWrite ? .waitingForText : .done
                    items[row].detail = shouldWrite ? "视频已保存 · 等待转写" : "已保存 · " + size
                }
            } catch {
                if let row = index(id) {
                    items[row].state = Task.isCancelled ? .cancelled : .failed
                    items[row].detail = Task.isCancelled ? "已取消" : friendlyError(error)
                }
            }
            active = nil
            advance()
        }
    }
}
