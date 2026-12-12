import SwiftUI

/// Màn hình Media: chọn nguồn (tất cả / một nhóm / một tab) rồi hiện lưới
struct MediaScreen: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationStack {
            MediaGridView(spec: spec, title: title, showSourcePicker: true)
        }
    }

    private var title: String {
        let src = store.state.settings.media.source
        if src.hasPrefix(Feeds.tabPrefix), let f = store.feed(String(src.dropFirst(Feeds.tabPrefix.count))) { return f.name }
        return tr("navMedia")
    }

    private var spec: MediaSpec {
        let src = store.state.settings.media.source
        let all = store.state.workspaces
        let allTabs = all.flatMap { $0.tabs.map(\.id) }
        if src.hasPrefix("ws:"), let w = all.first(where: { $0.id == String(src.dropFirst(3)) }) { return .tabs(w.tabs.map(\.id)) }
        if src.hasPrefix("tab:") { return .tabs([String(src.dropFirst(4))]) }
        if src.hasPrefix(Feeds.tabPrefix), let f = store.feed(String(src.dropFirst(Feeds.tabPrefix.count))) {
            switch f.kind {
            case .tumblrDashboard:
                return MediaSpec(key: src, tabIds: [f.sourceTabId], users: nil, platform: nil,
                                 scrollTabIds: [f.sourceTabId], apiFeed: nil, sortByDate: true)
            case .users:
                // Bài của các user này thấy ở mọi tab, mọi nhóm, cộng bài lấy qua API
                let feedTabs = store.state.feeds.map(\.sourceTabId)
                let users = Set(f.users)
                let apiOn = f.useApi && !store.state.settings.tumblrApiKey.trimmed.isEmpty
                // Không dùng API: "Tải thêm" cuộn các tab Tumblr mở blog của những user này
                let blogTabs = all.flatMap(\.tabs).filter { t in
                    t.platform == .tumblr && Feeds.normalizeBlog(t.url).map { users.contains($0) } == true
                }.map(\.id)
                return MediaSpec(key: src + ":" + f.users.joined(separator: ","), tabIds: allTabs + feedTabs, users: users,
                                 platform: f.platform, scrollTabIds: blogTabs, apiFeed: apiOn ? f : nil, sortByDate: true)
            }
        }
        return .tabs(allTabs)
    }
}

/// Lưới Media dạng masonry: lọc ảnh/video/gif, ẩn repost, ẩn đã tải, tìm theo caption/user, chọn nhiều rồi tải
struct MediaGridView: View {
    let spec: MediaSpec
    let title: String
    var showSourcePicker = false

    init(spec: MediaSpec, title: String, showSourcePicker: Bool = false) {
        self.spec = spec
        self.title = title
        self.showSourcePicker = showSourcePicker
    }

    init(tabIds: [String], title: String, showSourcePicker: Bool = false) {
        self.init(spec: .tabs(tabIds), title: title, showSourcePicker: showSourcePicker)
    }

    /// Có cách nào để tải thêm không
    private var canLoadMore: Bool { spec.apiFeed != nil || !spec.scrollTabIds.isEmpty }

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var history: DownloadHistory
    @EnvironmentObject private var downloader: Downloader
    @EnvironmentObject private var more: MoreLoader

    @State private var search = ""
    @State private var footerVisible = false
    @State private var showFeeds = false
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var lightbox: LightboxRoute?
    @State private var flash: String?

    private var filters: MediaSettings { store.state.settings.media }

    private var items: [MediaItem] {
        _ = posts.version
        _ = history.version
        var list = posts.mediaItems(tabIds: spec.tabIds, users: spec.users, platform: spec.platform, byDate: spec.sortByDate)
        let f = filters
        if f.type != "all" { list = list.filter { $0.media.type.rawValue == f.type } }
        if f.hideReposts { list = list.filter { !$0.post.repost } }
        if f.hideDownloaded { list = list.filter { !history.isDownloaded($0.historyKey) } }
        let q = search.trimmed.lowercased()
        if !q.isEmpty {
            list = list.filter { $0.post.text.lowercased().contains(q) || $0.post.user.lowercased().contains(q) || ($0.post.userName ?? "").lowercased().contains(q) }
        }
        return list
    }

