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
