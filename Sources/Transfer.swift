import AVFoundation
import Foundation

enum Transfer {
    static func save(_ link: ShareLink, to folder: URL, prepared: Movie? = nil, withText: Bool = false,
                     report: @escaping Report) async throws -> URL {
        let network = Network()
        let movie: Movie
        let info: BiliInfo?
        if let prepared {
            movie = prepared
            info = nil
        } else {
            report(.progress(link.isShort ? "展开短链接" : "正在解析", nil))
            let expanded = try await network.expand(link)
            report(.resolved(expanded))
            report(.progress("正在解析", nil))
            (movie, info) = try await network.resolve(expanded)
        }
        try Task.checkCancellation()
        report(.name(movie.title))
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let work = folder.appendingPathComponent(".qingqu-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let output = work.appendingPathComponent("output.mp4")
        if movie.audio.isEmpty {
            try await network.fetch(movie.video, movie: movie, to: output, phase: "正在下载", span: 0...1, report: report)
            try await validate(output, audio: false)
        } else {
            do {
                let video = work.appendingPathComponent("video.mp4")
                let audio = work.appendingPathComponent("audio.m4a")
                try await network.fetch(movie.video, movie: movie, to: video, phase: "下载画面", span: 0...0.80, report: report)
                try await network.fetch(movie.audio, movie: movie, to: audio, phase: "下载声音", span: 0.80...0.96, report: report)
                report(.progress("合并音视频", 0.97))
                try await merge(video, audio, to: output)
                try await validate(output, audio: true)
            } catch {
                try Task.checkCancellation()
                guard let info, !(error is CocoaError) else { throw error }
                try? fm.removeItem(at: output)
                report(.progress("尝试兼容格式", nil))
                let alternate = try await network.biliPlayback(info, single: true)
                guard alternate.audio.isEmpty else { throw ClipError.merge }
                try await network.fetch(alternate.video, movie: alternate, to: output, phase: "下载兼容格式", span: 0...1, report: report)
                try await validate(output, audio: true)
            }
        }
        try Task.checkCancellation()
        return try publish(output, stem: movie.title, in: folder, withText: withText)
    }

    static func publish(_ source: URL, stem: String, in folder: URL, withText: Bool = false) throws -> URL {
        let safe = stem.fileStem
        for n in 1...10000 {
            let name = n == 1 ? safe : "\(safe) (\(n))"
            if withText, FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".txt").path) { continue }
            let destination = folder.appendingPathComponent(name + ".mp4")
            do {
                try FileManager.default.moveItem(at: source, to: destination)
                return destination
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw ClipError("同名文件过多，请更换保存位置。")
    }

    static func validate(_ file: URL, audio: Bool) async throws {
        let asset = AVURLAsset(url: file)
        let duration = try await asset.load(.duration)
        let videos = try await asset.loadTracks(withMediaType: .video)
        guard duration.seconds.isFinite, duration.seconds > 0, !videos.isEmpty else { throw ClipError.invalid }
        if audio {
            let sounds = try await asset.loadTracks(withMediaType: .audio)
            if sounds.isEmpty { throw ClipError.merge }
        }
    }

    static func merge(_ video: URL, _ audio: URL, to file: URL) async throws {
        let composition = AVMutableComposition()
        var pictureDuration = CMTime.invalid
        for (url, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
            try Task.checkCancellation()
            let asset = AVURLAsset(url: url)
            guard let source = try await asset.loadTracks(withMediaType: type).first,
                  let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw ClipError.merge }
            var range = try await source.load(.timeRange)
            guard range.duration.seconds.isFinite, range.duration.seconds > 0 else { throw ClipError.merge }
            if type == .video {
                track.preferredTransform = try await source.load(.preferredTransform)
                pictureDuration = range.duration
            } else {
                range.duration = CMTimeMinimum(range.duration, pictureDuration)
            }
            try track.insertTimeRange(range, of: source, at: .zero)
        }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(.mp4) else { throw ClipError.merge }
        session.shouldOptimizeForNetworkUse = true
        try Task.checkCancellation()
        if #available(macOS 15.0, *) {
            try await session.export(to: file, as: .mp4)
        } else {
            session.outputURL = file
            session.outputFileType = .mp4
            await session.export()
            guard session.status == .completed else { throw ClipError.merge }
        }
        try Task.checkCancellation()
    }
}