    var body: some View {
        let list = items
        let cols = max(1, store.state.settings.mediaColumns)
        ScrollView {
            if list.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle").font(.system(size: 44)).foregroundStyle(.secondary)
                    Text(tr("mediaEmpty")).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    if let p = more.problem, more.reachedEnd(spec) {
                        Text(p).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                    }
                    if canLoadMore {
                        loadMoreButton.buttonStyle(.bordered).padding(.top, 6)
                    }
                }
                .padding(.top, 80)
                .padding(.horizontal, 30)
            } else {
                LazyVStack(spacing: 0) {
                    Text(tr("mediaCount", ["n": list.count]))
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.top, 4)
                    MasonryGrid(items: list, columns: cols) { item in
                        MediaCell(item: item, selecting: selecting, selected: selected.contains(item.id))
                            .onTapGesture { tap(item, in: list) }
                            .contextMenu { cellMenu(item) }
                    }
                    .padding(.horizontal, 4)
                    loadMoreFooter
                }
            }
        }
        .refreshable {
            if spec.apiFeed != nil {
                let r = await more.refresh(spec)
                if let p = r.problem { show(p) }
            } else {
                more.resetEnd()
                await runLoadMore(manual: true)
            }
        }
        .task(id: spec.key) {
            // Mở một nhóm chưa có bài: tự lấy lượt đầu
            if Feeds.isFeedTab(spec.key), items.isEmpty, canLoadMore, !more.loading {
                await runLoadMore(manual: false)
            }
        }
        .searchable(text: $search, prompt: tr("mediaSearch"))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { filterMenu }
            ToolbarItem(placement: .topBarTrailing) {
                if more.loading {
                    ProgressView()
                } else {
                    Button {
                        more.resetEnd()
                        Task { await runLoadMore(manual: true) }
                    } label: {
                        Image(systemName: "arrow.down.to.line.circle")
                    }
                    .accessibilityLabel(tr("loadMore"))
                    .disabled(!canLoadMore)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? tr("done") : tr("select")) {
                    selecting.toggle()
                    if !selecting { selected = [] }
                }
            }
            if selecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button(tr("selectAll")) { selected = Set(list.map(\.id)) }
                    Spacer()
                    Text(tr("selectedN", ["n": selected.count])).font(.footnote)
                    Spacer()
                    Button {
                        let chosen = list.filter { selected.contains($0.id) }
                        let r = downloader.enqueue(items: chosen)
                        show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                        selected = []
                        selecting = false
                    } label: {
                        Label(tr("download"), systemImage: "arrow.down.circle.fill")
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
        .overlay(alignment: .top) {
            if let flash {
                Text(flash).font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .sheet(isPresented: $showFeeds) {
            NavigationStack { FeedsScreen() }
        }
        .fullScreenCover(item: $lightbox) { r in
            LightboxView(items: r.items, index: r.index)
        }
    }

    // MARK: - Tải thêm

    private var loadMoreButton: some View {
        Button {
            more.resetEnd()
            Task { await runLoadMore(manual: true) }
        } label: {
            Label(tr("loadMore"), systemImage: "arrow.down.to.line")
        }
        .disabled(more.loading)
    }

    /// Cuối lưới: đang tải / hết bài + Thử lại / (khi tìm kiếm) nút Tải thêm.
    /// Hiện ra trên màn hình thì tự tải thêm.
    private var loadMoreFooter: some View {
        VStack(spacing: 8) {
            if more.loading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(tr("loadingMore")).foregroundStyle(.secondary)
                }
            } else if more.reachedEnd(spec) {
                if let p = more.problem {
                    Text(p).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                } else {
                    Text(tr("noMore")).foregroundStyle(.secondary)
                }
                Button(tr("retry")) {
                    more.resetEnd()
                    Task { await runLoadMore(manual: true) }
                }
                .buttonStyle(.bordered)
            } else if !search.trimmed.isEmpty {
                Text(tr("searchNoAuto")).font(.footnote).foregroundStyle(.secondary)
                loadMoreButton.buttonStyle(.bordered)
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, minHeight: 60)
        .padding(.vertical, 12)
        .onAppear {
            footerVisible = true
            autoLoad()
        }
        .onDisappear { footerVisible = false }
    }

    /// Tự tải thêm khi cuối lưới đang hiện (không khi đang tìm, hoặc đã hết bài)
    private func autoLoad() {
        guard footerVisible, !more.loading, search.trimmed.isEmpty, canLoadMore, !more.reachedEnd(spec) else { return }
        Task {
            await runLoadMore(manual: false)
            // Lượt này không có gì mới mà cuối lưới vẫn đang hiện: thử tiếp (tối đa 3 lượt rỗng)
            try? await Task.sleep(nanoseconds: 300_000_000)
            autoLoad()
        }
    }

    private func runLoadMore(manual: Bool) async {
        let r = await more.loadMore(spec)
        guard manual else { return }
        if let p = r.problem {
            show(p)
        } else if r.tabs == 0 {
            show(spec.apiFeed != nil ? tr("noMore") : tr("moreNoTabs"))
        } else if r.added > 0 {
            show(tr("moreAdded", ["n": r.added]))
        } else {
            show(tr("moreNone"))
        }
    }

    private func tap(_ item: MediaItem, in list: [MediaItem]) {
        if selecting {
            if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
        } else if let i = list.firstIndex(where: { $0.id == item.id }) {
            lightbox = LightboxRoute(items: list, index: i)
        }
    }

    @ViewBuilder
    private func cellMenu(_ item: MediaItem) -> some View {
        Button {
            let r = downloader.enqueue(items: [item])
            show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
        } label: { Label(tr("download"), systemImage: "arrow.down.circle") }
        Button {
            let acc = store.accountId(forTab: item.tabId)
            let r = downloader.enqueue(post: item.post, accountId: acc)
            show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
        } label: { Label(tr("downloadPost", ["n": item.post.media.count]), systemImage: "square.stack") }
        Button {
            search = item.post.user
        } label: { Label(tr("onlyUser", ["user": item.post.user]), systemImage: "person") }
        if !item.post.postUrl.isEmpty {
            Button {
                let acc = store.accountId(forTab: item.tabId)
                _ = store.addTab(quick: item.post.postUrl, accountId: acc)
                show(tr("openedInNewTab"))
            } label: { Label(tr("openPostTab"), systemImage: "plus.square.on.square") }
            ShareLink(item: item.post.postUrl) { Label(tr("share"), systemImage: "square.and.arrow.up") }
        }
    }

    private var filterMenu: some View {
        Menu {
            if showSourcePicker {
                Picker(tr("mediaSource"), selection: $store.state.settings.media.source) {
                    Text(tr("allTabs")).tag("all")
                    ForEach(store.state.feeds) { f in
                        Text("◆ " + f.name).tag(Feeds.tabPrefix + f.id)
                    }
                    ForEach(store.state.workspaces) { w in
                        Text("▣ " + w.name).tag("ws:" + w.id)
                    }
                    ForEach(store.state.workspaces) { w in
                        ForEach(w.tabs) { t in
                            Text("· " + store.tabName(t)).tag("tab:" + t.id)
                        }
                    }
                }
                .pickerStyle(.menu)
                Button {
                    showFeeds = true
                } label: {
                    Label(tr("feeds"), systemImage: "square.stack.3d.up")
                }
            }
            Picker(tr("mediaType"), selection: $store.state.settings.media.type) {
                Text(tr("typeAll")).tag("all")
                Text(tr("typePhoto")).tag("photo")
                Text(tr("typeVideo")).tag("video")
                Text(tr("typeGif")).tag("gif")
            }
            Toggle(tr("hideReposts"), isOn: $store.state.settings.media.hideReposts)
            Toggle(tr("hideDownloaded"), isOn: $store.state.settings.media.hideDownloaded)
            Picker(tr("columns"), selection: $store.state.settings.mediaColumns) {
                ForEach(1...4, id: \.self) { n in Text("\(n)").tag(n) }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
        }
    }

    private func show(_ s: String) {
        withAnimation { flash = s }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation { flash = nil }
        }
    }
}

