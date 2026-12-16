import SwiftUI
import UniformTypeIdentifiers

/// Bộ nhớ đệm: bài đã bắt + ảnh đã tải, giữ qua các lần mở app
struct CacheSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var posts: PostStore
    @State private var bytes: Int64 = 0
    @State private var askClear = false

    var body: some View {
        Section {
            LabeledContent(tr("cachePosts"), value: "\(posts.savedCount)")
            LabeledContent(tr("cacheImages"), value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
            Button(tr("cacheClear"), role: .destructive) { askClear = true }
        } header: {
            Text(tr("cache"))
        } footer: {
            Text(tr("cacheNote"))
        }
        .task { await refresh() }
        .confirmationDialog(tr("cacheClearAsk"), isPresented: $askClear, titleVisibility: .visible) {
            Button(tr("cacheClear"), role: .destructive) {
                posts.clearAll()
                Task {
                    await Task.detached { DiskImageCache.clear() }.value
                    await refresh()
                }
            }
        }
    }

    private func refresh() async {
        bytes = await Task.detached(priority: .utility) { DiskImageCache.usage().bytes }.value
    }
}

struct SettingsScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var history: DownloadHistory

    @State private var showExport = false
    @State private var showImporter = false
    @State private var exportDoc: BackupDocument?
    @State private var showExporter = false
    @State private var importWrap: ImportWrap?
    @State private var message: String?

    private var s: Binding<Settings> { $store.state.settings }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("setLook")) {
                    Picker(tr("setLang"), selection: s.lang) {
                        Text("Tiếng Việt").tag("vi")
                        Text("English").tag("en")
                    }
                    Picker(tr("setTheme"), selection: s.theme) {
                        Text(tr("themeSystem")).tag("system")
                        Text(tr("themeDark")).tag("dark")
                        Text(tr("themeLight")).tag("light")
                    }
                }

                Section {
                    Picker(tr("saveTo"), selection: s.saveTo) {
                        Text(tr("savePhotos")).tag(SaveTarget.photos)
                        Text(tr("saveFiles")).tag(SaveTarget.files)
                        Text(tr("saveBoth")).tag(SaveTarget.both)
                    }
                    if store.state.settings.saveTo != .files {
                        Toggle(tr("albumPerUser"), isOn: s.albumPerUser)
                    }
                    Toggle(tr("skipDownloaded"), isOn: s.skipDownloaded)
                    NavigationLink(tr("fileNaming")) { NamingSettings() }
                } header: {
                    Text(tr("setDownload"))
                } footer: {
                    Text(tr("saveFoot"))
                }

                Section {
                    Toggle(tr("hoverButton"), isOn: s.hoverButton)
                    Toggle(tr("autoReveal"), isOn: s.autoReveal)
                    Stepper(tr("maxLive", ["n": store.state.settings.maxLive]), value: s.maxLive, in: 1...6)
                } header: {
                    Text(tr("setWeb"))
                } footer: {
                    Text(tr("maxLiveFoot"))
                }
                .onChange(of: store.state.settings.hoverButton) { _, _ in model.settingsChanged() }
                .onChange(of: store.state.settings.autoReveal) { _, _ in model.settingsChanged() }
                .onChange(of: store.state.settings.maxLive) { _, _ in model.settingsChanged() }

                Section {
                    NavigationLink(tr("accounts")) { AccountsScreen() }
                } footer: {
                    Text(tr("accountsFoot"))
                }

                Section {
                    SecureField(tr("tumblrKey"), text: s.tumblrApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Tumblr API")
                } footer: {
                    Text(tr("tumblrKeyFoot"))
                }

                Section {
                    Button { showExport = true } label: { Label(tr("bkExport"), systemImage: "square.and.arrow.up") }
                    Button { showImporter = true } label: { Label(tr("bkImport"), systemImage: "square.and.arrow.down") }
                } header: {
                    Text(tr("backup"))
                } footer: {
                    Text(tr("bkNoLogin"))
                }

                ExtraSettingsSections()

                CacheSection()

                Section(tr("about")) {
                    LabeledContent(tr("version"), value: AppInfo.current.version)
                    LabeledContent(tr("build"), value: AppInfo.current.build)
                    LabeledContent(tr("buildDate"), value: AppInfo.current.buildDate)
                    NavigationLink(tr("howTo")) { HowToScreen() }
                    NavigationLink(tr("errLog")) { ErrorLogScreen() }
                }
            }
            .navigationTitle(tr("navSettings"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showExport) {
                ExportSheet { doc in
                    exportDoc = doc
                    showExport = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showExporter = true }
                }
            }
            .fileExporter(isPresented: $showExporter, document: exportDoc, contentType: .json, defaultFilename: "multitab-backup-\(Self.today()).json") { r in
                if case .success = r { message = tr("bkSaved") }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .data]) { r in
                guard case .success(let url) = r else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let f = Backup.parse(data) {
                    importWrap = ImportWrap(file: f)
                } else {
                    message = tr("importInvalid")
                }
            }
            .sheet(item: $importWrap) { w in
                ImportSheet(file: w.file) { parts in
                    importWrap = nil
                    message = parts.isEmpty ? tr("bkNothing") : tr("bkImported", ["s": parts.joined(separator: ", ")])
                    model.settingsChanged()
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(tr("ok"), role: .cancel) {}
            }
        }
    }

    static func today() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
}

