import Foundation

enum Site: String, CaseIterable {
    case red = "小红书", douyin = "抖音", bili = "B 站"

    var domains: [String] {
        switch self {
        case .red: return ["xiaohongshu.com", "xhslink.com", "xhslink.cn", "rednote.com"]
        case .douyin: return ["douyin.com", "iesdouyin.com"]
        case .bili: return ["bilibili.com", "b23.tv", "bili2233.cn"]
        }
    }

    var mediaDomains: [String] {
        switch self {
        case .red: return ["xhscdn.com", "xhscdn.net", "xiaohongshu.com", "xhs-cdn.com", "rednote.com"]
        case .douyin:
            return ["douyin.com", "iesdouyin.com", "snssdk.com", "douyinvod.com", "idouyinvod.com",
                    "douyincdn.com", "douyinpic.com", "bytecdn.cn", "byteimg.com",
                    "bytedance.com", "bdxiguaimg.com", "ixigua.com", "zjcdn.com"]
        case .bili: return ["bilivideo.com", "bilivideo.cn", "bilibili.com", "biliapi.net", "hdslb.com"]
        }
    }

    var home: String {
        switch self {
        case .red: return "https://www.xiaohongshu.com/"
        case .douyin: return "https://www.douyin.com/"
        case .bili: return "https://www.bilibili.com/"
        }
    }

    func accepts(_ url: URL, media: Bool = false) -> Bool {
        guard let host = url.host?.lowercased(), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
        return (media ? mediaDomains : domains).contains {
            host == $0 || host.hasSuffix("." + $0)
        }
    }
}

extension String {
    func capture(_ pattern: String, group: Int = 1) -> String? {
        guard let exp = try? NSRegularExpression(pattern: pattern),
              let match = exp.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let range = Range(match.range(at: group), in: self) else { return nil }
        return String(self[range])
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var fileStem: String {
        let illegal = CharacterSet(charactersIn: "/:\\\n\r\t?*\"<>|").union(.controlCharacters)
        let cleaned = components(separatedBy: illegal).joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        var size = 0
        let result = String(cleaned.prefix { char in
            size += char.utf8.count
            return size <= 180
        }).trimmed
        return result.isEmpty ? "视频" : result
    }
}

extension URL {
    static func secure(_ value: String) -> URL? {
        var value = value.trimmed.replacingOccurrences(of: "&amp;", with: "&")
        if value.hasPrefix("//") { value = "https:" + value }
        if value.lowercased().hasPrefix("http://") { value = "https://" + value.dropFirst(7) }
        guard let url = URL(string: value), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }

    func query(_ name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems?.first {
            $0.name == name
        }?.value
    }
}

struct ShareLink: Hashable {
    let url: URL
    let site: Site
    let id: String?
    let part: Int
    var isShort: Bool { id == nil }

    var key: String { "\(site.rawValue):\(id ?? url.absoluteString):\(part)" }
    var label: String {
        if let id { return id + (part > 1 ? " · P\(part)" : "") }
        return (url.host ?? "") + url.path
    }

