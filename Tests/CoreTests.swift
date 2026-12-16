import XCTest
import ImageIO
import CoreGraphics
@testable import Multitab

final class PlatformsTests: XCTestCase {
    func testQuickEntry() {
        XCTAssertEqual(Platforms.parseQuickEntry("x:nasa", lastPlatform: .x), "https://x.com/search?q=from%3Anasa%20filter%3Amedia&f=live")
        XCTAssertEqual(Platforms.parseQuickEntry("ig:abc.def", lastPlatform: .x), "https://www.instagram.com/abc.def/")
        XCTAssertEqual(Platforms.parseQuickEntry("t nasa", lastPlatform: .x), "https://www.tumblr.com/nasa")
        XCTAssertEqual(Platforms.parseQuickEntry("bsky:alice", lastPlatform: .x), "https://bsky.app/profile/alice.bsky.social")
        XCTAssertEqual(Platforms.parseQuickEntry("tumblr:#art", lastPlatform: .x), "https://www.tumblr.com/tagged/art")
        XCTAssertEqual(Platforms.parseQuickEntry("@bob", lastPlatform: .threads), "https://www.threads.com/@bob")
        XCTAssertEqual(Platforms.parseQuickEntry("x", lastPlatform: .ig), "https://x.com/home")
        XCTAssertEqual(Platforms.parseQuickEntry("tg:mychannel", lastPlatform: .x), "https://web.telegram.org/k/#@mychannel")
        XCTAssertEqual(Platforms.parseQuickEntry("https://t.me/s/mychannel", lastPlatform: .x), "https://web.telegram.org/k/#@mychannel")
        XCTAssertEqual(Platforms.parseQuickEntry("instagram.com/abc", lastPlatform: .x), "https://instagram.com/abc")
        XCTAssertNil(Platforms.parseQuickEntry("zz:abc", lastPlatform: .x))
        XCTAssertNil(Platforms.parseQuickEntry("   ", lastPlatform: .x))
    }

    func testDetect() {
        XCTAssertEqual(Platforms.detect("https://www.x.com/a"), .x)
        XCTAssertEqual(Platforms.detect("https://staff.tumblr.com/post/1"), .tumblr)
        XCTAssertEqual(Platforms.detect("https://web.telegram.org/k/"), .tg)
        XCTAssertNil(Platforms.detect("https://example.com"))
    }

    func testGuessTitle() {
        XCTAssertEqual(Platforms.guessTitle(Platforms.xMediaUrl("nasa")), "@nasa")
        XCTAssertEqual(Platforms.guessTitle("https://bsky.app/profile/alice.bsky.social"), "@alice")
        XCTAssertEqual(Platforms.guessTitle("https://www.instagram.com/explore/tags/cat/"), "#cat")
        XCTAssertEqual(Platforms.guessTitle("https://web.telegram.org/k/#-100123", tgNames: ["-100123": "My group"]), "My group")
        XCTAssertEqual(Platforms.guessTitle("https://www.facebook.com/groups/12345/", fbNames: ["12345": "Cats"]), "Cats")
        XCTAssertEqual(Platforms.guessTitle("https://www.facebook.com/groups/12345/"), "Group 12345")
        XCTAssertEqual(Platforms.guessTitle("https://www.instagram.com/someone/"), "@someone")
    }

    func testMigrate() {
        XCTAssertEqual(Platforms.migrateTabUrl("https://x.com/nasa/media"), Platforms.xMediaUrl("nasa"))
        XCTAssertEqual(Platforms.migrateTabUrl("https://x.com/home/media"), "https://x.com/home/media")
    }

    func testTgWebUrl() {
        XCTAssertEqual(Platforms.tgWebUrl("https://t.me/+abcDEF"), "https://web.telegram.org/k/#?tgaddr=tg%3A%2F%2Fjoin%3Finvite%3DabcDEF")
        XCTAssertNil(Platforms.tgWebUrl("https://t.me/c/123/4"))
        XCTAssertEqual(Platforms.tgWebUrl("https://t.me/chan_name/42"), "https://web.telegram.org/k/#?tgaddr=tg%3A%2F%2Fresolve%3Fdomain%3Dchan_name%26post%3D42")
    }
}

final class FileNamingTests: XCTestCase {
    let utc = TimeZone(identifier: "UTC")!

    func testDefaultName() {
        let post = Post(platform: "x", postId: "1866123456789", user: "artist", date: 1_765_478_360_000, postUrl: "", media: [])
        let media = Media(id: "111", type: .photo, url: "https://pbs.twimg.com/media/GeAbCd?format=jpg&name=orig", ext: "jpg")
        let p = FileNaming.buildPath(post: post, media: media, index: 0, cfg: NameConfig(), timeZone: utc)
        XCTAssertEqual(p.folders, ["X", "artist"])
        XCTAssertEqual(p.base, "artist_2025-12-11_1866123456789_1")
        XCTAssertEqual(p.ext, "jpg")
    }

    func testTelegramPostIdAndSanitize() {
        let post = Post(platform: "tg", postId: "chan_42", user: "a/b:c", date: 0, postUrl: "", media: [])
        let media = Media(id: "chan_42_p0", type: .photo, url: "https://x/y/photo.jpg", ext: "jpg")
        let cfg = NameConfig(folderTemplate: "{platform}/{user}", nameTokens: ["postId", "origName"], nameSeparator: "-", dateFormat: "YYYYMMDD")
        let p = FileNaming.buildPath(post: post, media: media, index: 2, cfg: cfg, timeZone: utc)
        XCTAssertEqual(p.folders, ["Telegram", "a_b_c"])
        XCTAssertEqual(p.base, "42-photo")
    }

