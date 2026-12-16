import SwiftUI

/// Màn hình Media: chọn nguồn (tất cả / nhóm Media / ★ bộ sưu tập / nhóm tab / một tab) rồi hiện lưới
struct MediaScreen: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var collections: CollectionStore

    var body: some View {
        NavigationStack {
            MediaGridView(spec: spec, title: title, showSourcePicker: true)
        }
    }

    private var title: String {
        let src = store.state.settings.media.source
        if src.hasPrefix(Feeds.tabPrefix), let f = store.feed(String(src.dropFirst(Feeds.tabPrefix.count))) { return f.name }
        if src.hasPrefix(CollectionStore.sourcePrefix), let c = collections.get(String(src.dropFirst(CollectionStore.sourcePrefix.count))) { return "★ " + c.name }
        return tr("navMedia")
    }

    private var spec: MediaSpec {
        let src = store.state.settings.media.source
        let all = store.state.workspaces
        let allTabs = all.flatMap { $0.tabs.map(\.id) }
        if src.hasPrefix(CollectionStore.sourcePrefix) {
            let id = String(src.dropFirst(CollectionStore.sourcePrefix.count))
            if collections.get(id) != nil {
                return MediaSpec(key: src, tabIds: [], users: nil, platform: nil, scrollTabIds: [], apiFeed: nil, collectionId: id)
            }
        }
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
        return .tabs(allTabs + Feeds.extraTabIds)
    }
}

/// Khóa để tính lại lưới khi đổi nguồn / bộ lọc / số cột
private struct GridKey: Equatable {
    let spec: MediaSpec
    let query: MediaQuery
    let columns: Int
}

/// Trạng thái vuốt để chọn nhiều (như app Ảnh)
private struct SwipeSelect {
    var active = false
    var ignored = false
    var startIndex = 0
    var adding = true
    var base = Set<String>()
    var index: [String: Int] = [:]
}

/// Lưới Media dạng masonry: lọc, xếp, nhóm, tìm không dấu, chọn nhiều rồi tải, ★ bộ sưu tập
struct MediaGridView: View {
    let spec: MediaSpec
    let title: String
    var showSourcePicker = false
    /// Màn hình "Từ lần trước": chỉ bài thấy lần đầu sau mốc này, có chip lọc user
    var since: Double = 0

    init(spec: MediaSpec, title: String, showSourcePicker: Bool = false, since: Double = 0) {
        self.spec = spec
        self.title = title
        self.showSourcePicker = showSourcePicker
        self.since = since
    }

    init(tabIds: [String], title: String, showSourcePicker: Bool = false) {
        self.init(spec: .tabs(tabIds), title: title, showSourcePicker: showSourcePicker)
    }

    /// Có cách nào để tải thêm không
    private var canLoadMore: Bool { since == 0 && spec.collectionId == nil && (spec.apiFeed != nil || !spec.scrollTabIds.isEmpty) }

    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var history: DownloadHistory
    @EnvironmentObject private var downloader: Downloader
    @EnvironmentObject private var more: MoreLoader
    @EnvironmentObject private var collections: CollectionStore
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var jobs: JobCenter
    @State private var storyRoute: StoryRoute?
    @State private var similarOf: MediaItem?
    @State private var faceOf: MediaItem?
    @State private var showPeople = false

    @StateObject private var grid = MediaGridModel()
    @State private var frames = CellFrames()
    @State private var swipe = SwipeSelect()

    @State private var search = ""
    @State private var footerVisible = false
    @State private var showFeeds = false
    @State private var selecting = false
    @State private var selected = Set<String>()
    @State private var lightbox: LightboxRoute?
    @State private var flash: String?
    @State private var collapsed = Set<String>()
    @State private var chipUsers = Set<String>()

    // ★ Bộ sưu tập
    @State private var askNewCollection = false
    @State private var newCollectionName = ""
    @State private var pendingForCollection: [MediaItem] = []
    @State private var askRename = false
    @State private var renameText = ""
    @State private var askDeleteCollection = false

