import SwiftUI

struct TabRoute: Hashable {
    let tabId: String
}

/// Danh sách tab của nhóm đang chọn (dạng lưới 1–2 cột, mỗi ô là ảnh chụp trang)
struct TabsScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var pool: WebPool
    @EnvironmentObject private var history: DownloadHistory
    @EnvironmentObject private var follows: FollowStore
    @State private var undoToast: String?
    @State private var diagTabId: String?
    @State private var collapsed = Set<String>()
    @State private var showNewFolder = false
    @State private var folderName = ""
    @State private var folderForTab: String?
    @State private var renameFolderId: String?
    @State private var showRenameFolder = false

    @State private var path: [TabRoute] = []
    @State private var quick = ""
    @State private var quickAccount = "default"
    @State private var quickError = false
    @State private var showNewGroup = false
    @State private var showRenameGroup = false
    @State private var groupName = ""
    @State private var showDeleteGroup = false
    @State private var showReorder = false
    @State private var showPasteUsers = false
    @State private var renameTabId: String?
    @State private var tabNameText = ""
    @State private var showRenameTab = false
    @State private var deleteTabId: String?

    private var ws: Workspace { store.activeWorkspace }

    private var orderedTabs: [Tab] {
        ws.tabs.filter(\.pinned) + ws.tabs.filter { !$0.pinned }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 12) {
                    quickBar
                    if ws.tabs.isEmpty {
                        emptyState
                    } else {
                        tabGrid(orderedTabs.filter { $0.folder == nil || !folderIds.contains($0.folder!) })
                        ForEach(ws.folders) { f in
                            folderHeader(f)
                            if !collapsed.contains(f.id) {
                                tabGrid(orderedTabs.filter { $0.folder == f.id })
                            }
                        }
                    }
                }
                .padding(12)
            }
            .navigationTitle(groupTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { groupMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showPasteUsers = true } label: { Label(tr("bkPaste"), systemImage: "text.badge.plus") }
                        Button { showReorder = true } label: { Label(tr("reorderTabs"), systemImage: "arrow.up.arrow.down") }
                        Picker(tr("tabColumns"), selection: $store.state.settings.tabColumns) {
                            Text(tr("oneColumn")).tag(1)
                            Text(tr("twoColumns")).tag(2)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .navigationDestination(for: TabRoute.self) { r in
                WebScreen(tabId: r.tabId)
            }
            .textPrompt(tr("newGroup"), isPresented: $showNewGroup, text: $groupName) { name in
                store.addWorkspace(name: name)
            }
            .textPrompt(tr("renameGroup"), isPresented: $showRenameGroup, text: $groupName) { name in
                store.renameWorkspace(ws.id, to: name)
            }
            .textPrompt(tr("renameTab"), isPresented: $showRenameTab, text: $tabNameText) { name in
                if let id = renameTabId { store.updateTab(id) { $0.title = name.trimmed } }
            }
            .alert(tr("confirmDeleteGroup", ["name": ws.name]), isPresented: $showDeleteGroup) {
                Button(tr("cancel"), role: .cancel) {}
                Button(tr("delete"), role: .destructive) { model.deleteWorkspace(ws.id) }
            }
            .alert(tr("confirmDeleteTab"), isPresented: Binding(get: { deleteTabId != nil }, set: { if !$0 { deleteTabId = nil } })) {
                Button(tr("cancel"), role: .cancel) {}
                Button(tr("delete"), role: .destructive) {
                    if let id = deleteTabId { model.deleteTab(id) }
                }
            }
            .sheet(isPresented: $showReorder) { ReorderTabsSheet(wsId: ws.id) }
            .sheet(isPresented: $showPasteUsers) { PasteUsersSheet() }
            .sheet(item: Binding(get: { diagTabId.map { DiagRoute(id: $0) } }, set: { diagTabId = $0?.id })) { r in
                DiagnosticsSheet(tabId: r.id)
            }
            .textPrompt(tr("newFolder"), isPresented: $showNewFolder, text: $folderName) { name in
                if let f = store.addFolder(name: name), let t = folderForTab {
                    store.updateTab(t) { $0.folder = f.id }
                }
                folderForTab = nil
            }
            .textPrompt(tr("renameFolder"), isPresented: $showRenameFolder, text: $folderName) { name in
                if let id = renameFolderId { store.renameFolder(id, to: name) }
            }
            .themedBars(store.state.settings.gradient)
            .overlay(alignment: .bottom) { undoBar }
            .onChange(of: store.undoStack.count) { old, new in
                if new > old, let l = store.undoStack.last?.label { showUndo(tr("deletedX", ["name": l])) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .deviceDidShake)) { _ in
                doUndo()
            }
        }
    }

    private var folderIds: Set<String> { Set(ws.folders.map(\.id)) }

    @ViewBuilder
    private func tabGrid(_ tabs: [Tab]) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 10), count: max(1, store.state.settings.tabColumns))
        LazyVGrid(columns: cols, spacing: 10) {
            ForEach(tabs) { tab in
                NavigationLink(value: TabRoute(tabId: tab.id)) {
                    TabCard(tab: tab, columns: store.state.settings.tabColumns)
                }
                .buttonStyle(.plain)
                .contextMenu { tabMenu(tab) }
            }
        }
    }

    private func folderHeader(_ f: TabFolder) -> some View {
        let n = ws.tabs.filter { $0.folder == f.id }.count
        let isCollapsed = collapsed.contains(f.id)
        return Button {
            if isCollapsed { collapsed.remove(f.id) } else { collapsed.insert(f.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down").font(.caption.bold())
                Image(systemName: "folder.fill").foregroundStyle(.secondary)
                Text(f.name).font(.subheadline.bold())
                Text("\(n)").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.top, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                renameFolderId = f.id
                folderName = f.name
                showRenameFolder = true
            } label: { Label(tr("renameFolder"), systemImage: "pencil") }
            Button(role: .destructive) { store.deleteFolder(f.id) } label: { Label(tr("deleteFolder"), systemImage: "folder.badge.minus") }
        }
    }

    @ViewBuilder
    private var undoBar: some View {
        if let undoToast {
            HStack(spacing: 12) {
                Text(undoToast).font(.footnote).lineLimit(1)
                Button(tr("undo")) { doUndo() }.font(.footnote.bold())
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 10)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func showUndo(_ s: String) {
        withAnimation { undoToast = s }
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if undoToast == s { withAnimation { undoToast = nil } }
        }
    }

    private func doUndo() {
        guard let l = store.undo() else { return }
        let s = tr("restoredX", ["name": l])
        withAnimation { undoToast = s }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if undoToast == s { withAnimation { undoToast = nil } }
        }
    }

    private var groupTitle: String {
        (ws.emoji.isEmpty ? "" : ws.emoji + " ") + ws.name
    }

    private var groupMenu: some View {
        Menu {
            ForEach(store.state.workspaces) { w in
                Button {
                    store.state.activeWorkspace = w.id
                } label: {
                    if w.id == ws.id { Label("\(w.name) (\(w.tabs.count))", systemImage: "checkmark") } else { Text("\(w.name) (\(w.tabs.count))") }
                }
            }
            Divider()
            Button {
                groupName = ""
                showNewGroup = true
            } label: { Label(tr("newGroup"), systemImage: "plus") }
            Button {
                groupName = ws.name
                showRenameGroup = true
            } label: { Label(tr("renameGroup"), systemImage: "pencil") }
            Menu {
                Button(tr("none")) { store.state.workspaces[store.activeIndex].emoji = "" }
                ForEach(LOOK_EMOJI, id: \.self) { e in
                    Button(e) { store.state.workspaces[store.activeIndex].emoji = e }
                }
            } label: { Label(tr("groupEmoji"), systemImage: "face.smiling") }
            Menu {
                Button(tr("none")) { store.state.workspaces[store.activeIndex].color = "" }
                ForEach(LOOK_COLORS, id: \.self) { c in
                    Button { store.state.workspaces[store.activeIndex].color = c } label: {
                        Label(colorName(c), systemImage: ws.color == c ? "checkmark.circle.fill" : "circle.fill")
                    }
                }
            } label: { Label(tr("groupColor"), systemImage: "paintpalette") }
            Button {
                folderName = ""
                folderForTab = nil
                showNewFolder = true
            } label: { Label(tr("newFolder"), systemImage: "folder.badge.plus") }
            if store.state.workspaces.count > 1 {
                Button(role: .destructive) { showDeleteGroup = true } label: { Label(tr("deleteGroup"), systemImage: "trash") }
            }
        } label: {
            HStack(spacing: 4) {
                if !ws.color.isEmpty { Circle().fill(Color(hex: ws.color)).frame(width: 8, height: 8) }
                Text(groupTitle).font(.headline).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .foregroundStyle(.primary)
        }
    }

    private var quickBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(tr("quickPlaceholder"), text: $quick)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit(addQuick)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                if store.state.accounts.count > 1 {
                    Menu {
                        ForEach(store.state.accounts) { a in
                            Button(store.accountName(a.id)) { quickAccount = a.id }
                        }
                    } label: {
                        Image(systemName: "person.crop.circle")
                            .overlay(alignment: .bottomTrailing) {
                                if quickAccount != "default" { Circle().fill(.blue).frame(width: 7, height: 7) }
                            }
                    }
                }
                Button(action: addQuick) { Image(systemName: "plus.circle.fill").font(.title2) }
                    .disabled(quick.trimmed.isEmpty)
            }
            let sugg = suggestions
            if !sugg.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(sugg, id: \.self) { name in
                            Button {
                                pickSuggestion(name)
                            } label: {
                                Label(name, systemImage: "person")
                            }
                            .font(.caption)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            if quickError {
                Text(tr("quickInvalid")).font(.caption).foregroundStyle(.red)
            } else if store.state.accounts.count > 1, quickAccount != "default" {
                Text(tr("accountLabel") + ": " + store.accountName(quickAccount)).font(.caption).foregroundStyle(.secondary)
            }
            if !store.state.quickHistory.isEmpty, quick.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(store.state.quickHistory.suffix(12).reversed()), id: \.self) { h in
                            Button(h) { quick = h }
                                .font(.caption)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.gray.opacity(0.12), in: Capsule())
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus.rectangle.on.rectangle").font(.system(size: 44)).foregroundStyle(.secondary)
            Text(tr("emptyTabs")).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding(.top, 60)
        .frame(maxWidth: .infinity)
    }

    /// Gợi ý user khi gõ "t ", "x ", "b ", "i "...: từ bài đã thấy, lịch sử tải, ô thêm nhanh, danh sách follow
    private var suggestions: [String] {
        guard let parsed = UserSuggest.parse(quick) else { return [] }
        let p = parsed.platform
        var c: [String: Double] = [:]
        for (u, n) in posts.usersByPlatform()[p.rawValue] ?? [:] { c[u, default: 0] += Double(n) }
        for e in history.entries.values where e.platform == p.rawValue && !e.user.isEmpty { c[e.user, default: 0] += 2 }
        for name in follows.follows[p.rawValue] ?? [] { c[name, default: 0] += 30 }
        for h in store.state.quickHistory {
            if let hp = UserSuggest.parse(h), hp.platform == p, !hp.partial.isEmpty { c[hp.partial, default: 0] += 50 }
        }
        return UserSuggest.rank(parsed.partial, candidates: c)
    }

    private func pickSuggestion(_ name: String) {
        guard let parsed = UserSuggest.parse(quick) else { return }
        quick = parsed.platform.rawValue + ":" + name
        addQuick()
    }

    private func colorName(_ hex: String) -> String {
        let i = LOOK_COLORS.firstIndex(of: hex) ?? 0
        return tr("lookColor\(i)")
    }

    private func addQuick() {
        if let tab = store.addTab(quick: quick, accountId: quickAccount) {
            quick = ""
            quickError = false
            path.append(TabRoute(tabId: tab.id))
        } else {
            quickError = true
        }
    }

    @ViewBuilder
    private func tabMenu(_ tab: Tab) -> some View {
        Button {
            renameTabId = tab.id
            tabNameText = store.tabName(tab)
            showRenameTab = true
        } label: { Label(tr("renameTab"), systemImage: "pencil") }
        if store.state.accounts.count > 1 {
            Menu {
                ForEach(store.state.accounts) { a in
                    Button {
                        store.updateTab(tab.id) { $0.accountId = a.id }
                        pool.close(tab.id)
                    } label: {
                        if a.id == tab.accountId { Label(store.accountName(a.id), systemImage: "checkmark") } else { Text(store.accountName(a.id)) }
                    }
                }
            } label: { Label(tr("accountLabel"), systemImage: "person.crop.circle") }
        }
        Menu {
            ForEach(REFRESH_OPTIONS, id: \.self) { m in
                Button {
                    store.updateTab(tab.id) { $0.refreshMin = m }
                    pool.existing(tab.id)?.setRefresh(minutes: m)
                } label: {
                    let label = m == 0 ? tr("refreshOff") : tr("everyMin", ["n": Int(m)])
                    if tab.refreshMin == m { Label(label, systemImage: "checkmark") } else { Text(label) }
                }
            }
        } label: { Label(tr("autoRefresh"), systemImage: "arrow.clockwise") }
        Menu {
            Button(tr("none")) { store.updateTab(tab.id) { $0.emoji = "" } }
            ForEach(LOOK_EMOJI, id: \.self) { e in
                Button(e) { store.updateTab(tab.id) { $0.emoji = e } }
            }
        } label: { Label(tr("tabEmoji"), systemImage: "face.smiling") }
        Menu {
            Button(tr("none")) { store.updateTab(tab.id) { $0.color = "" } }
            ForEach(LOOK_COLORS, id: \.self) { c in
                Button { store.updateTab(tab.id) { $0.color = c } } label: {
                    Label(colorName(c), systemImage: tab.color == c ? "checkmark.circle.fill" : "circle.fill")
                }
            }
        } label: { Label(tr("tabColor"), systemImage: "paintpalette") }
        Menu {
            Button(tr("noFolder")) { store.updateTab(tab.id) { $0.folder = nil } }
            ForEach(ws.folders) { f in
                Button { store.updateTab(tab.id) { $0.folder = f.id } } label: {
                    if tab.folder == f.id { Label(f.name, systemImage: "checkmark") } else { Text(f.name) }
                }
            }
            Button {
                folderName = ""
                folderForTab = tab.id
                showNewFolder = true
            } label: { Label(tr("newFolder"), systemImage: "folder.badge.plus") }
        } label: { Label(tr("moveToFolder"), systemImage: "folder") }
        Button {
            store.updateTab(tab.id) { $0.pinned.toggle() }
        } label: { Label(tab.pinned ? tr("unpin") : tr("pin"), systemImage: tab.pinned ? "pin.slash" : "pin") }
        Button { diagTabId = tab.id } label: { Label(tr("diagnostics"), systemImage: "stethoscope") }
        Button {
            store.updateTab(tab.id) { $0.keepAwake.toggle() }
        } label: { Label(tab.keepAwake ? tr("allowSleep") : tr("keepAwake"), systemImage: tab.keepAwake ? "moon" : "sun.max") }
        if store.state.workspaces.count > 1 {
            Menu {
                ForEach(store.state.workspaces.filter { $0.id != ws.id }) { w in
                    Button(w.name) { store.moveTab(tab.id, toWorkspace: w.id) }
                }
            } label: { Label(tr("moveToGroup"), systemImage: "rectangle.stack") }
        }
        if pool.existing(tab.id) != nil {
            Button { pool.sleep(tab.id) } label: { Label(tr("sleepTab"), systemImage: "zzz") }
        }
        Button(role: .destructive) { deleteTabId = tab.id } label: { Label(tr("deleteTab"), systemImage: "trash") }
    }
}