    func testDateFormat() {
        XCTAssertEqual(FileNaming.fmtDate(1_765_478_360_000, "DD-MM-YYYY", timeZone: utc), "11-12-2025")
        XCTAssertEqual(FileNaming.fmtTime(1_765_478_360_000, timeZone: utc), "183920")
    }
}

final class ModelTests: XCTestCase {
    func testWindowsStateDecodes() throws {
        let json = """
        {"version":1,"settings":{"lang":"en","theme":"dark","nameTokens":["user","date"],"maxActive":30,"media":{"type":"video"}},
         "accounts":[{"id":"default","name":""},{"id":"acc-1","name":"Work"}],
         "workspaces":[{"id":"w1","name":"Feeds","columns":"4","tabs":[
            {"id":"t1","url":"https://x.com/nasa/media","accountId":"acc-1","zoom":1.25,"tgPeer":"-100123","color":"#e5484d"},
            {"id":"t2","url":"https://bsky.app/profile/a","accountId":"gone","emoji":"⭐"},
            {"id":"t3"}
         ]}],
         "activeWorkspace":"nope","tgNames":{"-100123":"G"},"fbNames":{"123":"F"}}
        """
        let s = try JSONDecoder().decode(AppState.self, from: Data(json.utf8))
        XCTAssertEqual(s.settings.lang, "en")
        XCTAssertEqual(s.settings.nameTokens, ["user", "date"])
        XCTAssertEqual(s.settings.media.type, "video")
        XCTAssertEqual(s.workspaces[0].columns, 4)
        XCTAssertEqual(s.workspaces[0].tabs.count, 2, "tab không có url bị bỏ")
        XCTAssertEqual(s.workspaces[0].tabs[0].url, Platforms.xMediaUrl("nasa"))
        XCTAssertEqual(s.workspaces[0].tabs[0].tgPeer, "-100123")
        XCTAssertEqual(s.workspaces[0].tabs[1].accountId, "default", "tài khoản không còn → mặc định")
        XCTAssertEqual(s.activeWorkspace, "w1")
        XCTAssertEqual(s.tgNames["-100123"], "G")
        // Ghi ra rồi đọc lại
        let again = try JSONDecoder().decode(AppState.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(again.workspaces[0].tabs.map(\.id), ["t1", "t2"])
    }

    func testBackupParse() {
        let json = """
        {"app":"multitab-pc","kind":"backup","version":2,"workspaces":[{"name":"A","tabs":[{"url":"https://x.com/home"}]}],
         "history":[{"key":"x:1","platform":"x","file":"C:/a.jpg","ts":5},{"key":"bad"}]}
        """
        let f = Backup.parse(Data(json.utf8))
        XCTAssertNotNil(f)
        XCTAssertEqual(f?.tabCount, 1)
        XCTAssertEqual(f?.history.count, 1)
        XCTAssertNil(Backup.parse(Data("{}".utf8)))
    }

    func testPostDecodeLenient() throws {
        let json = """
        [{"platform":"x","postId":123,"user":"u","date":"1700000000000","media":[{"id":5,"type":"video","url":"https://v/a.mp4","w":"640","h":360},{"type":"photo"}]},
         {"platform":"x"}]
        """
        let list = try JSONDecoder().decode(LossyArray<Post>.self, from: Data(json.utf8)).items
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].postId, "123")
        XCTAssertEqual(list[0].media.count, 1)
        XCTAssertEqual(list[0].media[0].id, "5")
        XCTAssertEqual(list[0].media[0].w, 640)
    }
}

final class JSEngineTests: XCTestCase {
    func testBundleLoads() {
        let e = JSEngine(bundle: .main)
        XCTAssertNil(e.loadError, e.loadError ?? "")
        XCTAssertEqual(e.platformOfUrlSync("https://www.instagram.com/p/abc/"), "ig")
    }

    func testExtractXTimeline() {
        let body = """
        {"data":{"x":{"rest_id":"99","core":{"user_results":{"result":{"legacy":{"screen_name":"artist"}}}},
          "legacy":{"created_at":"Wed Dec 11 18:39:20 +0000 2026","full_text":"hi",
            "extended_entities":{"media":[{"id_str":"1","type":"photo","media_url_https":"https://pbs.twimg.com/media/Ab.jpg"}]}}}}}
        """
        let posts = JSEngine(bundle: .main).extractSync(platform: "x", body: body)
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.user, "artist")
        XCTAssertEqual(posts.first?.media.first?.url, "https://pbs.twimg.com/media/Ab?format=jpg&name=orig")
    }
}

final class LogTests: XCTestCase {
    func testRedactHidesKeysInUrls() {
        let s = Log.redact("GET https://api.tumblr.com/v2/blog/a/posts?id=1&api_key=SECRET123&npf=true and x?token=abc")
        XCTAssertFalse(s.contains("SECRET123"))
        XCTAssertFalse(s.contains("abc"))
        XCTAssertTrue(s.contains("api_key=***&npf=true"))
        XCTAssertTrue(s.contains("id=1"))
    }