    // 🌅 Từ lần trước
    @AppStorage("mediaSeenMark") private var seenMark: Double = 0
    @State private var newSinceCount = 0
    @State private var showNewSince = false
    @State private var newSinceFrom: Double = 0

    private var filters: MediaSettings { store.state.settings.media }

    private var query: MediaQuery {
        var q = MediaQuery(settings: filters, search: search)
        q.since = since
        q.users = chipUsers.isEmpty ? nil : chipUsers
        return q
    }

    private var columns: Int { max(1, store.state.settings.mediaColumns) }

    private var key: GridKey { GridKey(spec: spec, query: query, columns: columns) }

    private var visibleRows: [GridRow] {
        if collapsed.isEmpty { return grid.rows }
        return grid.rows.filter { row in
            if case .header = row.kind { return true }
            return !collapsed.contains(row.section)
        }
    }

    var body: some View {
        let rows = visibleRows
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    // Đầu lưới: đang thấy thì bài mới chèn thẳng lên đầu
                    Color.clear.frame(height: 1).id("top")
                        .onAppear {
                            grid.atTop = true
                            if grid.newCount > 0 { refresh(immediate: true, release: true) }
                        }
                        .onDisappear { grid.atTop = false }
                    if showSourcePicker && since == 0 && newSinceCount > 0 { newSinceCard }
                    if since > 0 && !grid.topUsers.isEmpty { userChips }
                    if grid.ready && rows.isEmpty {
                        emptyView
                    } else {
                        Text(tr("mediaCount", ["n": grid.total]))
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                        ForEach(rows) { row in
                            rowView(row)
                        }
                        if canLoadMore { loadMoreFooter }
                    }
                }
                .coordinateSpace(name: "mgrid")
                .simultaneousGesture(swipeGesture, including: selecting ? .all : .subviews)
            }
            .overlay(alignment: .trailing) {
                if rows.count >= 6 {
                    FastScroller(count: rows.count, labels: scrollLabels(rows)) { i in
                        proxy.scrollTo(rows[i].id, anchor: .top)
                    }
                }
            }
            .overlay(alignment: .top) {
                VStack(spacing: 6) {
                    if grid.newCount > 0 {
                        Button {
                            refresh(immediate: true, release: true)
                            withAnimation { proxy.scrollTo("top", anchor: .top) }
                        } label: {
                            Text(tr("newItems", ["n": grid.newCount]))
                                .font(.callout.bold())
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    if let flash {
                        Text(flash).font(.callout)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.top, 8)
            }
        }
        .refreshable {
            guard canLoadMore else { return }
            if spec.apiFeed != nil {
                let r = await more.refresh(spec)
                if let p = r.problem { show(p) }
            } else {
                more.resetEnd()
                await runLoadMore(manual: true)
            }
        }
        .task(id: key) {
            frames.frames = [:]
            refresh(immediate: true)
        }
        .task(id: spec.key) {
            // Mở một nhóm chưa có bài: tự lấy lượt đầu
            if Feeds.isFeedTab(spec.key), canLoadMore, !more.loading,
               posts.mediaItems(tabIds: spec.tabIds, users: spec.users, platform: spec.platform).isEmpty {
                await runLoadMore(manual: false)
            }
        }
        .onReceive(posts.$version.dropFirst()) { _ in
            refresh(immediate: false)
            updateNewSince()
        }
        .onReceive(history.$version.dropFirst()) { _ in
            if query.hideDownloaded || query.sort == "notDownloaded" { refresh(immediate: false) }
        }
        .onReceive(collections.$list.dropFirst()) { _ in
            if spec.collectionId != nil { refresh(immediate: true) }
        }
        .onReceive(jobs.$title.dropFirst()) { t in
            // Việc dài vừa xong (kiểm tra bài đã xóa, phân tích ảnh): vẽ lại để thấy kết quả
            if t == nil { refresh(immediate: true) }
        }
        .sheet(item: $storyRoute) { r in
            StorySheet(route: r)
        }
        .sheet(item: $similarOf) { it in
            SimilarSheet(item: it, pool: grid.flat)
        }
        .sheet(item: $faceOf) { it in
            FaceSearchSheet(item: it, pool: grid.flat)
        }
        .sheet(isPresented: $showPeople) {
            PeopleSheet(pool: grid.flat)
        }
        .onChange(of: more.loading) { _, loading in
            if loading {
                grid.appending = true
            } else {
                // Bài cuối của lượt "Tải thêm" có thể tới trễ một chút
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if !more.loading { grid.appending = false }
                }
            }
        }
        .onAppear {
            if seenMark == 0 { seenMark = nowMs() }
            updateNewSince()
        }
        .searchable(text: $search, prompt: tr("mediaSearch"))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showFeeds) {
            NavigationStack { FeedsScreen() }
        }
        .sheet(isPresented: $showNewSince, onDismiss: {
            seenMark = nowMs()
            newSinceCount = 0
        }) {
            NewSinceSheet(spec: allSpec, since: newSinceFrom)
        }
        .fullScreenCover(item: $lightbox) { r in
            LightboxView(items: r.items, index: r.index)
        }
        .alert(tr("newCollection"), isPresented: $askNewCollection) {
            TextField(tr("collectionName"), text: $newCollectionName)
            Button(tr("create")) {
                let id = collections.create(name: newCollectionName)
                addToCollection(pendingForCollection, id)
                newCollectionName = ""
            }
            Button(tr("cancel"), role: .cancel) { newCollectionName = "" }
        }
        .alert(tr("renameCollection"), isPresented: $askRename) {
            TextField(tr("collectionName"), text: $renameText)
            Button(tr("done")) {
                if let id = spec.collectionId { collections.rename(id, to: renameText) }
            }
            Button(tr("cancel"), role: .cancel) {}
        }
        .confirmationDialog(tr("deleteCollectionAsk"), isPresented: $askDeleteCollection, titleVisibility: .visible) {
            Button(tr("deleteCollection"), role: .destructive) {
                if let id = spec.collectionId {
                    collections.delete(id)
                    store.state.settings.media.source = "all"
                }
            }
        }
    }

    private func refresh(immediate: Bool, release: Bool = false) {
        grid.refresh(.init(spec: spec, query: query, columns: columns), posts: posts, history: history,
                     collections: collections, immediate: immediate, release: release)
    }

    // MARK: - Dòng của lưới

    @ViewBuilder
    private func rowView(_ row: GridRow) -> some View {
        switch row.kind {
        case .header(let t, let n):
            let isCollapsed = collapsed.contains(row.section)
            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    if isCollapsed { collapsed.remove(row.section) } else { collapsed.insert(row.section) }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down").font(.caption.bold())
                    Text(t).font(.subheadline.bold()).lineLimit(1)
                    Text("\(n)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button {
                    let items = sectionItems(row.section)
                    let r = downloader.enqueue(items: items)
                    show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                } label: { Label(tr("downloadGroup"), systemImage: "arrow.down.circle") }
                if filters.group == "user", let first = sectionItems(row.section).first {
                    fetchAllButton(first)
                }
            }
        case .chunk(let cols):
            HStack(alignment: .top, spacing: 4) {
                ForEach(cols.indices, id: \.self) { ci in
                    VStack(spacing: 4) {
                        ForEach(cols[ci]) { item in cell(item) }
                    }
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
    }

    private func cell(_ item: MediaItem) -> some View {
        MediaCell(item: item, selecting: selecting, selected: selected.contains(item.id))
            .onTapGesture { tap(item) }
            .contextMenu {
                cellMenu(item)
            } preview: {
                MediaPeek(item: item)
            }
            .onGeometryChange(for: CGRect.self) { g in
                g.frame(in: .named("mgrid"))
            } action: { r in
                frames.frames[item.id] = r
            }
    }

    private func sectionItems(_ section: String) -> [MediaItem] {
        var out: [MediaItem] = []
        for row in grid.rows where row.section == section {
            if case .chunk(let cols) = row.kind {
                for c in cols { out.append(contentsOf: c) }
            }
        }
        return out
    }

    /// Nhãn (tháng / user) cho từng dòng đang hiện, để thanh cuộn nhanh hiện khi kéo
    private func scrollLabels(_ rows: [GridRow]) -> [String] {
        var byId: [String: String] = [:]
        for m in grid.marks where m.row < grid.rows.count { byId[grid.rows[m.row].id] = m.label }
        var out: [String] = []
        var cur = ""
        for r in rows {
            if let l = byId[r.id] { cur = l }
            out.append(cur)
        }
        return out
    }

    private var emptyView: some View {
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
    }

    // MARK: - 🌅 Từ lần trước

    private var allSpec: MediaSpec {
        let tabs = store.state.workspaces.flatMap { $0.tabs.map(\.id) } + store.state.feeds.map(\.sourceTabId) + Feeds.extraTabIds
        return MediaSpec(key: "new-since", tabIds: tabs, users: nil, platform: nil, scrollTabIds: [], apiFeed: nil)
    }

    private func updateNewSince() {
        guard showSourcePicker, since == 0, seenMark > 0 else { return }
        newSinceCount = posts.newMediaCount(since: seenMark)
    }

    private var newSinceCard: some View {
        HStack(spacing: 10) {
            Text("🌅").font(.title2)
            Text(tr("newSince", ["n": newSinceCount])).font(.callout).lineLimit(2)
            Spacer()
            Button(tr("view")) {
                newSinceFrom = seenMark
                showNewSince = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button {
                seenMark = nowMs()
                newSinceCount = 0
            } label: {
                Image(systemName: "xmark").font(.caption.bold())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 8)
        .padding(.top, 6)
    }

    private var userChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(tr("chipAll"), on: chipUsers.isEmpty) { chipUsers = [] }
                ForEach(grid.topUsers) { u in
                    let k = u.user.lowercased()
                    chip("@\(u.user) \(u.count)", on: chipUsers.contains(k)) {
                        if chipUsers.contains(k) { chipUsers.remove(k) } else { chipUsers.insert(k) }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    private func chip(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.footnote)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(on ? Color.accentColor : Color.gray.opacity(0.2), in: Capsule())
                .foregroundStyle(on ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Vuốt để chọn nhiều

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named("mgrid"))
            .onChanged { v in
                guard selecting else { return }
                if !swipe.active {
                    if swipe.ignored { return }
                    // Vuốt ngang mới là chọn; vuốt dọc là cuộn
                    if abs(v.translation.width) < abs(v.translation.height) {
                        swipe.ignored = true
                        return
                    }
                    var index: [String: Int] = [:]
                    for (i, it) in grid.flat.enumerated() { index[it.id] = i }
                    guard let id = frames.id(at: v.startLocation), let i = index[id] else {
                        swipe.ignored = true
                        return
                    }
                    swipe = SwipeSelect(active: true, ignored: false, startIndex: i, adding: !selected.contains(id), base: selected, index: index)
                }
                guard let id = frames.id(at: v.location), let j = swipe.index[id] else { return }
                var s = swipe.base
                for k in min(swipe.startIndex, j)...max(swipe.startIndex, j) where k < grid.flat.count {
                    let iid = grid.flat[k].id
                    if swipe.adding { s.insert(iid) } else { s.remove(iid) }
                }
                selected = s
            }
            .onEnded { _ in swipe = SwipeSelect() }
    }

    // MARK: - Thanh công cụ

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { filterMenu }
        if canLoadMore {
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
                }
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
                Button(tr("selectAll")) { selected = Set(grid.flat.map(\.id)) }
                Spacer()
                Text(tr("selectedN", ["n": selected.count])).font(.footnote)
                Spacer()
                if let cid = spec.collectionId {
                    Button(role: .destructive) {
                        collections.remove(selected, from: cid)
                        selected = []
                    } label: {
                        Image(systemName: "star.slash")
                    }
                    .disabled(selected.isEmpty)
                } else {
                    collectionMenu(chosenItems) {
                        Image(systemName: "star")
                    }
                    .disabled(selected.isEmpty)
                }
                Button {
                    let r = downloader.enqueue(items: chosenItems())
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

    private func chosenItems() -> [MediaItem] { grid.flat.filter { selected.contains($0.id) } }

    /// Menu "Thêm vào ★ bộ sưu tập" (danh sách + tạo mới)
    private func collectionMenu<L: View>(_ items: @escaping () -> [MediaItem], @ViewBuilder label: () -> L) -> some View {
        Menu {
            ForEach(collections.list) { c in
                Button("★ " + c.name) { addToCollection(items(), c.id) }
            }
            Button {
                pendingForCollection = items()
                askNewCollection = true
            } label: {
                Label(tr("newCollection"), systemImage: "plus")
            }
        } label: {
            label()
        }
    }

    private func addToCollection(_ items: [MediaItem], _ id: String) {
        let n = collections.add(items, to: id)
        show(tr("addedToCollection", ["n": n, "name": collections.get(id)?.name ?? ""]))
        if selecting {
            selected = []
            selecting = false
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
        grid.appending = true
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

    private func tap(_ item: MediaItem) {
        if selecting {
            if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) }
        } else if let i = grid.flat.firstIndex(where: { $0.id == item.id }) {
            lightbox = LightboxRoute(items: grid.flat, index: i)
        }
    }

    @ViewBuilder
    private func cellMenu(_ item: MediaItem) -> some View {
        Button {
            let r = downloader.enqueue(items: [item])
            show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
        } label: { Label(tr("download"), systemImage: "arrow.down.circle") }
        if item.post.media.count > 1 {
            Button {
                let acc = store.accountId(forTab: item.tabId)
                let r = downloader.enqueue(post: item.post, accountId: acc)
                show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
            } label: { Label(tr("downloadPost", ["n": item.post.media.count]), systemImage: "square.stack") }
        }
        if let cid = spec.collectionId {
            Button(role: .destructive) {
                collections.remove([item.id], from: cid)
            } label: { Label(tr("removeFromCollection"), systemImage: "star.slash") }
        } else {
            collectionMenu({ [item] }) {
                Label(tr("addToCollection"), systemImage: "star")
            }
        }
        Button {
            search = "@" + item.post.user
        } label: { Label(tr("onlyUser", ["user": item.post.user]), systemImage: "person") }
        fetchAllButton(item)
        if let p = PlatformID(rawValue: item.post.platform), p == .ig || p == .fb {
            Button {
                storyRoute = StoryRoute(platform: p, user: item.post.user, accountId: store.accountId(forTab: item.tabId))
            } label: { Label(tr("viewStory", ["user": item.post.user]), systemImage: "circle.dashed") }
        }
        if item.post.platform == "bsky" || item.post.platform == "tumblr" {
            watchButton(item)
        }
        if item.media.type != .video {
            Button {
                similarOf = item
            } label: { Label(tr("findSimilar"), systemImage: "square.on.square.dashed") }
            Button {
                faceOf = item
            } label: { Label(tr("findPerson"), systemImage: "person.crop.square") }
        }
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
                    ForEach(collections.list) { c in
                        Text("★ " + c.name).tag(CollectionStore.sourcePrefix + c.id)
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
                if let cid = spec.collectionId {
                    Button {
                        renameText = collections.get(cid)?.name ?? ""
                        askRename = true
                    } label: { Label(tr("renameCollection"), systemImage: "pencil") }
                    Button(role: .destructive) {
                        askDeleteCollection = true
                    } label: { Label(tr("deleteCollection"), systemImage: "trash") }
                }
            }
            Picker(tr("mediaType"), selection: $store.state.settings.media.type) {
                ForEach(MediaQuery.types, id: \.self) { t in Text(tr("type_" + t)).tag(t) }
            }
            Picker(tr("sortLabel"), selection: $store.state.settings.media.sort) {
                ForEach(MediaQuery.sorts, id: \.self) { t in Text(tr("sort_" + t)).tag(t) }
            }
            .pickerStyle(.menu)
            Picker(tr("groupLabel"), selection: $store.state.settings.media.group) {
                ForEach(MediaQuery.groups, id: \.self) { t in Text(tr("group_" + t)).tag(t) }
            }
            .pickerStyle(.menu)
            if filters.group == "user" {
                Picker(tr("groupSortLabel"), selection: $store.state.settings.media.groupSort) {
                    ForEach(MediaQuery.groupSorts, id: \.self) { t in Text(tr("gsort_" + t)).tag(t) }
                }
                .pickerStyle(.menu)
            }
            if filters.group != "none" {
                Button {
                    collapsed = Set(grid.rows.map(\.section).filter { !$0.isEmpty })
                } label: { Label(tr("collapseAll"), systemImage: "rectangle.compress.vertical") }
                Button {
                    collapsed = []
                } label: { Label(tr("expandAll"), systemImage: "rectangle.expand.vertical") }
            }
            Menu {
                Picker(tr("sizeLabel"), selection: $store.state.settings.media.minSize) {
                    ForEach(MediaQuery.sizes, id: \.self) { t in Text(tr("size_" + t)).tag(t) }
                }
                Picker(tr("orientLabel"), selection: $store.state.settings.media.orient) {
                    ForEach(MediaQuery.orients, id: \.self) { t in Text(tr("orient_" + t)).tag(t) }
                }
                Picker(tr("colorLabel"), selection: $store.state.settings.media.color) {
                    ForEach(MediaQuery.colors, id: \.self) { t in Text(tr("color_" + t)).tag(t) }
                }
                Picker(tr("peopleLabel"), selection: $store.state.settings.media.people) {
                    ForEach(MediaQuery.peoples, id: \.self) { t in Text(tr("people_" + t)).tag(t) }
                }
                Toggle(tr("hideDupes"), isOn: $store.state.settings.media.hideDupes)
                Toggle(tr("goneOnly"), isOn: $store.state.settings.media.goneOnly)
                Text(tr("colorNote"))
                Divider()
                Button {
                    let items = grid.flat
                    Task { await ImageScanner.scan(items, model: model) }
                } label: { Label(tr("scanGrid"), systemImage: "wand.and.stars") }
                .disabled(jobs.running)
                Button {
                    showPeople = true
                } label: { Label(tr("peopleTitle"), systemImage: "person.2.crop.square.stack") }
                Button {
                    let list = grid.flat.map(\.post)
                    Task {
                        guard jobs.start(tr("goneTitle")) else { return }
                        let r = await GoneChecker.shared.check(list, jobs: jobs)
                        jobs.finish(tr("goneDone", ["n": r.checked, "g": r.gone]))
                    }
                } label: { Label(tr("goneCheck"), systemImage: "trash.slash") }
                .disabled(jobs.running)
            } label: {
                Label(tr("moreFilters"), systemImage: "slider.horizontal.3")
            }
            Toggle(tr("hideReposts"), isOn: $store.state.settings.media.hideReposts)
            Toggle(tr("hideDownloaded"), isOn: $store.state.settings.media.hideDownloaded)
            Picker(tr("columns"), selection: $store.state.settings.mediaColumns) {
                ForEach(1...4, id: \.self) { n in Text("\(n)").tag(n) }
            }
        } label: {
            Image(systemName: query.hasExtraFilter || filters.type != "all" ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
    }

    /// ⇣ Lấy hết bài của user (không có cho Telegram)
    @ViewBuilder
    private func fetchAllButton(_ item: MediaItem) -> some View {
        if let p = PlatformID(rawValue: item.post.platform), p != .tg {
            Button {
                let acc = store.accountId(forTab: item.tabId)
                let tabId = item.tabId
                Task { await model.userFetcher.fetchAll(platform: p, user: item.post.user, tabId: tabId, accountId: acc) }
            } label: { Label(tr("fetchAll", ["user": item.post.user]), systemImage: "arrow.down.to.line.compact") }
            .disabled(jobs.running)
        }
    }

    /// 🔔 Theo dõi user (Bluesky / Tumblr): kiểm tra bài mới mỗi lần mở app
    private func watchButton(_ item: MediaItem) -> some View {
        let key = item.post.platform + ":" + item.post.user
        let on = store.state.settings.watchUsers.contains(key)
        return Button {
            if on {
                store.state.settings.watchUsers.removeAll { $0 == key }
            } else {
                store.state.settings.watchUsers.append(key)
            }
            show(tr(on ? "watchOff" : "watchOn", ["user": item.post.user]))
        } label: {
            Label(tr(on ? "unwatchUser" : "watchUser", ["user": item.post.user]), systemImage: on ? "bell.slash" : "bell")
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

/// 🌅 Media mới từ lần trước, trộn mọi tab và nhóm, có chip lọc user
struct NewSinceSheet: View {
    let spec: MediaSpec
    let since: Double
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MediaGridView(spec: spec, title: tr("newSinceTitle"), since: since)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("done")) { dismiss() }
                    }
                }
        }
    }
}

struct LightboxRoute: Identifiable {
    let id = UUID()
    let items: [MediaItem]
    let index: Int
}

/// Thanh cuộn nhanh bên phải (giống app Ảnh): kéo để nhảy, hiện tháng / user đang tới
struct FastScroller: View {
    let count: Int
    let labels: [String]
    let jump: (Int) -> Void

    @State private var dragging = false
    @State private var fraction: Double = 0
    @State private var lastIndex = -1

    var body: some View {
        GeometryReader { g in
            let h = max(1, g.size.height)
            Capsule()
                .fill(Color.secondary.opacity(dragging ? 0.45 : 0.18))
                .frame(width: dragging ? 6 : 4)
                .frame(maxHeight: .infinity)
                .frame(width: 18)
                .contentShape(Rectangle())
                .overlay(alignment: .top) {
                    if dragging {
                        let i = index(for: fraction)
                        let label = i < labels.count ? labels[i] : ""
                        if !label.isEmpty {
                            Text(label)
                                .font(.footnote.bold())
                                .fixedSize()
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                                .offset(x: -70, y: min(max(0, fraction * h - 14), h - 30))
                                .allowsHitTesting(false)
                        }
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            dragging = true
                            fraction = min(1, max(0, v.location.y / h))
                            let i = index(for: fraction)
                            if i != lastIndex {
                                lastIndex = i
                                jump(i)
                            }
                        }
                        .onEnded { _ in
                            dragging = false
                            lastIndex = -1
                        }
                )
        }
        .frame(width: 18)
        .padding(.vertical, 8)
    }

    private func index(for f: Double) -> Int {
        guard count > 1 else { return 0 }
        return min(count - 1, max(0, Int((f * Double(count - 1)).rounded())))
    }
}

/// Nhấn giữ một ô: xem lớn hơn (như Peek của iOS)
struct MediaPeek: View {
    let item: MediaItem
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let w: CGFloat = 340
        let h = min(560, w * CGFloat(item.media.aspect))
        RemoteImage(url: item.media.bigImage ?? item.media.gridImage, platform: PlatformID(rawValue: item.post.platform),
                    accountId: store.accountId(forTab: item.tabId), maxPixel: 1200, contentMode: .fit)
            .frame(width: w, height: h)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("@" + item.post.user).font(.caption.bold())
                    if !item.post.text.isEmpty {
                        Text(item.post.text).font(.caption2).lineLimit(2)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial)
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

    var body: some View {
        let acc = store.accountId(forTab: item.tabId)
        let colorId: String? = item.media.type == .video ? nil : item.id
        Color.clear
            .aspectRatio(1 / item.media.aspect, contentMode: .fit)
            .overlay {
                RemoteImage(url: item.media.gridImage, platform: PlatformID(rawValue: item.post.platform), accountId: acc, maxPixel: 400, colorId: colorId)
            }
            .clipped()
            .overlay(alignment: .bottomLeading) {
                if item.media.type != .photo {
                    HStack(spacing: 3) {
                        if item.media.type == .gif {
                            Text("GIF")
                        } else {
                            Image(systemName: "play.fill")
                            if let d = item.media.dur, d > 0 { Text(formatDuration(d)) }
                        }
                    }
                    .font(.caption2.bold())
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(5)
                }
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 3) {
                    if item.post.story == true { badge(tr("badgeStory")) }
                    if GoneChecker.shared.isGone(item.post.key) { badge(tr("badgeGone")) }
                    if item.post.media.count > 1 { badge("\(item.index + 1)/\(item.post.media.count)") }
                }
                .padding(5)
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

    private func badge(_ s: String) -> some View {
        Text(s)
            .font(.caption2.bold())
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
    }
}


// MARK: - Story

struct StoryRoute: Identifiable {
    let platform: PlatformID
    let user: String
    let accountId: String
    var id: String { platform.rawValue + ":" + user }
}

/// Tải trang story (như trình duyệt) rồi hiện các story đọc được
struct StorySheet: View {
    let route: StoryRoute
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var problem: String?
    @State private var count = 0

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView(tr("storyLoading"))
                } else if let problem {
                    Text(problem).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(30)
                } else if count == 0 {
                    Text(tr("storyNone", ["user": route.user])).foregroundStyle(.secondary).padding(30)
                } else {
                    MediaGridView(spec: spec, title: tr("storyTitle", ["user": route.user]))
                }
            }
            .navigationTitle(tr("storyTitle", ["user": route.user]))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("done")) { dismiss() }
                }
            }
        }
        .task {
            let r = await model.stories.fetch(platform: route.platform, user: route.user, accountId: route.accountId)
            problem = r.problem
            count = r.count
            loading = false
        }
    }

    private var spec: MediaSpec {
        // IG: chỉ story của người này. FB: tên trong story có thể khác tên trang → hiện mọi story FB đã xem
        let users: Set<String>? = route.platform == .ig ? [route.user.lowercased()] : nil
        return MediaSpec(key: "stories:" + route.id, tabIds: [Feeds.storiesTabId], users: users, platform: route.platform.rawValue,
                         scrollTabIds: [], apiFeed: nil, sortByDate: true)
    }
}

