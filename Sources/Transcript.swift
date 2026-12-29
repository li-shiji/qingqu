import AVFoundation
import Foundation
import Speech

enum TranscriptLanguage: String, CaseIterable, Identifiable, Sendable {
    case mandarin = "zh-CN"
    case cantonese = "zh-HK"
    case english = "en-US"

    var id: String { rawValue }
    var name: String {
        switch self {
        case .mandarin: return "普通话"
        case .cantonese: return "粤语"
        case .english: return "英语"
        }
    }
}

enum Transcript {
    typealias Progress = @Sendable (String, Double?) -> Void

    static var available: Bool {
        if #available(macOS 26.0, *) { return SpeechTranscriber.isAvailable }
        return false
    }

    // Preserve words, including repetitions. Only tidy whitespace and paragraph breaks.
    static func format(_ parts: [String]) -> String {
        var paragraphs = [String]()
        var paragraph = ""
        for part in parts {
            let value = part.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                .replacingOccurrences(of: #"\s+([，。、！？；：,.!?;:])"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"(?<=\p{Han})\s+(?=\p{Han})"#, with: "", options: .regularExpression)
            guard !value.isEmpty else { continue }
            if !paragraph.isEmpty {
                let last = paragraph.last!
                if "。！？?!.".contains(last) || paragraph.count >= 100 {
                    paragraphs.append(paragraph)
                    paragraph = ""
                } else if last.isASCII, value.first?.isASCII == true, !",.!?;:".contains(value.first!) {
                    paragraph += " "
                }
            }
            paragraph += value
        }
        if !paragraph.isEmpty { paragraphs.append(paragraph) }
        return paragraphs.joined(separator: "\n\n")
    }

    static func write(_ text: String, nextTo file: URL) throws -> URL {
        guard !text.trimmed.isEmpty else { throw ClipError("未识别到人声，请检查视频或语种") }
        let folder = file.deletingLastPathComponent()
        let base = file.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        let scratch = folder.appendingPathComponent(".qingqu-\(UUID().uuidString).tmp")
        try Data((text + "\n").utf8).write(to: scratch, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: scratch) }
        for i in 1...10000 {
            try Task.checkCancellation()
            let title = i == 1 ? base : "\(base) (\(i))"
            let output = folder.appendingPathComponent(title + ".txt")
            do {
                try fm.moveItem(at: scratch, to: output)
                return output
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw ClipError("同名文稿过多，请整理保存文件夹")
    }

    static func generate(for file: URL, language: TranscriptLanguage, report: @escaping Progress) async throws -> URL {
        guard #available(macOS 26.0, *), available else {
            throw ClipError("本地转写需要支持语音识别的 macOS 26 或更新版本")
        }
        try Task.checkCancellation()
        guard file.isFileURL, FileManager.default.isReadableFile(atPath: file.path) else {
            throw ClipError("找不到原视频，文件可能已移动")
        }
        let asset = AVURLAsset(url: file)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw ClipError("视频没有音轨") }
        let audio: AVAudioFile
        do { audio = try AVAudioFile(forReading: file) }
        catch { throw ClipError("无法读取视频音轨") }
        let duration = Double(audio.length) / audio.processingFormat.sampleRate
        guard duration.isFinite, duration > 0 else { throw ClipError("音轨为空") }

        report("准备\(language.name)识别", nil)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language.rawValue)) else {
            throw ClipError("系统不支持\(language.name)转写")
        }
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        try await prepare(module, report: report)
        try Task.checkCancellation()
        report("正在转写\(language.name)", nil)
        let content = try await recognize(audio: audio, duration: duration, module: module, report: report)
        try Task.checkCancellation()
        guard !content.isEmpty else { throw ClipError("未识别到人声，请检查视频或语种") }
        report("保存逐字稿", 0.99)
        return try write(content, nextTo: file)
    }

    @available(macOS 26.0, *)
    private static func prepare(_ module: SpeechTranscriber, report: @escaping Progress) async throws {
        if await AssetInventory.status(forModules: [module]) == .installed { return }
        do {
            try Task.checkCancellation()
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]),
               await AssetInventory.status(forModules: [module]) != .installed {
                report("准备系统语音资源，首次可能需要下载", nil)
                try Task.checkCancellation()
                try await withTaskCancellationHandler {
                    try await request.downloadAndInstall()
                } onCancel: {
                    request.progress.cancel()
                }
            }
        } catch {
            try Task.checkCancellation()
            throw ClipError("系统语音资源未就绪，请联网后重试")
        }
    }

    @available(macOS 26.0, *)
    private static func recognize(audio: AVAudioFile, duration: Double, module: SpeechTranscriber,
                                  report: @escaping Progress) async throws -> String {
        let analyzer = SpeechAnalyzer(modules: [module], options: .init(priority: .utility, modelRetention: .whileInUse))
        let reader = Task(priority: .utility) { () throws -> String in
            var parts = [String]()
            for try await result in module.results {
                try Task.checkCancellation()
                guard result.isFinal else { continue }
                parts.append(String(result.text.characters))
                let time = result.range.end.seconds
                if time.isFinite { report("正在转写", min(0.98, max(0, time / duration))) }
            }
            return format(parts)
        }
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                guard let last = try await analyzer.analyzeSequence(from: audio) else {
                    throw ClipError("未识别到人声，请检查视频或语种")
                }
                try Task.checkCancellation()
                try await analyzer.finalizeAndFinish(through: last)
                let result = try await reader.value
                try Task.checkCancellation()
                return result
            } catch {
                reader.cancel()
                await analyzer.cancelAndFinishNow()
                _ = await reader.result
                try Task.checkCancellation()
                if let error = error as? ClipError { throw error }
                throw ClipError("本地语音识别失败，可重试转写")
            }
        } onCancel: {
            reader.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}