    func testRedactHidesCookieHeader() {
        let s = Log.redact("Cookie: sessionid=xyz; csrftoken=q")
        XCTAssertEqual(s, "Cookie: ***")
    }

    func testAppendKeepsFileSmall() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mt-log-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: url) }
        let line = String(repeating: "x", count: 999) + "\n"
        for _ in 0..<(Log.maxBytes / 1000 + 20) { Log.append(line, to: url) }
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! NSNumber
        XCTAssertLessThanOrEqual(size.intValue, Log.maxBytes)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("x"))
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    func testHeaderHasVersion() {
        XCTAssertTrue(Log.header().hasPrefix("Multitab "))
        XCTAssertTrue(Log.header().contains("iOS "))
    }
}

final class FeedsTests: XCTestCase {
    func testNormalizeBlog() {
        XCTAssertEqual(Feeds.normalizeBlog("t:service4cops"), "service4cops")
        XCTAssertEqual(Feeds.normalizeBlog("t service4cops"), "service4cops")
        XCTAssertEqual(Feeds.normalizeBlog("tumblr: Service4Cops"), "service4cops")
        XCTAssertEqual(Feeds.normalizeBlog("@abc"), "abc")
        XCTAssertEqual(Feeds.normalizeBlog("https://www.tumblr.com/abc-def/123456"), "abc-def")
        XCTAssertEqual(Feeds.normalizeBlog("https://abc.tumblr.com/post/1"), "abc")
        XCTAssertEqual(Feeds.normalizeBlog("tumblr.com/blog/view/abc"), "abc")
        XCTAssertEqual(Feeds.normalizeBlog("service4cops"), "service4cops")
        XCTAssertNil(Feeds.normalizeBlog(""))
        XCTAssertNil(Feeds.normalizeBlog("a b c"))
        XCTAssertNil(Feeds.normalizeBlog("x:abc!"))
    }

    func testParseInput() {
        XCTAssertEqual(Feeds.parseInput("t service4cops"), ["service4cops"])
        XCTAssertEqual(Feeds.parseInput("t: abc, def\n@ghi"), ["abc", "def", "ghi"])
        XCTAssertEqual(Feeds.parseInput("t:abc t:def"), ["abc", "def"])
    }

    func testCleanListDedupes() {
        XCTAssertEqual(Feeds.cleanList(["Abc", "abc", "t:def", "bad name!"]), ["abc", "def"])
    }