/// Một ô tab: ảnh chụp trang + tên + số post đã bắt
struct TabCard: View {
    let tab: Tab
    let columns: Int
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var posts: PostStore
    @EnvironmentObject private var pool: WebPool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Rectangle().fill(Color.gray.opacity(0.12))
                if let img = pool.snapshot(tab.id) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "globe").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(height: columns == 1 ? 220 : 170)
            .clipped()
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if pool.live[tab.id] != nil { Circle().fill(.green).frame(width: 8, height: 8) }
                    if let n = posts.tabCounts[tab.id], n > 0 {
                        Text("\(n)").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(6)
            }
            HStack(spacing: 6) {
                if !tab.emoji.isEmpty { Text(tab.emoji) }
                PlatformBadge(platform: tab.platform, size: 8)
                Text(store.tabName(tab)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if tab.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
                if tab.accountId != "default" {
                    Text(store.accountName(tab.accountId)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(8)
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tab.color.isEmpty ? Color.clear : Color(hex: tab.color), lineWidth: 2))
        .id(pool.snapshotVersion)
    }
}

/// Sắp xếp lại tab trong nhóm
struct ReorderTabsSheet: View {
    let wsId: String
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let i = store.workspaceIndex(wsId) {
                    ForEach(store.state.workspaces[i].tabs) { t in
                        HStack {
                            PlatformBadge(platform: t.platform)
                            Text(store.tabName(t))
                        }
                    }
                    .onMove { from, to in store.moveTabs(in: wsId, from: from, to: to) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(tr("reorderTabs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("done")) { dismiss() } } }
        }
    }
}

/// Thêm nhiều user một lúc (mỗi dòng một user / link)
struct PasteUsersSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var platform: PlatformID = .x
    @State private var result = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .frame(minHeight: 180)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text(tr("bkPasteHint"))
                }
                Picker(tr("bkPastePf"), selection: $platform) {
                    ForEach(PlatformID.allCases) { p in Text(p.name).tag(p) }
                }
                if !result.isEmpty { Text(result).foregroundStyle(.secondary) }
            }
            .navigationTitle(tr("bkPaste"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("close")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("bkPasteGo"), action: add).disabled(text.trimmed.isEmpty) }
            }
        }
    }

    private func add() {
        let parts = text.split(whereSeparator: { $0 == "\n" || $0 == "," }).map { String($0).trimmed }.filter { !$0.isEmpty }
        var ok = 0
        var bad: [String] = []
        let prev = store.state.lastQuickPlatform
        for p in parts {
            store.state.lastQuickPlatform = platform.rawValue
            let entry = (p.hasPrefix("@") || p.hasPrefix("#") || p.matches("^[\\w.\\-]+$")) && Platforms.platformOfQuickEntry(p) == nil && !p.contains(".") ? platform.rawValue + ":" + p : p
            if store.addTab(quick: entry) != nil { ok += 1 } else { bad.append(p) }
        }
        if ok == 0 { store.state.lastQuickPlatform = prev }
        result = tr("pasteResult", ["n": ok]) + (bad.isEmpty ? "" : "\n" + tr("pasteBad") + ": " + bad.prefix(10).joined(separator: ", "))
        if bad.isEmpty { dismiss() }
    }
}

struct DiagRoute: Identifiable {
    let id: String
}
