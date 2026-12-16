import SwiftUI

// MARK: - Cài đặt: theo dõi user, follow, giao diện, riêng tư, tự sao lưu

struct ExtraSettingsSections: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var follows: FollowStore
    @State private var reading = false
    @State private var followMsg: String?

    private var s: Binding<Settings> { $store.state.settings }

    var body: some View {
        Section {
            Picker(tr("gradientTheme"), selection: s.gradient) {
                Text(tr("gradientNone")).tag(0)
                ForEach(1...GradientTheme.all.count, id: \.self) { i in
                    Text(GradientTheme.all[i - 1].name).tag(i)
                }
            }
            Toggle(tr("privacyBlur"), isOn: s.privacyBlur)
            Picker(tr("autoBackup"), selection: s.autoBackup) {
                Text(tr("off")).tag("off")
                Text(tr("daily")).tag("daily")
                Text(tr("weekly")).tag("weekly")
            }
        } header: {
            Text(tr("setMore"))
        } footer: {
            Text(tr("autoBackupFoot"))
        }

        Section {
            NavigationLink {
                WatchSettings()
            } label: {
                LabeledContent(tr("watchList"), value: "\(store.state.settings.watchUsers.count)")
            }
            TextField(tr("bskyHandle"), text: s.bskyHandle)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                reading = true
                Task {
                    let n = await follows.readBlueskyFollows(handle: store.state.settings.bskyHandle)
                    reading = false
                    followMsg = n.map { tr("followsRead", ["n": $0]) } ?? tr("followsFail")
                }
            } label: {
                HStack {
                    Text(tr("readBskyFollows"))
                    if reading { Spacer(); ProgressView() }
                }
            }
            .disabled(reading || store.state.settings.bskyHandle.trimmed.isEmpty)
            LabeledContent("Tumblr", value: "\(follows.follows["tumblr"]?.count ?? 0)")
            LabeledContent("Bluesky", value: "\(follows.follows["bsky"]?.count ?? 0)")
            if let followMsg { Text(followMsg).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text(tr("followsHeader"))
        } footer: {
            Text(tr("followsFoot"))
        }

        Section {
            NavigationLink(tr("stats")) { StatsScreen() }
        }
    }
}

/// 🔔 Danh sách user đang theo dõi (Bluesky / Tumblr): lấy bài mới mỗi lần mở app
struct WatchSettings: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @State private var entry = ""
    @State private var invalid = false

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField(tr("watchAddHint"), text: $entry)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                    Button(action: add) { Image(systemName: "plus.circle.fill") }
                        .disabled(entry.trimmed.isEmpty)
                }
                if invalid { Text(tr("watchInvalid")).font(.caption).foregroundStyle(.red) }
            }
            Section {
                ForEach(store.state.settings.watchUsers, id: \.self) { w in
                    Text(w)
                }
                .onDelete { idx in store.state.settings.watchUsers.remove(atOffsets: idx) }
            } footer: {
                Text(tr("watchFoot"))
            }
            Section {
                Toggle(tr("watchAutoDl"), isOn: $store.state.settings.watchAutoDownload)
                Button(tr("watchNow")) { model.watch.checkIfDue(force: true) }
                    .disabled(store.state.settings.watchUsers.isEmpty)
            }
        }
        .navigationTitle(tr("watchList"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        guard let parsed = UserSuggest.parse(entry), !parsed.partial.isEmpty,
              parsed.platform == .bsky || parsed.platform == .tumblr else {
            invalid = true
            return
        }
        invalid = false
        let key = parsed.platform.rawValue + ":" + parsed.partial
        if !store.state.settings.watchUsers.contains(key) { store.state.settings.watchUsers.append(key) }
        entry = ""
    }
}

// MARK: - 📊 Thống kê