    func testFeedDecodeLenient() throws {
        let json = #"{"id":"f1","name":"","kind":"users","users":["T:Abc","abc","x"],"useApi":"1"}"#
        let f = try JSONDecoder().decode(MediaFeed.self, from: Data(json.utf8))
        XCTAssertEqual(f.name, "Feed")
        XCTAssertEqual(f.users, ["abc", "x"])
        XCTAssertTrue(f.useApi)
        XCTAssertEqual(f.accountId, "default")
        XCTAssertEqual(f.sourceTabId, "feed:f1")
        XCTAssertThrowsError(try JSONDecoder().decode(MediaFeed.self, from: Data(#"{"id":"f2","kind":"nope"}"#.utf8)))
    }

    func testStateKeepsFeeds() throws {
        let json = #"{"workspaces":[{"id":"w","name":"A","tabs":[]}],"accounts":[{"id":"default","name":""}],"feeds":[{"id":"f1","name":"F","kind":"tumblrDashboard","accountId":"gone"}]}"#
        let s = try JSONDecoder().decode(AppState.self, from: Data(json.utf8))
        XCTAssertEqual(s.feeds.count, 1)
        XCTAssertEqual(s.feeds[0].accountId, "default")
    }

    func testTumblrPageParse() {
        let body = #"{"meta":{"status":200},"response":{"total_posts":45,"posts":[{"id_string":"1","timestamp":1765000000},{"id_string":"2","timestamp":1764000000}]}}"#
        let p = TumblrFeedFetcher.parsePage(body)
        XCTAssertEqual(p.rawCount, 2)
        XCTAssertEqual(p.total, 45)
        XCTAssertEqual(p.oldest, 1764000000 * 1000)
        let url = TumblrFeedFetcher.pageUrl(blog: "abc", key: "K", offset: 40)?.absoluteString ?? ""
        XCTAssertTrue(url.hasPrefix("https://api.tumblr.com/v2/blog/abc/posts?"))
        XCTAssertTrue(url.contains("offset=40"))
        XCTAssertTrue(url.contains("npf=true"))
    }

    @MainActor
    func testMediaItemsUserFilter() {
        let store = PostStore()
        func post(_ id: String, _ user: String, _ date: Double) -> Post {
            Post(platform: "tumblr", postId: id, user: user, date: date, postUrl: "", media: [Media(id: "m" + id, type: .photo, url: "u", ext: "jpg")])
        }
        store.ingest(tabId: "t1", list: [post("1", "Abc", 100), post("2", "other", 300)])
        store.ingest(tabId: "feed:f", list: [post("3", "abc", 200), post("1", "Abc", 100)])
        let items = store.mediaItems(tabIds: ["t1", "feed:f"], users: ["abc"], platform: "tumblr", byDate: true)
        XCTAssertEqual(items.map(\.post.postId), ["3", "1"])
        XCTAssertEqual(store.mediaItems(tabIds: ["t1"]).count, 2)
    }
}

final class CacheTests: XCTestCase {
    private func post(_ id: String) -> Post {
        Post(platform: "tumblr", postId: id, user: "abc", date: 1_700_000_000_000, postUrl: "https://www.tumblr.com/abc/\(id)", media: [])
    }

    func testCacheFileRoundTrip() throws {
        let f = PostStore.CacheFile(seq: 7, posts: [post("1"), post("2")], tabs: ["t1": ["tumblr:1": 3, "tumblr:2": 7]])
        let data = try JSONEncoder().encode(f)
        let back = try JSONDecoder().decode(PostStore.CacheFile.self, from: data)
        XCTAssertEqual(back.seq, 7)
        XCTAssertEqual(back.posts.map(\.postId), ["1", "2"])
        XCTAssertEqual(back.tabs["t1"]?["tumblr:2"], 7)
        // File hỏng một phần vẫn đọc được phần còn lại
        let bad = #"{"seq":2,"posts":[{"platform":"tumblr","postId":"9","media":[]},{"x":1}],"tabs":{"t1":{"tumblr:9":1}}}"#
        let lenient = try JSONDecoder().decode(PostStore.CacheFile.self, from: Data(bad.utf8))
        XCTAssertEqual(lenient.posts.count, 1)
    }

    @MainActor
    func testLoadCacheKeepsLiveOnTop() async throws {
        let f = PostStore.CacheFile(seq: 2, posts: [post("old1"), post("old2")], tabs: ["t1": ["tumblr:old1": 1, "tumblr:old2": 2], "gone": ["tumblr:old1": 1]])
        try JSONEncoder().encode(f).write(to: PostStore.cacheURL)
        defer { try? FileManager.default.removeItem(at: PostStore.cacheURL) }
        let store = PostStore()
        store.ingest(tabId: "t1", list: [post("new")])
        await store.loadCache(validTabs: ["t1"])
        XCTAssertNotNil(store.get(platform: "tumblr", postId: "old1"))
        XCTAssertEqual(store.tabCounts["t1"], 3)
        XCTAssertNil(store.tabCounts["gone"])
        let items = store.mediaItems(tabIds: ["t1"], users: nil, platform: nil, byDate: false)
        _ = items // post không có media → lưới trống; chỉ kiểm tra không lỗi
    }

    func testAnimatedDecoderGif() throws {
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "com.compuserve.gif" as CFString, 3, nil))
        for i in 0..<3 {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(red: CGFloat(i) / 3, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            let props = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary
            CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), props)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let img = try XCTUnwrap(AnimatedDecoder.decode(data as Data, maxPixel: 1000))
        XCTAssertEqual(img.images?.count, 3)
        XCTAssertEqual(img.duration, 0.6, accuracy: 0.05)
    }

    func testIsAnimatedImage() {
        var m = Media(id: "1", type: .gif, url: "https://64.media.tumblr.com/x/s540x810/a.gif", ext: "gif")
        XCTAssertTrue(m.isAnimatedImage)
        m = Media(id: "2", type: .gif, url: "https://video.twimg.com/tweet_video/a.mp4", ext: "mp4")
        XCTAssertFalse(m.isAnimatedImage)
    }
}

final class MediaQueryTests: XCTestCase {
    private func item(_ id: String, user: String = "abc", text: String = "", date: Double = 1_700_000_000_000, type: MediaType = .photo,
                      w: Double? = 1000, h: Double? = 800, story: Bool = false, repost: Bool = false, seq: Int = 0) -> MediaItem {
        var m = Media(id: id, type: type, url: "https://x/\(id).jpg", ext: "jpg")
        m.w = w
        m.h = h
        var p = Post(platform: "tumblr", postId: "p" + id, user: user, date: date, postUrl: "", repost: repost, text: text, media: [m])
        if story { p.story = true }
        return MediaItem(post: p, media: m, index: 0, tabId: "t", seq: seq)
    }

    func testFoldAndSearch() {
        XCTAssertEqual(TextFold.fold("Đà Nẵng Ảnh"), "da nang anh")
        let t = SearchTerms("@ABC #mèo đẹp")
        XCTAssertEqual(t.users, ["abc"])
        XCTAssertEqual(t.tags, ["#meo"])
        XCTAssertEqual(t.words, ["dep"])
        XCTAssertTrue(t.matches(who: "abc def", text: "con #meo rat dep"))
        XCTAssertFalse(t.matches(who: "xyz", text: "con #meo rat dep"))
        XCTAssertFalse(t.matches(who: "abc", text: "con meo rat dep"))
    }