struct ImportWrap: Identifiable {
    let id = UUID()
    let file: BackupFile
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct ExportSheet: View {
    let onDone: (BackupDocument) -> Void
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var history: DownloadHistory
    @Environment(\.dismiss) private var dismiss
    @State private var opts = BackupOptions()

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("bkWhat")) {
                    Toggle(tr("bkTabs", ["g": store.state.workspaces.count, "n": store.state.workspaces.reduce(0) { $0 + $1.tabs.count }]), isOn: $opts.tabs)
                    Toggle(tr("bkSettings"), isOn: $opts.settings)
                    if opts.settings { Toggle(tr("bkKey"), isOn: $opts.tumblrKey) }
                    Toggle(tr("bkQuick", ["n": store.state.quickHistory.count]), isOn: $opts.quick)
                    Toggle(tr("bkHistory", ["n": history.entries.count]), isOn: $opts.history)
                }
                Section { Text(tr("bkNoLogin")).font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(tr("bkExportTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("bkSave")) {
                        if let d = try? Backup.export(store: store, history: history, opts: opts) { onDone(BackupDocument(data: d)) }
                    }
                }
            }
        }
    }
}

struct ImportSheet: View {
    let file: BackupFile
    let onDone: ([String]) -> Void
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var history: DownloadHistory
    @Environment(\.dismiss) private var dismiss
    @State private var tabs = true
    @State private var replace = false
    @State private var settings = true
    @State private var quick = true
    @State private var hist = true
    @State private var confirmReplace = false

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("bkFileHas")) {
                    if !file.workspaces.isEmpty {
                        Toggle(tr("bkTabs", ["g": file.workspaces.count, "n": file.tabCount]), isOn: $tabs)
                        if tabs {
                            Picker(tr("bkGroupsMode"), selection: $replace) {
                                Text(tr("bkAppend")).tag(false)
                                Text(tr("bkReplace")).tag(true)
                            }
                        }
                    }
                    if file.settings != nil { Toggle(tr("bkSettings"), isOn: $settings) }
                    if !file.quickHistory.isEmpty { Toggle(tr("bkQuick", ["n": file.quickHistory.count]), isOn: $quick) }
                    if !file.history.isEmpty { Toggle(tr("bkHistory", ["n": file.history.count]), isOn: $hist) }
                }
            }
            .navigationTitle(tr("bkImportTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("bkDoImport")) {
                        if tabs && replace && !file.workspaces.isEmpty { confirmReplace = true } else { run() }
                    }
                }
            }
            .alert(tr("bkConfirmReplace", ["g": store.state.workspaces.count]), isPresented: $confirmReplace) {
                Button(tr("cancel"), role: .cancel) {}
                Button(tr("bkReplace"), role: .destructive) { run() }
            }
        }
    }

    private func run() {
        let parts = Backup.apply(file, store: store, history: history, tabs: tabs, replace: replace, settings: settings, quick: quick, hist: hist)
        onDone(parts)
        dismiss()
    }
}

/// Template tên file: kéo để đổi thứ tự token, bật/tắt token
struct NamingSettings: View {
    @EnvironmentObject private var store: AppStore

    private var tokens: [String] { store.state.settings.nameTokens }

