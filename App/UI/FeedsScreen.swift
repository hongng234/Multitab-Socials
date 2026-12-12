import SwiftUI

/// Danh sách Nhóm Media (mở từ menu lọc của tab Media)
struct FeedsScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var openId: String?
    @State private var pendingDelete: MediaFeed?

    var body: some View {
        List {
            if store.state.feeds.isEmpty {
                Text(tr("feedsEmpty")).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(store.state.feeds) { f in
                HStack {
                    Button {
                        openId = f.id
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.name.trimmed.isEmpty ? tr("feedUnnamed") : f.name).foregroundStyle(.primary)
                            Text(subtitle(f)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        show(f)
                    } label: {
                        Image(systemName: isShown(f) ? "eye.fill" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(tr("feedShow"))
                }
                .swipeActions {
                    Button(role: .destructive) { pendingDelete = f } label: { Label(tr("delete"), systemImage: "trash") }
                }
            }
        }
        .navigationTitle(tr("feeds"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("close")) { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        openId = store.addFeed(name: tr("feedDefaultDash"), kind: .tumblrDashboard, accountId: "default").id
                    } label: {
                        Label(tr("feedNewDash"), systemImage: "house")
                    }
                    Button {
                        openId = store.addFeed(name: tr("feedDefaultUsers"), kind: .users, accountId: "default").id
                    } label: {
                        Label(tr("feedNewUsers"), systemImage: "person.2")
                    }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .navigationDestination(item: $openId) { id in
            FeedEditor(feedId: id) { f in show(f) }
        }
        .confirmationDialog(tr("feedDeleteAsk", ["name": pendingDelete?.name ?? ""]), isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button(tr("delete"), role: .destructive) {
                if let f = pendingDelete { model.deleteFeed(f.id) }
                pendingDelete = nil
            }
            Button(tr("cancel"), role: .cancel) { pendingDelete = nil }
        }
    }

    private func subtitle(_ f: MediaFeed) -> String {
        switch f.kind {
        case .tumblrDashboard:
            return tr("feedKindDash") + " · " + store.accountName(f.accountId)
        case .users:
            let api = f.useApi && !store.state.settings.tumblrApiKey.trimmed.isEmpty ? " · API" : ""
            return tr("feedKindUsers", ["n": f.users.count]) + api
        }
    }

    private func isShown(_ f: MediaFeed) -> Bool { store.state.settings.media.source == Feeds.tabPrefix + f.id }

    /// Chọn nhóm làm nguồn của tab Media rồi đóng
    private func show(_ f: MediaFeed) {
        store.state.settings.media.source = Feeds.tabPrefix + f.id
        dismiss()
    }
}

/// Sửa một Nhóm Media
struct FeedEditor: View {
    let feedId: String
    var onShow: (MediaFeed) -> Void

    @EnvironmentObject private var store: AppStore
    @State private var input = ""
    @State private var note: String?
    @State private var showWeb = false
    @State private var showImport = false

    var body: some View {
        if let f = store.feed(feedId) {
            form(f)
        } else {
            Text(tr("feedGone")).foregroundStyle(.secondary)
        }
    }

    private func form(_ f: MediaFeed) -> some View {
        Form {
            Section {
                TextField(tr("feedName"), text: Binding(
                    get: { store.feed(feedId)?.name ?? "" },
                    set: { v in store.updateFeed(feedId) { $0.name = String(v.prefix(60)) } }
                ))
                Picker(tr("account"), selection: Binding(
                    get: { store.feed(feedId)?.accountId ?? "default" },
                    set: { v in store.updateFeed(feedId) { $0.accountId = v } }
                )) {
                    ForEach(store.state.accounts) { a in Text(store.accountName(a.id)).tag(a.id) }
                }
            } footer: {
                Text(f.kind == .tumblrDashboard ? tr("feedDashFoot") : tr("feedUsersFoot"))
            }

            if f.kind == .tumblrDashboard {
                Section {
                    Button {
                        showWeb = true
                    } label: {
                        Label(tr("feedOpenDash"), systemImage: "safari")
                    }
                } footer: {
                    Text(tr("feedOpenDashFoot"))
                }
            } else {
                Section {
                    Toggle(tr("feedUseApi"), isOn: Binding(
                        get: { store.feed(feedId)?.useApi ?? true },
                        set: { v in store.updateFeed(feedId) { $0.useApi = v } }
                    ))
                    if f.useApi && store.state.settings.tumblrApiKey.trimmed.isEmpty {
                        Text(tr("tbNoKey")).font(.footnote).foregroundStyle(.orange)
                    }
                } footer: {
                    Text(tr("feedUseApiFoot"))
                }

                Section {
                    HStack {
                        TextField(tr("feedAddPlaceholder"), text: $input)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit(add)
                        Button(tr("add"), action: add)
                            .disabled(input.trimmed.isEmpty)
                    }
                    if let note {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                    Button {
                        showImport = true
                    } label: {
                        Label(tr("feedImport"), systemImage: "person.crop.circle.badge.plus")
                    }
                    ForEach(f.users, id: \.self) { u in
                        Text(u)
                    }
                    .onDelete { idx in
                        store.updateFeed(feedId) { $0.users.remove(atOffsets: idx) }
                    }
                } header: {
                    Text(tr("feedUsersN", ["n": f.users.count]))
                } footer: {
                    Text(tr("feedAddFoot"))
                }
            }

            Section {
                Button {
                    onShow(f)
                } label: {
                    Label(tr("feedShow"), systemImage: "photo.on.rectangle")
                }
            }
        }
        .navigationTitle(f.name.trimmed.isEmpty ? tr("feedUnnamed") : f.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showWeb) {
            if let tab = store.sourceTab(f.sourceTabId) {
                FeedWebSheet(tab: tab)
            }
        }
        .sheet(isPresented: $showImport) {
            FollowingImportSheet(accountId: f.accountId, existing: Set(f.users)) { names in
                let before = store.feed(feedId)?.users.count ?? 0
                store.updateFeed(feedId) { $0.users += names }
                let after = store.feed(feedId)?.users.count ?? 0
                note = tr("feedAdded", ["n": after - before])
            }
        }
    }

    private func add() {
        let names = Feeds.parseInput(input)
        guard !names.isEmpty else {
            note = tr("feedBadName")
            return
        }
        let before = store.feed(feedId)?.users.count ?? 0
        store.updateFeed(feedId) { $0.users += names }
        let after = store.feed(feedId)?.users.count ?? 0
        note = after > before ? tr("feedAdded", ["n": after - before]) : tr("feedAlready")
        input = ""
    }
}

/// Mở trang chạy ngầm của nhóm Dashboard (để đăng nhập Tumblr hoặc xem trang)
struct FeedWebSheet: View {
    let tab: Tab
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var web: WebTab?

    var body: some View {
        NavigationStack {
            Group {
                if let web {
                    WebViewHost(webView: web.webView)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(tr("feedKindDash"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("close")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { web?.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
        }
        .onAppear {
            if web == nil { web = model.pool.webTab(for: tab) }
        }
    }
}

/// Nhập blog từ trang tumblr.com/following của tài khoản (chỉ đọc danh sách, không đổi gì)
struct FollowingImportSheet: View {
    let accountId: String
    let existing: Set<String>
    var onAdd: ([String]) -> Void

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var web: WebTab?
    @State private var tabId = "import:" + makeUid()

    var body: some View {
        NavigationStack {
            Group {
                if let web {
                    FollowingImportBody(web: web, existing: existing) { names in
                        onAdd(names)
                        dismiss()
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(tr("feedImport"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("cancel")) { dismiss() }
                }
            }
        }
        .onAppear {
            guard web == nil else { return }
            var t = Tab(url: Feeds.followingUrl, title: "Following", accountId: accountId)
            t.id = tabId
            web = model.pool.webTab(for: t)
        }
        .onDisappear {
            web?.stopScroll()
            model.pool.close(tabId)
            model.posts.forgetTab(tabId)
        }
    }
}

private struct FollowingImportBody: View {
    @ObservedObject var web: WebTab
    let existing: Set<String>
    var onAdd: ([String]) -> Void
    @State private var unchecked = Set<String>()

    private var newOnes: [String] { web.foundBlogs.filter { !existing.contains($0) } }
    private var chosen: [String] { newOnes.filter { !unchecked.contains($0) } }

    var body: some View {
        VStack(spacing: 0) {
            WebViewHost(webView: web.webView)
                .frame(height: 260)
            HStack {
                if web.scrolling {
                    Button(role: .destructive) { web.stopScroll() } label: {
                        Label(tr("stop") + " (\(web.scrollCount))", systemImage: "stop.circle")
                    }
                } else {
                    Button { web.autoscroll(times: 0) } label: {
                        Label(tr("feedScrollAll"), systemImage: "arrow.down.to.line")
                    }
                }
                Spacer()
                Button {
                    Task { await web.scanFollowingLinks() }
                } label: {
                    Label(tr("feedScan"), systemImage: "text.viewfinder")
                }
            }
            .buttonStyle(.bordered)
            .font(.footnote)
            .padding(8)
            List {
                Section {
                    if web.foundBlogs.isEmpty {
                        Text(tr("feedImportHint")).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(newOnes, id: \.self) { name in
                        Button {
                            if unchecked.contains(name) { unchecked.remove(name) } else { unchecked.insert(name) }
                        } label: {
                            HStack {
                                Image(systemName: unchecked.contains(name) ? "circle" : "checkmark.circle.fill")
                                    .foregroundStyle(unchecked.contains(name) ? Color.secondary : Color.accentColor)
                                Text(name).foregroundStyle(.primary)
                            }
                        }
                    }
                } header: {
                    Text(tr("feedFound", ["n": web.foundBlogs.count, "new": newOnes.count]))
                }
            }
            .listStyle(.plain)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(tr("feedAddN", ["n": chosen.count])) { onAdd(chosen) }
                    .disabled(chosen.isEmpty)
            }
        }
    }
}