    init?(_ url: URL) {
        guard let site = Site.allCases.first(where: { $0.accepts(url) }),
              let host = url.host?.lowercased() else { return nil }
        self.site = site
        self.url = url
        let path = url.path
        var page = 1
        var identifier: String?
        var short = false
        switch site {
        case .red:
            short = ["xhslink.com", "www.xhslink.com", "xhslink.cn", "www.xhslink.cn"].contains(host)
            identifier = path.capture(#"(?i)^/(?:explore|discovery/item|item|user/profile/[a-z0-9]+)/([a-f0-9]{24})(?:/|$)"#)
        case .douyin:
            short = host == "v.douyin.com"
            for field in ["modal_id", "aweme_id", "item_ids", "vid"] {
                if let id = url.query(field)?.capture(#"^([0-9]{8,24})$"#) {
                    identifier = id
                    break
                }
            }
            if identifier == nil {
                identifier = path.capture(#"^/(?:share/)?(?:video|note|slides)/([0-9]{8,24})(?:/|$)"#)
            }
        case .bili:
            short = ["b23.tv", "www.b23.tv", "bili2233.cn", "bili.bilibili.com"].contains(host)
            identifier = path.capture(#"(?i)^/(?:video/)?(BV[0-9a-z]{10}|av[0-9]+)(?:/|$)"#)
                ?? url.query("bvid")?.capture(#"(?i)^(BV[0-9a-z]{10})$"#)
            if let code = identifier {
                identifier = (code.lowercased().hasPrefix("av") ? "av" : "BV") + code.dropFirst(2)
            }
            if let p = url.query("p"), let n = Int(p), n > 0 { page = n }
        }
        guard identifier != nil || (short && path.count > 1) else { return nil }
        self.part = page
        self.id = identifier
    }

    var webURL: URL {
        guard let id else { return url }
        switch site {
        case .red:
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
            components.host = "www.xiaohongshu.com"
            components.path = "/explore/" + id
            return components.url ?? url
        case .douyin: return URL(string: "https://www.douyin.com/video/\(id)")!
        case .bili: return URL(string: "https://www.bilibili.com/video/\(id)/?p=\(part)")!
        }
    }

    var pageURL: URL {
        guard let id else { return url }
        switch site {
        case .red: return url
        case .douyin: return URL(string: "https://www.iesdouyin.com/share/video/\(id)/")!
        case .bili: return webURL
        }
    }

    private static let pattern: NSRegularExpression = {
        let sites = Site.allCases.flatMap(\.domains).map(NSRegularExpression.escapedPattern).joined(separator: "|")
        let domain = #"(?<![a-z0-9./@-])(?=(?:[a-z0-9-]+\.){0,3}(?:\#(sites))/)"#
        let body = #"[^\s<>\"'，。；、！？【】（）《》「」『』〖〗\u4e00-\u9fff\x{1F000}-\x{1FAFF}]+"#
        let code = #"(?<![a-z0-9])(?:BV[a-z0-9]{10}|av[0-9]{3,15})(?![a-z0-9])"#
        return try! NSRegularExpression(pattern: "(?i)(?:https?://|\(domain))\(body)|\(code)")
    }()

    static func extract(_ text: String) -> [ShareLink] {
        var seen = Set<String>()
        var links: [ShareLink] = []
        let trim = CharacterSet(charactersIn: ".,!;:)]}，。#~…")
        pattern.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
            guard let match, let range = Range(match.range, in: text) else { return }
            var raw = String(text[range]).trimmingCharacters(in: trim)
            if !raw.contains("://") {
                raw = raw.contains("/") ? "https://" + raw : "https://www.bilibili.com/video/" + raw
            }
            guard let url = URL.secure(raw), let link = ShareLink(url),
                  seen.insert(link.key).inserted else { return }
            links.append(link)
        }
        return links
    }
}

struct ClipError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }

    static let blocked = ClipError("请重新复制分享链接，或点「网页辅助」确认能否播放。")
    static let expired = ClipError("短链接已失效，请重新复制完整的视频链接。")
    static let pictures = ClipError("这是图文内容，请换一条视频链接。")
    static let noMedia = ClipError("没有找到可保存的 MP4 视频，请换一条视频链接。")
    static let invalid = ClipError("媒体文件不完整或格式不支持，请重试。")
    static let unsupported = ClipError("链接跳转到了不支持的地址。")
    static let merge = ClipError("音视频合并失败，请重试或更换视频。")
    static let wrongPart = ClipError("找不到指定的分集，请检查链接中的 p 参数。")
}

func friendlyError(_ error: Error) -> String {
    if let error = error as? ClipError { return error.message }
    if let error = error as? URLError {
        switch error.code {
        case .timedOut: return "连接超时，请检查网络后重试。"
        case .notConnectedToInternet, .networkConnectionLost: return "网络已断开，请联网后重试。"
        case .cannotCreateFile, .cannotWriteToFile, .cannotMoveFile: return "无法写入，请检查磁盘空间和保存位置。"
        default: return "连接平台失败，请检查网络后重试（\(error.errorCode)）。"
        }
    }
    if let error = error as? CocoaError {
        if error.code == .fileWriteOutOfSpace { return "磁盘空间不足，请更改保存位置。" }
        return "无法读写文件，请检查保存位置及权限。"
    }
    return "处理失败，请重试或更换链接。"
}
