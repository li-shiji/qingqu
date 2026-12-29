import Foundation
import JavaScriptCore
import AVFoundation

@main
struct Checks {
    static var passed = 0
    static func check(_ value: Bool, _ test: String) {
        if !value { fatalError("未通过 " + test) }
        passed += 1
    }

    static func rejected(_ action: () throws -> Void, _ label: String) {
        do { try action() } catch { check(true, label); return }
        check(false, label)
    }

    @MainActor
    static func main() async throws {
        let id = "65ed389000000000001ff001"
        let page = "https://www.xiaohongshu.com/explore/\(id)?xsec_token=ABC%2Fxyz%3D&xsec_source=pc_share"
        let dyID = "7699633374436385898"
        let bv = "BV17E411V7mB"
        let mixed = """
        分享链接 (http://xhslink.com/o/XhSabc123)，点开 https://xhslink.cn/o/XhSabc123。 复制打开抖音 https://v.douyin.com/123abc-/；
        B站 https://www.bilibili.com/video/\(bv)/?p=2&from=home。另一个分集 \(bv)
        视频：https://www.douyin.com/user/abc?modal_id=\(dyID)，https://www.iesdouyin.com/share/video/\(dyID)/
        [笔记](\(page))。\(bv) 【测试】https://b23.tv/abc999
        """
        let links = ShareLink.extract(mixed)
        check(links.count == 8, "混合分享文案去重")
        check(links[0].url.absoluteString == "https://xhslink.com/o/XhSabc123", "短链 HTTPS")
        check(links[1].url.host == "xhslink.cn", "小红书 .cn")
        check(links[2].url.path == "/123abc-", "抖音短链")
        check(links[3].part == 2 && links[4].part == 1 && links[3].key != links[4].key, "分集去重")
        check(links[5].pageURL.path.contains(dyID), "抖音弹窗")
        check(links[6].webURL.absoluteString == page, "小红书保留分享参数")
        check(links[7].isShort && links[7].site == .bili, "B 站短链")
        check(ShareLink.extract("av34112")[0].id == "av34112", "AV 号")
        check(ShareLink.extract("xhslink.cn/o/Aa4fa🎉，v.douyin.com/AaDb/ b23.tv/7Abcd")[0].url.path == "/o/Aa4fa", "短链去除表情")
        check(ShareLink.extract("xhslink.cn/o/Aa4fa🎉，v.douyin.com/AaDb/ b23.tv/7Abcd").count == 3, "不带协议的链接")
        for invalid in ["https://douyin.com.fake.net/video/\(dyID)", "https://127.0.0.1/post", "https://www.xiaohongshu.com/user/profile/\(id)", "https://a@www.bilibili.com/video/\(bv)", "https://www.bilibili.com:8443/video/\(bv)", "https://www.douyin.com/user/123", "随便的文案"] {
            check(ShareLink.extract(invalid).isEmpty, "拒绝非作品或伪装链接")
        }
        let xhsClip = #"{"type":"video","title":"未定义 undefined 和 } {","video":{"media":{"stream":{"h264":[{"height":720,"masterUrl":"https://sns-video.xhscdn.com/small.mp4"},{"height":1080,"masterUrl":"http:\u002F\u002Fsns-video.xhscdn.com\u002Fmain.mp4","backupUrls":["https://cdn.xhscdn.net/main.mp4","https://example.org/trick"]}]}}}}"#
        let html = #"<script>window.__INITIAL_STATE__ = {"nil":undefined,"test":new Set([]),"note":{"noteDetailMap":{"\#(id)":{"note":\#(xhsClip)}}}}; alert(1)</script>"#
        let clip = try PageParser.redOrDouyin(html, link: links[6])
        check(clip.video.count == 3 && clip.video.first?.absoluteString == "https://sns-video.xhscdn.com/main.mp4", "小红书桌面画质、备用地址")
        check(clip.title.contains("undefined") && clip.title.contains("}"), "保留字符串")
        let mobile = #"<script>window.__INITIAL_STATE__={"noteData":{"data":{"noteData":\#(xhsClip)}}}</script>"#
        let mobileClip = try PageParser.redOrDouyin(mobile, link: links[6])
        check(mobileClip.video == clip.video, "小红书移动版")
        rejected({ _ = try PageParser.red(["note":["type":"normal"]], id: id) }, "图文笔记")
        rejected({ _ = try PageParser.redOrDouyin(html.replacingOccurrences(of: id, with: "other"), link: links[6]) }, "不误存推荐视频")
        let dy = #"<script>window._ROUTER_DATA = {"loaderData":{"video_layout":null,"video_(id)\u002Fpage":{"videoInfoRes":{"item_list":[{"aweme_id":"\#(dyID)","desc":"测试","video":{"play_addr":{"url_list":["https:\u002F\u002Faweme.snssdk.com\u002Faweme\u002Fv1\u002Fplaywm\u002F?video_id=123"]}}}]}}}};foo()</script>"#
        let dyClip = try PageParser.redOrDouyin(dy, link: links[5])
        check(dyClip.video[0].absoluteString == "https://aweme.snssdk.com/aweme/v1/playwm/?video_id=123", "抖音保留平台地址")
        let metadata: Object = ["bvid":bv,"title":"多分集","pages":[["page":1,"cid":1],["page":2,"part":"测试","cid":2]]]
        let info = try BiliInfo(metadata, part: 2)
        check(info.cid == "2" && info.title.hasPrefix("P2"), "分集定位")
        rejected({ _ = try BiliInfo(metadata,part: 3) }, "不存在的分集")
        let v: [Object] = [
            ["baseUrl":"https://a.bilivideo.com/720-hev.m4s","id":64,"codecs":"hev1"],
            ["base_url":"https://a.bilivideo.com/720-avc.m4s","id":64,"codecs":"avc1"],
            ["baseUrl":"https://a.bilivideo.com/480.m4s","id":32,"codecs":"avc1"]]
        let dash: Object = ["video":v, "audio":[["baseUrl":"https://a.bilivideo.com/audio.m4s"]]]
        let movie = try info.movie(["data":["dash":dash]])
        check(movie.video[0].path == "/720-avc.m4s" && movie.audio.count == 1, "DASH 音视频选择")
        let single = try info.movie(["data":["durl":[["url":"https://cdn.bilivideo.com/movie.mp4"]]]])
        check(single.audio.isEmpty && single.video.count == 1, "单文件兼容格式")
        rejected({ _ = try info.movie(["data":["is_drm":true,"dash":dash]]) }, "受保护内容")
        rejected({ _ = try Movie("a", site: .red, urls: ["file:///Users/test", "https://localhost/clip.mp4","https://xhscdn.com.evil.com/a.mp4"]) }, "限制媒体域名")
        check(".../a:b\\c".fileStem == "a b c" && String(repeating:"视",count:100).fileStem.utf8.count <= 180, "安全文件名")
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("test-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let file = temp.appendingPathComponent("original")
        try Data("first".utf8).write(to: file)
        let before = try Transfer.publish(file, stem: "视频", in: temp)
        try Data("second".utf8).write(to: file)
        let after = try Transfer.publish(file, stem: "视频", in: temp)
        let first = try Data(contentsOf: before)
        check(before != after && first == Data("first".utf8) && after.lastPathComponent == "视频 (2).mp4", "不覆盖现有文件")
        let firstText = try Transcript.write("之前的文稿", nextTo: before)
        let secondText = try Transcript.write("新文稿", nextTo: before)
        let original = try String(contentsOf: firstText, encoding: .utf8)
        check(original == "之前的文稿\n" && firstText.lastPathComponent == "视频.txt", "同名 TXT 和 UTF-8")
        check(firstText != secondText && secondText.lastPathComponent == "视频 (2).txt", "逐字稿保留已有文件")
        rejected({ _ = try Transcript.write("\n  ", nextTo: before) }, "不保存空文稿")
        check(Transcript.format(["开始 ，开始。", "我 们 继续！"]) == "开始，开始。\n\n我们继续！", "保留重复词并清理中文标点空格")
        check(Transcript.format(["The first","two words."]) == "The first two words.", "保留英文单词空格")
        try Data("test".utf8).write(to: temp.appendingPathComponent("已有.txt"))
        try Data("sample".utf8).write(to: file)
        let pair = try Transfer.publish(file, stem: "已有", in: temp, withText: true)
        check(pair.lastPathComponent == "已有 (2).mp4", "同时避开已经存在的同名 TXT")

        // Run the actual web-assist script with a local, synthetic page in the system JS engine.
        let js = JSContext()!
        js.evaluateScript("var window = this, location = { href: '\(page)', pathname: '/explore/\(id)' }; var document = {title:'测试',querySelectorAll:()=>[]};")
        js.evaluateScript("window.__INITIAL_STATE__={note:{noteDetailMap:{'\(id)':{note:\(xhsClip)}}}};")
        var result = js.evaluateScript(WebExtraction.script)!.toString()!
        let assisted = try WebExtraction.read(result, expected: links[6])
        check(assisted.video == clip.video, "网页辅助读取笔记")
        js.evaluateScript("""
        var innerHeight=500,innerWidth=900,getComputedStyle=v=>({visibility:"visible"});
        window.__INITIAL_STATE__={};
        document.querySelectorAll=()=>[{currentSrc:"https://cdn.xhscdn.com/v.mp4",querySelectorAll:()=>[],getBoundingClientRect:()=>({width:320,height:480,left:0,top:0,right:320,bottom:480})}];
        """)
        result = js.evaluateScript(WebExtraction.script)!.toString()!
        let direct = try WebExtraction.read(result, expected: links[6])
        check(direct.video.first?.path == "/v.mp4", "网页辅助读取播放器")
        rejected({ _ = try WebExtraction.read(result, expected: links[5]) }, "网页辅助隔离平台")
        print("通过 \(passed) 项离线检查")
    }
}
