import Foundation

typealias Object = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func child(_ path: String...) -> Object {
        path.reduce(self) { $0[$1] as? Object ?? [:] }
    }

    func list(_ field: String) -> [Object] { self[field] as? [Object] ?? [] }

    func string(_ field: String) -> String {
        if let value = self[field] as? String { return value.trimmed }
        return (self[field] as? NSNumber)?.stringValue ?? ""
    }

    func number(_ field: String) -> Int { Int(string(field)) ?? 0 }
}

struct Movie {
    let title: String
    let site: Site
    let video: [URL]
    let audio: [URL]
    let referrer: String

    init(_ title: String, site: Site, urls: [String], audio: [String] = [], referrer: String? = nil) throws {
        func accepted(_ strings: [String]) -> [URL] {
            var seen = Set<URL>()
            return strings.compactMap(URL.secure).filter {
                site.accepts($0, media: true) && !["m3u8", "mpd", "flv"].contains($0.pathExtension.lowercased())
                    && seen.insert($0).inserted
            }
        }
        self.title = title.fileStem
        self.site = site
        self.video = accepted(urls)
        self.audio = accepted(audio)
        self.referrer = referrer ?? site.home
        guard !video.isEmpty, audio.isEmpty || !self.audio.isEmpty else { throw ClipError.noMedia }
    }
}

enum PageParser {
    static func object(_ data: Data) -> Object {
        (try? JSONSerialization.jsonObject(with: data)) as? Object ?? [:]
    }

    // Read a single object literal without running any scripts from the page.
    static func state(in html: String, name: String) -> Object {
        let prefix = #"(?:window\s*\.\s*)?"# + NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*(?=\{)"#
        guard let match = html.range(of: prefix, options: .regularExpression) else { return [:] }
        let bytes = Array(html[match.upperBound...].utf8)
        var inString = false, escaped = false, depth = 0, i = 0
        var json = Data()
        json.reserveCapacity(min(bytes.count, 1_000_000))
        let replacements = ["undefined", "NaN", "new Set([])", "new Map([])", "new Set()", "new Map()"].map { Array($0.utf8) }
        while i < bytes.count {
            let b = bytes[i]
            if inString {
                if escaped { escaped = false }
                else if b == 92 { escaped = true }
                else if b == 34 { inString = false }
            } else {
                if b == 34 { inString = true }
                else if b == 123 { depth += 1 }
                else if b == 125 { depth -= 1 }
                else if b == 117 || b == 78 || b == 110,
                        let token = replacements.first(where: { bytes[i...].starts(with: $0) }) {
                    json.append(contentsOf: "null".utf8)
                    i += token.count
                    continue
                }
            }
            json.append(b)
            i += 1
            if depth == 0 { return object(json) }
        }
        return [:]
    }

    static func red(_ state: Object, id: String) throws -> Movie {
        let notes = state.child("note", "noteDetailMap")
        let options = [notes.child(id, "note"), state.child("noteData", "data", "noteData"),
                       state.child("noteData", "data", "note"), state.child("noteData", "data"), state.child("note")]
        guard let note = options.first(where: {
            let key = $0.string("noteId")
            return (key.isEmpty || key == id) && ($0["video"] != nil || $0["type"] != nil)
        }) else { throw ClipError.blocked }
        if note.string("type") == "normal" { throw ClipError.pictures }
        let video = note.child("video")
        let stream = video.child("media", "stream")
        var urls = [String]()
        for codec in ["h264", "h265", "av1"] {
            let streams = stream.list(codec).sorted { lhs, rhs in
                (lhs.number("height"), lhs.number("avgBitrate")) > (rhs.number("height"), rhs.number("avgBitrate"))
            }
            for variant in streams {
                urls.append(variant.string("masterUrl"))
                urls += variant["backupUrls"] as? [String] ?? []
            }
        }
        urls += [video.string("url"), video.string("masterUrl")]
        let title = [note.string("title"), note.string("desc"), "小红书 \(id)"].first { !$0.isEmpty }!
        return try Movie(title, site: .red, urls: urls)
    }