    func testFilters() {
        let list = [
            item("1", text: "Phở Hà Nội", w: 2400, h: 1200),
            item("2", type: .video, w: 500, h: 900),
            item("3", w: 1200, h: 1200, story: true),
            item("4", w: 400, h: 300, repost: true),
            item("5", w: nil, h: nil),
        ]
        var q = MediaQuery()
        var ctx = GridContext()
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).count, 5)
        q.search = "pho ha noi"
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["1"])
        q = MediaQuery()
        q.type = "story"
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["3"])
        q = MediaQuery()
        q.minSize = "2000"
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["1"])
        q.minSize = "hideSmall"
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["1", "2", "3", "5"])
        q = MediaQuery()
        q.orient = "portrait"
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["2"])
        q.orient = "square"
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["3"])
        q = MediaQuery()
        q.hideReposts = true
        q.hideDownloaded = true
        ctx.downloaded = ["tumblr:1"]
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["2", "3", "5"])
        q = MediaQuery()
        q.color = "red"
        ctx.colors = ["tumblr:2": "red"]
        XCTAssertEqual(MediaGrid.filter(list, q, ctx).map(\.media.id), ["2"])
    }

    func testSort() {
        let list = [item("a", date: 2, w: 10, h: 10), item("b", date: 3, type: .video, w: 100, h: 100), item("c", date: 1, w: 50, h: 50)]
        var q = MediaQuery()
        let ctx = GridContext()
        XCTAssertEqual(MediaGrid.sort(list, q, ctx).map(\.media.id), ["a", "b", "c"])
        q.sort = "posted"
        XCTAssertEqual(MediaGrid.sort(list, q, ctx).map(\.media.id), ["b", "a", "c"])
        q.sort = "oldest"
        XCTAssertEqual(MediaGrid.sort(list, q, ctx).map(\.media.id), ["c", "a", "b"])
        q.sort = "largest"
        XCTAssertEqual(MediaGrid.sort(list, q, ctx).map(\.media.id), ["b", "c", "a"])
        q.sort = "videoFirst"
        XCTAssertEqual(MediaGrid.sort(list, q, ctx).map(\.media.id), ["b", "a", "c"])
        q.sort = "random"
        let r1 = MediaGrid.sort(list, q, ctx).map(\.media.id)
        XCTAssertEqual(r1, MediaGrid.sort(list, q, ctx).map(\.media.id))
        XCTAssertEqual(Set(r1), ["a", "b", "c"])
    }

    func testStableGrid() {
        let first = [item("a"), item("b")]
        var r = MediaGrid.applyStable(first, StableState(), mode: .top)
        XCTAssertEqual(r.list.map(\.media.id), ["a", "b"])
        // Bài mới khi đang cuộn giữa lưới: giữ lại, báo số
        let more = [item("n"), item("a"), item("b")]
        r = MediaGrid.applyStable(more, r.state, mode: .hold)
        XCTAssertEqual(r.list.map(\.media.id), ["a", "b"])
        XCTAssertEqual(r.newCount, 1)
        // Đang "Tải thêm": bài cũ hơn nối xuống cuối, bài đang giữ vẫn giữ
        let older = [item("n"), item("a"), item("b"), item("o")]
        r = MediaGrid.applyStable(older, r.state, mode: .bottom)
        XCTAssertEqual(r.list.map(\.media.id), ["a", "b", "o"])
        XCTAssertEqual(r.newCount, 1)
        // Bấm "Có N bài mới": chèn lên đầu
        r = MediaGrid.applyStable(older, r.state, mode: .top)
        XCTAssertEqual(r.list.map(\.media.id), ["n", "a", "b", "o"])
        XCTAssertEqual(r.newCount, 0)
    }

    func testMasonryAndGrouping() {
        let tall = item("t", w: 100, h: 300)
        let list = [tall, item("x"), item("y"), item("z")]
        let cols = MediaGrid.masonry(list, columns: 2)
        XCTAssertEqual(cols[0].map(\.media.id), ["t"])
        XCTAssertEqual(cols[1].map(\.media.id), ["x", "y", "z"])

        let many = (0..<130).map { item("m\($0)", user: $0 < 100 ? "bob" : "amy") }
        var q = MediaQuery()
        var ctx = GridContext()
        ctx.columns = 3
        var l = MediaGrid.layout(many, q, ctx)
        XCTAssertEqual(l.rows.count, 3) // 60 + 60 + 10
        XCTAssertEqual(l.flat.count, 130)
        q.group = "user"
        l = MediaGrid.layout(many, q, ctx)
        XCTAssertEqual(l.rows.compactMap { if case .header(let t, let n) = $0.kind { return "\(t):\(n)" } else { return nil } }, ["@bob:100", "@amy:30"])
        q.groupSort = "az"
        l = MediaGrid.layout(many, q, ctx)
        XCTAssertEqual(l.flat.first?.post.user, "amy")
        XCTAssertEqual(l.marks.map(\.label), ["amy", "bob"])
    }

    func testSinceAndUserChips() {
        let list = [item("1", user: "a"), item("2", user: "b"), item("3", user: "b")]
        var q = MediaQuery()
        q.since = 100
        var ctx = GridContext()
        ctx.firstSeen = ["tumblr:p1": 50, "tumblr:p2": 200, "tumblr:p3": 300]
        var out = MediaGrid.compute(list, q, ctx, stable: nil, mode: .top)
        XCTAssertEqual(out.total, 2)
        XCTAssertEqual(out.topUsers.first, UserCount(user: "b", count: 2))
        q.users = ["a"]
        out = MediaGrid.compute(list, q, ctx, stable: nil, mode: .top)
        XCTAssertEqual(out.total, 0)
    }

    func testColorBucket() {
        XCTAssertEqual(ColorIndex.bucket(r: 0.9, g: 0.1, b: 0.1), "red")
        XCTAssertEqual(ColorIndex.bucket(r: 0.1, g: 0.2, b: 0.9), "blue")
        XCTAssertEqual(ColorIndex.bucket(r: 0.2, g: 0.8, b: 0.2), "green")
        XCTAssertEqual(ColorIndex.bucket(r: 0.95, g: 0.95, b: 0.95), "white")
        XCTAssertEqual(ColorIndex.bucket(r: 0.05, g: 0.05, b: 0.05), "black")
        XCTAssertEqual(ColorIndex.bucket(r: 0.5, g: 0.5, b: 0.5), "gray")
    }

    func testSettingsDecodeLenient() throws {
        let s = try JSONDecoder().decode(MediaSettings.self, from: Data(#"{"sort":"weird","group":"user","color":"blue"}"#.utf8))
        XCTAssertEqual(s.sort, "seen")
        XCTAssertEqual(s.group, "user")
        XCTAssertEqual(s.color, "blue")
    }
}

final class CacheRulesTests: XCTestCase {
    func testInstagramExpiry() {
        let now = 1_800_000_000.0
        let soon = String(UInt64(now + 3600), radix: 16)
        let later = String(UInt64(now + 5 * 86400), radix: 16)
        func post(_ oe: String) -> Post {
            Post(platform: "ig", postId: oe, user: "u", date: 1, postUrl: "",
                 media: [Media(id: "m", type: .photo, url: "https://scontent.cdninstagram.com/a.jpg?_nc=1&oe=\(oe)&x=1", ext: "jpg")])
        }
        XCTAssertTrue(PostStore.expires(post(soon), before: now + 12 * 3600))
        XCTAssertFalse(PostStore.expires(post(later), before: now + 12 * 3600))
        XCTAssertFalse(PostStore.expires(Post(platform: "x", postId: "1", user: "u", date: 1, postUrl: "", media: []), before: now))
    }

    func testInlineThumbStripped() {
        let big = "data:image/jpeg;base64," + Data(repeating: 7, count: 4000).base64EncodedString()
        var m = Media(id: "m", type: .photo, url: nil, ext: "jpg", thumb: big)
        m.w = 10
        let p = Post(platform: "tg", postId: "1", user: "u", date: 1, postUrl: "", media: [m])
        let out = PostStore.stripInlineThumbs(p)
        let key = out.media[0].thumb ?? ""
        XCTAssertTrue(key.hasPrefix("cache:"))
        XCTAssertEqual(DiskImageCache.read(key), Data(repeating: 7, count: 4000))
    }

    @MainActor
    func testCollections() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("col-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = CollectionStore(fileURL: url)
        let id = store.create(name: "  Mèo  ")
        let m = Media(id: "m1", type: .photo, url: "https://x/1.jpg", ext: "jpg")
        let p = Post(platform: "x", postId: "1", user: "u", date: 1, postUrl: "", media: [m])
        let it = MediaItem(post: p, media: m, index: 0, tabId: "t", seq: 0)
        XCTAssertEqual(store.add([it, it], to: id), 1)
        XCTAssertEqual(store.add([it], to: id), 0)
        XCTAssertEqual(store.get(id)?.name, "Mèo")
        XCTAssertEqual(store.get(id)?.items.map(\.id), ["x:m1"])
        store.remove(["x:m1"], from: id)
        XCTAssertEqual(store.get(id)?.items.count, 0)
    }
}

final class Batch24Tests: XCTestCase {
    private func item(_ id: String, user: String = "abc") -> MediaItem {
        let m = Media(id: id, type: .photo, url: "https://x/\(id).jpg", ext: "jpg")
        let p = Post(platform: "tumblr", postId: "p" + id, user: user, date: 1_700_000_000_000, postUrl: "", repost: false, text: "", media: [m])
        return MediaItem(post: p, media: m, index: 0, tabId: "t", seq: 0)
    }

    func testSuggestParse() {
        XCTAssertEqual(UserSuggest.parse("t ser")?.platform, .tumblr)
        XCTAssertEqual(UserSuggest.parse("t ser")?.partial, "ser")
        XCTAssertEqual(UserSuggest.parse("b:@abc")?.partial, "abc")
        XCTAssertEqual(UserSuggest.parse("x ")?.partial, "")
        XCTAssertNil(UserSuggest.parse("hello"))
        XCTAssertNil(UserSuggest.parse("zz abc"))
        XCTAssertNil(UserSuggest.parse("t two words"))
    }

    func testSuggestRank() {
        let c: [String: Double] = ["service4cops": 5, "SerenaArt": 50, "myservice": 100, "other": 1000]
        XCTAssertEqual(UserSuggest.rank("ser", candidates: c), ["SerenaArt", "service4cops", "myservice"])
        XCTAssertEqual(UserSuggest.rank("", candidates: c, limit: 2), ["other", "myservice"])
        XCTAssertEqual(UserSuggest.rank("other", candidates: c), [])
    }

    func testDHashDistance() {
        XCTAssertEqual(VisionIndex.distance(0b1011, 0b0010), 2)
        XCTAssertEqual(VisionIndex.distance(.max, 0), 64)
    }

    func testDHashOfGradient() throws {
        // Ảnh sáng dần từ trái sang phải: mọi điểm tối hơn điểm bên phải → 0
        let w = 90
        let h = 80
        var px = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { px[y * w + x] = UInt8(x * 255 / (w - 1)) } }
        let ctx = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        let img = try XCTUnwrap(ctx.makeImage())
        XCTAssertEqual(VisionIndex.dHash(img), 0)
    }

    func testDedupeAndSimilar() {
        let a = item("a"), b = item("b"), c = item("c"), d = item("d")
        var ctx = GridContext()
        ctx.vision = [
            a.id: VisionInfo(f: 0, p: false, h: 0xFFFF_0000_FFFF_0000),
            b.id: VisionInfo(f: 0, p: false, h: 0xFFFF_0000_FFFF_0001), // gần a (1 bit)
            c.id: VisionInfo(f: 1, p: true, h: 0x0F0F_0F0F_0F0F_0F0F, v: true),
        ]
        let out = MediaGrid.dedupe([a, b, c, d], ctx)
        XCTAssertEqual(out.map(\.id), [a.id, c.id, d.id])
        // Khác màu chủ đạo → không coi là trùng
        ctx.colors = [a.id: "red", b.id: "blue"]
        XCTAssertEqual(MediaGrid.dedupe([a, b], ctx).count, 2)
        let sim = MediaGrid.similar(to: ctx.vision[a.id]!, in: [a, b, c, d], vision: ctx.vision, exclude: a.id)
        XCTAssertEqual(sim.map(\.id), [b.id])
    }

    func testPeopleAndGoneFilters() {
        let a = item("a"), b = item("b"), c = item("c")
        var ctx = GridContext()
        ctx.vision = [
            a.id: VisionInfo(f: 2, p: true, h: 1, v: true),
            b.id: VisionInfo(f: 0, p: true, h: 2, v: true),
            c.id: VisionInfo(f: 0, p: false, h: 3, v: false), // chưa dò mặt → không tính
        ]
        var q = MediaQuery()
        q.people = "face"
        XCTAssertEqual(MediaGrid.filter([a, b, c], q, ctx).map(\.id), [a.id])
        q.people = "person"
        XCTAssertEqual(MediaGrid.filter([a, b, c], q, ctx).map(\.id), [a.id, b.id])
        q.people = "none"
        XCTAssertEqual(MediaGrid.filter([a, b, c], q, ctx).count, 0)
        q = MediaQuery()
        q.goneOnly = true
        ctx.gone = [b.post.key]
        XCTAssertEqual(MediaGrid.filter([a, b, c], q, ctx).map(\.id), [b.id])
    }

    func testNewSettingsDecode() throws {
        let json = #"{"gradient": 99, "privacyBlur": true, "autoBackup": "hourly", "watchUsers": ["bsky:abc.bsky.social", "x:nope", "tumblr:art"], "media": {"people": "face", "goneOnly": true, "hideDupes": true}}"#
        let s = try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
        XCTAssertEqual(s.gradient, 12)
        XCTAssertTrue(s.privacyBlur)
        XCTAssertEqual(s.autoBackup, "off")
        XCTAssertEqual(s.watchUsers, ["bsky:abc.bsky.social", "tumblr:art"])
        XCTAssertEqual(s.media.people, "face")
        XCTAssertTrue(s.media.goneOnly)
        XCTAssertTrue(s.media.hideDupes)
        XCTAssertFalse(Settings().media.hideDupes)
    }
}