struct StatsScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var history: DownloadHistory
    @EnvironmentObject private var collections: CollectionStore

    var body: some View {
        let users = posts.usersByPlatform()
        let allTabs = store.state.workspaces.flatMap(\.tabs)
        Form {
            Section(tr("statsOverview")) {
                LabeledContent(tr("statsGroups"), value: "\(store.state.workspaces.count)")
                LabeledContent(tr("statsTabs"), value: "\(allTabs.count)")
                LabeledContent(tr("statsFeeds"), value: "\(store.state.feeds.count)")
                LabeledContent(tr("statsPosts"), value: "\(posts.savedCount)")
                LabeledContent(tr("statsDownloads"), value: "\(history.entries.count)")
                LabeledContent(tr("statsDlSize"), value: ByteCountFormatter.string(fromByteCount: Int64(history.entries.values.reduce(0.0) { $0 + $1.size }), countStyle: .file))
                LabeledContent(tr("statsCollections"), value: "\(collections.list.count)")
                LabeledContent(tr("statsAnalyzed"), value: "\(VisionIndex.shared.count)")
                LabeledContent(tr("statsGone"), value: "\(GoneChecker.goneKeys().count)")
            }
            Section(tr("statsByPlatform")) {
                ForEach(PlatformID.allCases) { p in
                    let n = (users[p.rawValue] ?? [:]).values.reduce(0, +)
                    let t = allTabs.filter { $0.platform == p }.count
                    if n > 0 || t > 0 {
                        LabeledContent(p.name, value: tr("statsPlatformLine", ["p": n, "t": t]))
                    }
                }
            }
            Section(tr("statsTopUsers")) {
                ForEach(topUsers(users)) { row in
                    LabeledContent(row.name, value: "\(row.count)")
                }
            }
            Section(tr("statsTopDownloaded")) {
                ForEach(topDownloaded()) { row in
                    LabeledContent(row.name, value: "\(row.count)")
                }
            }
        }
        .navigationTitle(tr("stats"))
        .navigationBarTitleDisplayMode(.inline)
    }

    struct Row: Identifiable {
        let name: String
        let count: Int
        var id: String { name }
    }

    private func topUsers(_ m: [String: [String: Int]]) -> [Row] {
        var rows: [Row] = []
        for (p, users) in m {
            for (u, n) in users { rows.append(Row(name: "\(p):\(u)", count: n)) }
        }
        rows.sort { (a: Row, b: Row) -> Bool in a.count > b.count }
        return Array(rows.prefix(15))
    }

    private func topDownloaded() -> [Row] {
        var m: [String: Int] = [:]
        for e in history.entries.values { m["\(e.platform):\(e.user)", default: 0] += 1 }
        var rows: [Row] = []
        for (k, v) in m { rows.append(Row(name: k, count: v)) }
        rows.sort { (a: Row, b: Row) -> Bool in a.count > b.count }
        return Array(rows.prefix(15))
    }
}

// MARK: - 🩺 Chẩn đoán tab: vì sao không có bài?

struct DiagnosticsSheet: View {
    let tabId: String
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var pool: WebPool
    @Environment(\.dismiss) private var dismiss
    @State private var loginOk: Bool?

    var body: some View {
        NavigationStack {
            Form {
                if let tab = store.findTab(tabId).map({ store.state.workspaces[$0.ws].tabs[$0.tab] }) {
                    let web = pool.existing(tabId)
                    Section(tr("diagPage")) {
                        LabeledContent(tr("diagUrl"), value: tab.url).lineLimit(2)
                        LabeledContent(tr("diagLive"), value: web == nil ? tr("no") : tr("yes"))
                        LabeledContent(tr("diagLoaded"), value: when(web?.loadedAt))
                        if let e = web?.lastNavError { LabeledContent(tr("diagNavError"), value: e) }
                    }
                    Section(tr("diagCapture")) {
                        LabeledContent(tr("diagCaps"), value: "\(web?.capCount ?? 0)")
                        LabeledContent(tr("diagLastCap"), value: when(web?.lastCapAt))
                        LabeledContent(tr("diagFound"), value: "\(web?.postsFound ?? 0)")
                        LabeledContent(tr("diagLastPost"), value: when(web?.lastPostsAt))
                        LabeledContent(tr("diagStored"), value: "\(posts.tabCounts[tabId] ?? 0)")
                    }
                    Section(tr("diagLogin")) {
                        switch loginOk {
                        case .some(true): Label(tr("diagLoginOk"), systemImage: "checkmark.circle").foregroundStyle(.green)
                        case .some(false): Label(tr("diagLoginNo"), systemImage: "xmark.circle").foregroundStyle(.orange)
                        case .none: Text(tr("diagLoginUnknown")).foregroundStyle(.secondary)
                        }
                    }
                    Section(tr("diagHints")) {
                        ForEach(hints(tab: tab, web: web), id: \.self) { h in
                            Text(h).font(.footnote)
                        }
                    }
                }
            }
            .navigationTitle(tr("diagnostics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("done")) { dismiss() }
                }
            }
            .task { await checkLogin() }
        }
    }

    private func when(_ d: Date?) -> String {
        guard let d else { return "—" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }

    /// Cookie đăng nhập chính của từng mạng (chỉ xem có hay không, không đọc giá trị)
    static let loginCookie: [PlatformID: String] = [.x: "auth_token", .ig: "sessionid", .threads: "sessionid", .fb: "c_user", .tumblr: "logged_in"]

    private func checkLogin() async {
        guard let p = store.findTab(tabId).flatMap({ store.state.workspaces[$0.ws].tabs[$0.tab].platform }),
              let name = DiagnosticsSheet.loginCookie[p],
              let acc = store.findTab(tabId).map({ store.state.workspaces[$0.ws].tabs[$0.tab].accountId }) else { return }
        let cookies = await model.accounts.cookies(for: acc)
        loginOk = cookies.contains { $0.name == name && !$0.value.isEmpty }
    }

    private func hints(tab: Tab, web: WebTab?) -> [String] {
        var out: [String] = []
        if web == nil { out.append(tr("hintOpen")) }
        if loginOk == false { out.append(tr("hintLogin")) }
        if let web, web.capCount == 0, web.loadedAt != nil { out.append(tr("hintNoCap")) }
        if let web, web.capCount > 0, web.postsFound == 0 { out.append(tr("hintNoPosts")) }
        if tab.platform == .ig || tab.platform == .fb { out.append(tr("hintSlow")) }
        if out.isEmpty { out.append(tr("hintAllGood")) }
        return out
    }
}
