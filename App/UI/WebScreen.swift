import SwiftUI

/// Xem trang web của một tab
struct WebScreen: View {
    let tabId: String
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var pool: WebPool
    @State private var webTab: WebTab?

    var body: some View {
        Group {
            if let webTab {
                WebScreenInner(web: webTab)
            } else if store.tab(tabId) == nil {
                Text(tr("tabGone")).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard let tab = store.tab(tabId) else { return }
            webTab = pool.webTab(for: tab)
            model.focusedTabId = tabId
            store.updateTab(tabId) { $0.seenAt = nowMs() }
        }
        .onDisappear {
            pool.captureSnapshot(tabId)
            if model.focusedTabId == tabId { model.focusedTabId = nil }
        }
    }
}

struct WebScreenInner: View {
    @ObservedObject var web: WebTab
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var downloader: Downloader
    @State private var showAddress = false
    @State private var address = ""
    @State private var showMedia = false
    @State private var flash: String?

    private var tab: Tab? { store.tab(web.tabId) }

    var body: some View {
        VStack(spacing: 0) {
            if web.isLoading {
                ProgressView(value: web.progress).progressViewStyle(.linear).frame(height: 2)
            }
            WebViewHost(webView: web.webView)
            if web.scrolling {
                HStack {
                    ProgressView()
                    Text(tr("autoScrolling", ["n": web.scrollCount]))
                    Spacer()
                    Button(tr("stop")) { web.stopScroll() }.buttonStyle(.borderedProminent)
                }
                .padding(10)
                .background(.thinMaterial)
            }
            toolbar
        }
        .navigationTitle(tab.map { store.tabName($0, currentUrl: web.currentUrl) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    address = web.currentUrl
                    showAddress = true
                } label: { Image(systemName: "link") }
            }
        }
        .overlay(alignment: .top) {
            if let flash {
                Text(flash)
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showAddress) { addressSheet }
        .sheet(isPresented: $showMedia) {
            NavigationStack {
                MediaGridView(tabIds: [web.tabId], title: tab.map { store.tabName($0) } ?? "")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { showMedia = false } } }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 0) {
            barButton("chevron.backward", enabled: web.canGoBack) { web.goBack() }
            barButton("chevron.forward", enabled: web.canGoForward) { web.goForward() }
            barButton("arrow.clockwise") { web.reload() }
            Menu {
                let n = posts.currentPosts(tabId: web.tabId)
                let mediaN = n.reduce(0) { $0 + $1.media.count }
                Button {
                    let r = downloader.enqueueAll(tabId: web.tabId, accountId: web.accountId, skipReposts: false)
                    show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                } label: { Label(tr("dlAllSeen", ["n": mediaN]), systemImage: "arrow.down.circle") }
                Button {
                    let r = downloader.enqueueAll(tabId: web.tabId, accountId: web.accountId, skipReposts: true)
                    show(tr("bulkResult", ["n": r.queued, "s": r.skipped]))
                } label: { Label(tr("dlAllNoRepost"), systemImage: "arrow.down.circle.dotted") }
                Divider()
                Button { web.autoscroll(times: 10) } label: { Label(tr("scroll10"), systemImage: "arrow.down.to.line") }
                Button { web.autoscroll(times: 0) } label: { Label(tr("scrollAll"), systemImage: "arrow.down.to.line.compact") }
                if web.scrolling {
                    Button(role: .destructive) { web.stopScroll() } label: { Label(tr("stop"), systemImage: "stop.circle") }
                }
            } label: {
                Image(systemName: "square.and.arrow.down.on.square").frame(maxWidth: .infinity, minHeight: 44)
            }
            barButton("photo.stack", badge: posts.tabCounts[web.tabId] ?? 0) { showMedia = true }
        }
        .padding(.horizontal, 6)
        .background(.bar)
    }

    private func barButton(_ icon: String, enabled: Bool = true, badge: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 999 ? "999+" : "\(badge)")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                            .offset(x: -6, y: 4)
                    }
                }
        }
        .disabled(!enabled)
    }

    private var addressSheet: some View {
        NavigationStack {
            Form {
                Section(tr("address")) {
                    TextField("https://", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit(go)
                }
                Section {
                    Button(tr("setAsTabUrl")) {
                        let u = web.currentUrl
                        store.updateTab(web.tabId) { $0.url = Platforms.migrateTabUrl(u) }
                        showAddress = false
                    }
                    ShareLink(item: web.currentUrl) { Label(tr("share"), systemImage: "square.and.arrow.up") }
                    Button(tr("copyLink")) {
                        UIPasteboard.general.string = web.currentUrl
                        showAddress = false
                    }
                }
                Section(tr("zoom")) {
                    Picker(tr("zoom"), selection: Binding(get: { tab?.zoom ?? 1 }, set: { z in
                        store.updateTab(web.tabId) { $0.zoom = z }
                        web.setZoom(z)
                    })) {
                        ForEach([0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5], id: \.self) { z in
                            Text("\(Int(z * 100))%").tag(z)
                        }
                    }
                }
            }
            .navigationTitle(tr("address"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { showAddress = false } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("open"), action: go) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func go() {
        let last = PlatformID(rawValue: store.state.lastQuickPlatform) ?? .x
        if let u = Platforms.parseQuickEntry(address, lastPlatform: last) {
            web.load(u)
            showAddress = false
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