final class FaceTests: XCTestCase {
    func testCosineAndQuantize() {
        let a = FaceMath.quantize(FaceMath.normalize([3, 4] + [Float](repeating: 0, count: 126)))
        let b = FaceMath.quantize(FaceMath.normalize([4, 3] + [Float](repeating: 0, count: 126)))
        XCTAssertEqual(FaceMath.cosine(a, a), 1, accuracy: 0.001)
        XCTAssertEqual(FaceMath.cosine(a, b), 0.96, accuracy: 0.01)
        XCTAssertEqual(FaceMath.cosine(a, [Int8](repeating: 0, count: 128)), 0)
    }

    private func vec(_ seed: Int) -> [Float] {
        var g = UInt64(seed) &* 6364136223846793005 &+ 1442695040888963407
        var v: [Float] = []
        for _ in 0..<128 {
            g = g &* 6364136223846793005 &+ 1442695040888963407
            v.append(Float(Int(g >> 33) % 2001 - 1000) / 1000)
        }
        return FaceMath.normalize(v)
    }

    private func near(_ v: [Float], _ k: Float, seed: Int) -> [Float] {
        let n = vec(seed)
        return FaceMath.normalize(zip(v, n).map { $0 + k * $1 })
    }

    func testSearchAndCluster() {
        let p1 = vec(1), p2 = vec(2)
        let box = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
        let big = CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        let faces: [String: [FaceEntry]] = [
            "a": [FaceEntry(box: box, emb: FaceMath.quantize(near(p1, 0.3, seed: 10)))],
            "b": [FaceEntry(box: big, emb: FaceMath.quantize(near(p1, 0.3, seed: 11)))],
            "c": [FaceEntry(box: box, emb: FaceMath.quantize(near(p2, 0.3, seed: 12)))],
            "d": [FaceEntry(box: box, emb: FaceMath.quantize(near(p2, 0.3, seed: 13))),
                  FaceEntry(box: box, emb: FaceMath.quantize(near(p1, 0.3, seed: 14)))],
            "e": [FaceEntry(box: box, emb: FaceMath.quantize(vec(3)))],
        ]
        let hits = FaceMath.search(FaceMath.quantize(p1), in: faces).map(\.id)
        XCTAssertEqual(Set(hits), ["a", "b", "d"])
        let people = FaceMath.cluster(faces, order: ["a", "b", "c", "d", "e"])
        XCTAssertEqual(people.count, 2)
        XCTAssertEqual(Set(people[0].mediaIds), ["a", "b", "d"])
        XCTAssertEqual(people[0].coverId, "b")
        XCTAssertEqual(Set(people[1].mediaIds), ["c", "d"])
    }