    var body: some View {
        Form {
            Section {
                ForEach(tokens, id: \.self) { t in
                    Text("{\(t)}").font(.body.monospaced())
                }
                .onMove { from, to in
                    var list = tokens
                    list.move(fromOffsets: from, toOffset: to)
                    store.state.settings.nameTokens = list
                }
                .onDelete { idx in
                    var list = tokens
                    list.remove(atOffsets: idx)
                    if !list.isEmpty { store.state.settings.nameTokens = list }
                }
                Menu(tr("addToken")) {
                    ForEach(FileNaming.allTokens.filter { !tokens.contains($0) }, id: \.self) { t in
                        Button("{\(t)}") { store.state.settings.nameTokens.append(t) }
                    }
                }
            } header: {
                Text(tr("nameTokens"))
            } footer: {
                Text(tr("nameTokensFoot"))
            }
            Section(tr("nameOptions")) {
                Picker(tr("separator"), selection: $store.state.settings.nameSeparator) {
                    Text("_").tag("_")
                    Text("-").tag("-")
                    Text(".").tag(".")
                    Text(tr("space")).tag(" ")
                    Text(tr("none")).tag("")
                }
                Picker(tr("dateFormat"), selection: $store.state.settings.dateFormat) {
                    ForEach(["YYYY-MM-DD", "YYYYMMDD", "DD-MM-YYYY", "YYYY.MM.DD", "YYYY_MM_DD"], id: \.self) { f in Text(f).tag(f) }
                }
                TextField(tr("folderTemplate"), text: $store.state.settings.folderTemplate)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section(tr("preview")) {
                Text(preview).font(.footnote.monospaced())
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(tr("fileNaming"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var preview: String {
        let post = Post(platform: "x", postId: "1866123456789", user: "artistname", date: 1_765_478_360_000, postUrl: "", media: [])
        let media = Media(id: "1866123450001", type: .photo, url: "https://pbs.twimg.com/media/GeAbCdEf.jpg", ext: "jpg")
        let p = FileNaming.buildPath(post: post, media: media, index: 0, cfg: NameConfig(store.state.settings))
        return (p.folders + ["\(p.base).\(p.ext)"]).joined(separator: "/")
    }
}

struct AccountsScreen: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: AppStore
    @State private var showAdd = false
    @State private var name = ""
    @State private var renameId: String?
    @State private var showRename = false
    @State private var confirmDelete: String?
    @State private var confirmLogout: String?

    var body: some View {
        List {
            Section {
                ForEach(store.state.accounts) { a in
                    HStack {
                        Image(systemName: "person.crop.circle")
                        VStack(alignment: .leading) {
                            Text(store.accountName(a.id))
                            Text(tr("tabsUsing", ["n": store.state.workspaces.flatMap(\.tabs).filter { $0.accountId == a.id }.count]))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button {
                            renameId = a.id
                            name = a.name
                            showRename = true
                        } label: { Label(tr("rename"), systemImage: "pencil") }
                        Button(role: .destructive) { confirmLogout = a.id } label: { Label(tr("logout"), systemImage: "rectangle.portrait.and.arrow.right") }
                        if a.id != "default" {
                            Button(role: .destructive) { confirmDelete = a.id } label: { Label(tr("delete"), systemImage: "trash") }
                        }
                    }
                }
            } footer: {
                Text(tr("accountsHelp"))
            }
        }
        .navigationTitle(tr("accounts"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    name = ""
                    showAdd = true
                } label: { Image(systemName: "plus") }
            }
        }
        .textPrompt(tr("addAccount"), isPresented: $showAdd, text: $name) { n in store.addAccount(name: n) }
        .textPrompt(tr("rename"), isPresented: $showRename, text: $name) { n in
            if let id = renameId { store.renameAccount(id, to: n) }
        }
        .alert(tr("confirmDeleteAccount"), isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("delete"), role: .destructive) { if let id = confirmDelete { model.deleteAccount(id) } }
        }
        .alert(tr("confirmLogout"), isPresented: Binding(get: { confirmLogout != nil }, set: { if !$0 { confirmLogout = nil } })) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("logout"), role: .destructive) {
                if let id = confirmLogout {
                    for w in store.state.workspaces { for t in w.tabs where t.accountId == id { model.pool.close(t.id) } }
                    Task { await model.accounts.clearData(for: id) }
                }
            }
        }
    }
}

struct HowToScreen: View {
    var body: some View {
        ScrollView {
            Text(tr("howToText"))
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(tr("howTo"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Nhật ký lỗi: xem, sao chép, chia sẻ, xóa
struct ErrorLogScreen: View {
    @State private var text = ""
    @State private var empty = true
    @State private var copied = false
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("errLogFoot"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if empty {
                    Text(tr("errLogEmpty"))
                        .foregroundStyle(.secondary)
                        .padding(.top, 24)
                        .frame(maxWidth: .infinity)
                }
                Text(text)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding()
        }
        .navigationTitle(tr("errLog"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                } label: {
                    Label(copied ? tr("copied") : tr("copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                Spacer()
                ShareLink(item: text) { Label(tr("share"), systemImage: "square.and.arrow.up") }
                Spacer()
                Button(role: .destructive) { confirmClear = true } label: {
                    Label(tr("errLogClear"), systemImage: "trash")
                }
                .disabled(empty)
            }
        }
        .confirmationDialog(tr("errLogClearAsk"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("errLogClear"), role: .destructive) {
                Log.clear()
                reload()
            }
            Button(tr("cancel"), role: .cancel) {}
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        empty = Log.isEmpty
        text = Log.text()
        copied = false
    }
}