    static func douyin(_ state: Object, id: String) throws -> Movie {
        var items = [state.child("aweme_detail"), state.child("awemeDetail")]
        for value in state.child("loaderData").values {
            guard let page = value as? Object else { continue }
            items += page.child("videoInfoRes").list("item_list")
            items += page.child("videoInfoRes").list("itemList")
        }
        guard let item = items.first(where: { $0.string("aweme_id") == id || $0.string("awemeId") == id }) else {
            throw ClipError.blocked
        }
        if !item.list("images").isEmpty || !item.list("image_infos").isEmpty { throw ClipError.pictures }
        let video = item.child("video")
        var urls = [String]()
        for entry in video.list("bit_rate").sorted(by: { $0.number("bit_rate") > $1.number("bit_rate") }) + [video] {
            for key in ["play_addr", "play_addr_h264", "playAddr", "download_addr"] {
                let address = entry.child(key)
                urls += address["url_list"] as? [String] ?? address["urlList"] as? [String] ?? []
                if let list = entry[key] as? [Object] { urls += list.map { $0.string("src") } }
            }
        }
        let title = item.string("desc")
        return try Movie(title.isEmpty ? "抖音 \(id)" : title, site: .douyin, urls: urls,
                         referrer: "https://www.iesdouyin.com/")
    }

    static func redOrDouyin(_ html: String, link: ShareLink) throws -> Movie {
        guard let id = link.id else { throw ClipError.expired }
        let data = state(in: html, name: link.site == .red ? "__INITIAL_STATE__" : "_ROUTER_DATA")
        do {
            if link.site == .red { return try red(data, id: id) }
            return try douyin(data, id: id)
        } catch {
            if (error as? ClipError)?.message == ClipError.pictures.message { throw error }
            let meta = #"(?i)<meta\s+[^>]*(?:property|name)=["']og:video(?::(?:url|secure_url))?["'][^>]*content=["']([^"']+)"#
            guard let src = html.capture(meta), let url = URL.secure(src),
                  !link.site.accepts(url), link.site.accepts(url, media: true) else { throw error }
            let title = html.capture(#"(?i)<title[^>]*>([^<]+)</title>"#) ?? "\(link.site.rawValue) \(id)"
            return try Movie(title, site: link.site, urls: [src])
        }
    }
}

struct BiliInfo {
    let bvid: String
    let cid: String
    let title: String
    let part: Int
    var referrer: String { "https://www.bilibili.com/video/\(bvid)/" }

    init(_ metadata: Object, part: Int) throws {
        bvid = metadata.string("bvid")
        guard bvid.capture(#"^(BV[A-Za-z0-9]{10})$"#) != nil else { throw ClipError.blocked }
        self.part = part
        let pages = metadata.list("pages")
        var title = metadata.string("title")
        if title.isEmpty { title = bvid }
        if pages.isEmpty {
            guard part == 1 else { throw ClipError.wrongPart }
            cid = metadata.string("cid")
        } else {
            guard let page = pages.first(where: { $0.number("page") == part }) else { throw ClipError.wrongPart }
            cid = page.string("cid")
            if pages.count > 1 { title = "P\(part) " + title + " " + page.string("part") }
        }
        self.title = title
        guard cid.capture(#"^([0-9]+)$"#) != nil else { throw ClipError.blocked }
    }

    func playbackURL(single: Bool) -> URL {
        let flags = single ? "fnval=1&platform=html5&qn=64" : "fnval=4048&fourk=1&qn=80"
        return URL(string: "https://api.bilibili.com/x/player/playurl?bvid=\(bvid)&cid=\(cid)&\(flags)")!
    }

    func movie(_ playback: Object) throws -> Movie {
        let data = playback["data"] as? Object ?? playback
        guard playback.number("code") == 0, data.number("is_preview") == 0,
              data.number("is_drm") == 0 else { throw ClipError.blocked }
        let dash = data.child("dash")
        func addresses(_ track: Object) -> [String] {
            let first = [track.string("baseUrl"), track.string("base_url"), track.string("url")]
            let backups = track["backupUrl"] as? [String] ?? track["backup_url"] as? [String] ?? []
            return (first + backups).filter { !$0.isEmpty }
        }
        func score(_ track: Object) -> (Int, Int, Int) {
            let codec = track.string("codecs")
            return (track.number("id"), codec.hasPrefix("avc") ? 1 : 0, track.number("bandwidth"))
        }
        let videos = dash.list("video").filter { track in
            let codec = track.string("codecs")
            return codec.isEmpty || ["avc", "hev", "hvc"].contains(where: { codec.hasPrefix($0) })
        }.sorted { score($0) > score($1) }
        let audios = dash.list("audio").sorted { $0.number("bandwidth") > $1.number("bandwidth") }
        if let video = videos.first, let audio = audios.first, !addresses(audio).isEmpty {
            return try Movie(title, site: .bili, urls: addresses(video), audio: addresses(audio), referrer: referrer)
        }
        let direct = data.list("durl")
        if direct.count == 1, !data.string("format").contains("flv") {
            return try Movie(title, site: .bili, urls: addresses(direct[0]), referrer: referrer)
        }
        throw ClipError.noMedia
    }
}