    func testSimilarityTransform() throws {
        let t0 = CGAffineTransform(a: 0.5 * cos(0.3), b: 0.5 * sin(0.3), c: -0.5 * sin(0.3), d: 0.5 * cos(0.3), tx: 7, ty: -3)
        let src = FaceEngine.template.map { $0.applying(t0.inverted()) }
        let t = try XCTUnwrap(FaceEngine.similarity(from: src, to: FaceEngine.template))
        for (s, d) in zip(src, FaceEngine.template) {
            let p = s.applying(t)
            XCTAssertEqual(p.x, d.x, accuracy: 0.01)
            XCTAssertEqual(p.y, d.y, accuracy: 0.01)
        }
    }

    func testIndexRoundTrip() throws {
        let e = FaceMath.quantize(vec(5))
        let m: [String: [FaceEntry]] = ["x|1": [FaceEntry(box: CGRect(x: 0.25, y: 0.5, width: 0.125, height: 0.25), emb: e)], "y": []]
        let r = try XCTUnwrap(FaceIndex.decode(FaceIndex.encode(m, order: ["y", "x|1"])))
        XCTAssertEqual(r.order, ["y", "x|1"])
        XCTAssertEqual(r.map["x|1"]?.first?.emb, e)
        XCTAssertEqual(r.map["x|1"]?.first?.box, CGRect(x: 0.25, y: 0.5, width: 0.125, height: 0.25))
        XCTAssertNil(FaceIndex.decode(Data("nope".utf8)))
    }