// MARK: - Ảnh giống ảnh này

struct SimilarSheet: View {
    let item: MediaItem
    let pool: [MediaItem]
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var results: [MediaItem]?
    @State private var lightbox: LightboxRoute?

    var body: some View {
        NavigationStack {
            ScrollView {
                content
            }
            .navigationTitle(tr("findSimilar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("done")) { dismiss() }
                }
            }
            .fullScreenCover(item: $lightbox) { r in
                LightboxView(items: r.items, index: r.index)
            }
        }
        .task { await find() }
    }

    @ViewBuilder
    private var content: some View {
        if let results {
            if results.isEmpty {
                Text(tr("similarNone")).foregroundStyle(.secondary).padding(30)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { i, it in
                        MediaCell(item: it, selecting: false, selected: false)
                            .onTapGesture { lightbox = LightboxRoute(items: results, index: i) }
                    }
                }
                .padding(4)
            }
            Text(tr("similarNote")).font(.caption).foregroundStyle(.secondary).padding()
        } else {
            ProgressView().padding(40)
        }
    }

    private func find() async {
        var target = VisionIndex.shared.get(item.id)
        if target == nil || target?.h == 0, let url = item.media.gridImage {
            let cookies = await model.accounts.cookies(for: store.accountId(forTab: item.tabId))
            let img = await ImageLoader.shared.load(url, platform: PlatformID(rawValue: item.post.platform), cookies: cookies, maxPixel: 400, priority: true)
            if let img {
                let id = item.id
                target = await Task.detached { VisionIndex.shared.analyzeNow(id, image: img, full: false) }.value
            }
        }
        guard let t = target, t.h != 0 else {
            results = []
            return
        }
        let snap = VisionIndex.shared.snapshot()
        let list = pool
        let id = item.id
        results = await Task.detached { MediaGrid.similar(to: t, in: list, vision: snap, exclude: id) }.value
    }
}