struct LightboxRoute: Identifiable {
    let id = UUID()
    let items: [MediaItem]
    let index: Int
}

/// Xếp ô vào cột thấp nhất (masonry). Mỗi cột là một LazyVStack nên chỉ vẽ ô đang thấy.
struct MasonryGrid<Cell: View>: View {
    let items: [MediaItem]
    let columns: Int
    let cell: (MediaItem) -> Cell

    init(items: [MediaItem], columns: Int, @ViewBuilder cell: @escaping (MediaItem) -> Cell) {
        self.items = items
        self.columns = columns
        self.cell = cell
    }

    private var split: [[MediaItem]] {
        var cols = Array(repeating: [MediaItem](), count: columns)
        var heights = Array(repeating: 0.0, count: columns)
        for it in items {
            let i = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            cols[i].append(it)
            heights[i] += it.media.aspect
        }
        return cols
    }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            ForEach(Array(split.enumerated()), id: \.offset) { _, col in
                LazyVStack(spacing: 4) {
                    ForEach(col) { it in cell(it) }
                }
            }
        }
    }
}

/// Một ô trong lưới Media
struct MediaCell: View {
    let item: MediaItem
    let selecting: Bool
    let selected: Bool
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var downloader: Downloader
    @EnvironmentObject private var history: DownloadHistory

    var body: some View {
        let acc = store.accountId(forTab: item.tabId)
        Color.clear
            .aspectRatio(1 / item.media.aspect, contentMode: .fit)
            .overlay {
                RemoteImage(url: item.media.gridImage, platform: PlatformID(rawValue: item.post.platform), accountId: acc, maxPixel: 400)
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if item.media.type != .photo {
                    HStack(spacing: 3) {
                        Image(systemName: item.media.type == .gif ? "livephoto" : "play.fill")
                        if let d = item.media.dur, d > 0 { Text(formatDuration(d)) }
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                let st = downloader.state(of: item.historyKey)
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? Color.accentColor : .white)
                        .shadow(radius: 2)
                        .padding(6)
                } else if st == .done {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).background(Circle().fill(.white)).padding(5)
                } else if st == .pending {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue).background(Circle().fill(.white)).padding(5)
                }
            }
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 3) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}