    func testAlignedSize() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Nửa trên đỏ, nửa dưới xanh (CG vẽ gốc dưới trái: y 100–200 là nửa trên)
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 100, width: 300, height: 100))
        let img = try XCTUnwrap(ctx.makeImage())
        let f = FaceEngine.Detected(box: CGRect(x: 0, y: 0, width: 1, height: 1), points: nil)
        let px = try XCTUnwrap(FaceEngine.aligned(img, face: f))
        XCTAssertEqual(px.count, 112 * 112 * 4)
        let top = (20 * 112 + 56) * 4
        let bottom = (60 * 112 + 56) * 4
        XCTAssertGreaterThan(px[top], 200, "top must stay red (not flipped)")
        XCTAssertLessThan(px[top + 2], 30)
        XCTAssertGreaterThan(px[bottom + 2], 200, "bottom must stay blue")
        XCTAssertLessThan(px[bottom], 30)
    }

    /// Mô hình Core ML cho kết quả giống bản ONNX gốc (vector tính sẵn bằng onnxruntime)
    func testModelMatchesReference() throws {
        XCTAssertTrue(FaceEngine.shared.available, "face model not bundled")
        var px = [UInt8](repeating: 255, count: 112 * 112 * 4)
        for y in 0..<112 {
            for x in 0..<112 {
                for c in 0..<3 { px[(y * 112 + x) * 4 + c] = UInt8((c * 37 + y * 3 + x * 5) % 256) }
            }
        }
        let ref: [Float] = [0.22238, 0.13777, -0.01655, -0.00655, -0.14842, -0.01462, -0.10494, -0.10017, 0.09955, 0.04006, -0.00590, -0.04373, -0.00093, -0.02261, 0.15905, -0.12540, 0.18125, 0.08401, 0.00172, 0.11319, -0.14655, -0.03667, 0.01502, 0.06978, 0.05078, 0.02245, -0.03505, 0.15335, -0.00712, -0.01213, -0.04851, 0.03607, -0.13006, -0.11776, -0.07615, 0.00895, 0.02549, 0.17896, -0.00091, 0.16441, -0.12380, -0.08803, 0.07970, -0.08072, -0.09588, 0.19008, -0.09024, -0.02574, 0.03399, -0.06374, 0.03157, 0.02131, 0.04990, -0.02040, -0.11719, 0.11138, -0.07202, 0.26356, 0.08042, 0.04724, -0.02966, -0.03767, 0.01189, -0.09992, 0.01895, 0.20522, 0.05899, 0.01298, 0.01801, -0.01503, 0.00846, -0.09761, -0.11862, -0.06154, 0.10240, 0.02922, 0.07100, 0.08814, 0.08282, 0.23444, 0.03800, 0.04502, -0.03043, -0.01451, 0.09632, -0.00472, 0.09583, 0.04186, 0.01197, -0.07683, 0.02409, 0.01203, -0.01952, 0.10822, 0.03125, -0.01910, -0.17877, -0.05947, 0.09555, -0.00445, -0.09881, -0.10267, 0.14239, -0.12633, 0.04561, 0.08173, 0.11075, -0.03194, 0.03479, 0.05695, -0.12602, -0.10145, 0.12054, 0.03494, -0.04009, 0.01994, 0.11467, 0.01733, -0.02805, -0.01578, 0.06552, -0.05226, 0.00272, -0.00601, 0.03486, -0.04374, 0.03561, 0.00131]
        let out = try XCTUnwrap(FaceEngine.shared.embedding(rgba: px))
        var dot: Float = 0
        for i in 0..<128 { dot += out[i] * ref[i] }
        XCTAssertGreaterThan(dot, 0.995)
    }
}
