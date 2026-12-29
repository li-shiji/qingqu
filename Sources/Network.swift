import Foundation
import os

enum Update {
    case resolved(ShareLink)
    case name(String)
    case progress(String, Double?)
}

typealias Report = @Sendable (Update) -> Void

private final class RequestGuard: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let site: Site
    let media: Bool
    let stopAtPost: Bool
    let report: @Sendable (Int64, Int64) -> Void
    // The session calls its delegate serially.
    private var lastUpdate = Date.distantPast
    private var redirects = 0
    private var active: CheckedContinuation<(URL, URLResponse), Error>?
    private var moved: URL?
    private var moveError: Error?

    // A delegate-backed task delivers byte progress, including when redirects
    // change the expected size. URLSession owns its file only until the callback.
    func download(_ request: URLRequest, using config: URLSessionConfiguration) async throws -> (URL, URLResponse) {
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)
        let started = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                active = continuation
                started.withLock { $0 = true }
                task.resume()
                if Task.isCancelled { task.cancel() }
            }
        } onCancel: {
            if started.withLock({ $0 }) { task.cancel() }
        }
    }

    init(site: Site, media: Bool = false, stopAtPost: Bool = false,
         report: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) {
        self.site = site
        self.media = media
        self.stopAtPost = stopAtPost
        self.report = report
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        redirects += 1
        guard redirects <= 9, let candidate = request.url, let url = URL.secure(candidate.absoluteString),
              site.accepts(url, media: media) else { completionHandler(nil); return }
        if stopAtPost, let link = ShareLink(url), !link.isShort { completionHandler(nil); return }
        var next = request
        next.url = url
        completionHandler(next)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("qingqu-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: file)
            moved = file
        } catch { moveError = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { active = nil }
        if let file = moved, let response = task.response, error == nil {
            active?.resume(returning: (file, response))
        } else {
            if let file = moved { try? FileManager.default.removeItem(at: file) }
            active?.resume(throwing: error ?? moveError ?? ClipError.invalid)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten bytes: Int64, totalBytesExpectedToWrite total: Int64) {
        if !media && bytes > 12_000_000 { downloadTask.cancel(); return }
        if Date().timeIntervalSince(lastUpdate) > 0.15 || bytes == total {
            lastUpdate = Date()
            report(bytes, total)
        }
    }
}

struct Network {
    static let phone = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
    static let desktop = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15"

    private let config: URLSessionConfiguration
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 24
        config.timeoutIntervalForResource = 7200
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.config = config
    }


    private func request(_ url: URL, mobile: Bool, referrer: String? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(mobile ? Self.phone : Self.desktop, forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referrer { request.setValue(referrer, forHTTPHeaderField: "Referer") }
        return request
    }

    private func check(_ response: URLResponse, site: Site, media: Bool = false) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse, let url = http.url,
              site.accepts(url, media: media) else { throw ClipError.unsupported }
        switch http.statusCode {
        case 200, 206: return http
        case 300...399: throw ClipError.unsupported
        case 401, 403, 412, 451: throw ClipError.blocked
        case 404, 410: throw ClipError("内容不存在或链接已过期，请重新复制。")
        case 429: throw ClipError("平台限制了请求频率，请稍后再试。")
        default: throw ClipError("平台暂时无法响应（HTTP \(http.statusCode)）。")
        }
    }

    func expand(_ link: ShareLink) async throws -> ShareLink {
        if !link.isShort { return link }
        let guarder = RequestGuard(site: link.site, stopAtPost: true)
        let req = request(link.url, mobile: link.site != .bili)
        let (temp, response) = try await guarder.download(req, using: config)
        defer { try? FileManager.default.removeItem(at: temp) }
        try Task.checkCancellation()
        if let http = response as? HTTPURLResponse, let base = http.url {
            let destination = http.value(forHTTPHeaderField: "Location").flatMap {
                URL(string: $0, relativeTo: base)?.absoluteString
            } ?? base.absoluteString
            if let url = URL.secure(destination), var full = ShareLink(url), full.site == link.site, !full.isShort {
                if full.site == .bili, link.part > 1, full.part == 1, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "p" } + [URLQueryItem(name: "p", value: "\(link.part)")]
                    if let final = parts.url, let updated = ShareLink(final) { full = updated }
                }
                return full
            }
        }
        throw ClipError.expired
    }

    private func page(_ url: URL, site: Site, mobile: Bool, referrer: String? = nil) async throws -> Data {
        guard site.accepts(url) else { throw ClipError.unsupported }
        var req = request(url, mobile: mobile, referrer: referrer)
        req.timeoutInterval = 15
        let (file, response) = try await RequestGuard(site: site).download(req, using: config)
        defer { try? FileManager.default.removeItem(at: file) }
        try Task.checkCancellation()
        let http = try check(response, site: site)
        if let path = http.url?.path, path.hasPrefix("/404") || path.hasPrefix("/login") || path.hasPrefix("/website-login") {
            throw ClipError.blocked
        }
        let length = (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard length > 0, length < 12_000_000 else { throw ClipError.blocked }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    func resolve(_ link: ShareLink) async throws -> (Movie, BiliInfo?) {
        guard let id = link.id else { throw ClipError.expired }
        if link.site == .bili {
            let key = id.hasPrefix("av") ? "aid=" + id.dropFirst(2) : "bvid=" + id
            let address = URL(string: "https://api.bilibili.com/x/web-interface/view?\(key)")!
            let info: BiliInfo
            do {
                let data = try await page(address, site: .bili, mobile: false, referrer: link.site.home)
                let view = PageParser.object(data)
                guard view.number("code") == 0 else { throw ClipError.blocked }
                info = try BiliInfo(view.child("data"), part: link.part)
            } catch {
                try Task.checkCancellation()
                let html = String(decoding: try await page(link.pageURL, site: .bili, mobile: false), as: UTF8.self)
                let initial = PageParser.state(in: html, name: "__INITIAL_STATE__")
                info = try BiliInfo(initial.child("videoData"), part: link.part)
                let playback = PageParser.state(in: html, name: "__playinfo__")
                if initial.number("p") == link.part, initial.string("cid") == info.cid,
                   let result = try? info.movie(playback) { return (result, info) }
            }
            do {
                return (try await biliPlayback(info, single: false), info)
            } catch {
                try Task.checkCancellation()
                return (try await biliPlayback(info, single: true), nil)
            }
        }
        let data = try await page(link.pageURL, site: link.site, mobile: link.site == .douyin || link.url.path.contains("discovery/item"))
        let html = String(decoding: data, as: UTF8.self)
        return (try PageParser.redOrDouyin(html, link: link), nil)
    }

    func biliPlayback(_ info: BiliInfo, single: Bool) async throws -> Movie {
        let data = try await page(info.playbackURL(single: single), site: .bili, mobile: false, referrer: info.referrer)
        return try info.movie(PageParser.object(data))
    }

    func fetch(_ urls: [URL], movie: Movie, to path: URL, phase: String, span: ClosedRange<Double>,
               report: @escaping Report) async throws {
        var lastError: Error = ClipError.noMedia
        for (index, url) in urls.prefix(5).enumerated() {
            try Task.checkCancellation()
            guard movie.site.accepts(url, media: true) else { continue }
            var req = request(url, mobile: movie.site == .douyin, referrer: movie.referrer)
            req.setValue("bytes=0-", forHTTPHeaderField: "Range")
            req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let label = index > 0 ? "尝试备用地址" : phase
            report(.progress(label, span.lowerBound))
            let guarder = RequestGuard(site: movie.site, media: true) { bytes, total in
                let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                let fraction = total > 0 ? min(1, Double(bytes) / Double(total)) : nil
                report(.progress(phase + " · " + size, fraction.map { span.lowerBound + $0 * (span.upperBound - span.lowerBound) }))
            }
            do {
                let (file, response) = try await guarder.download(req, using: config)
                defer { try? FileManager.default.removeItem(at: file) }
                try Task.checkCancellation()
                let http = try check(response, site: movie.site, media: true)
                let mime = http.mimeType ?? ""
                let length = Int64((try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
                guard !mime.hasPrefix("text/"), !mime.contains("json"), length > 32,
                      http.expectedContentLength <= 0 || http.expectedContentLength == length else {
                    throw ClipError.invalid
                }
                if http.statusCode == 206 {
                    let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                    guard let total = range.capture(#"(?i)^bytes\s+0-\d+/(\d+)$"#), Int64(total) == length
                    else { throw ClipError.invalid }
                }
                let fileHandle = try FileHandle(forReadingFrom: file)
                let head = try fileHandle.read(upToCount: 64) ?? Data()
                try? fileHandle.close()
                guard head.range(of: Data("ftyp".utf8)) != nil else { throw ClipError.invalid }
                try FileManager.default.moveItem(at: file, to: path)
                return
            } catch {
                try Task.checkCancellation()
                if error is CocoaError { throw error }
                lastError = error
            }
        }
        throw lastError
    }
}
