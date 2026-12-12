import SwiftUI

/// Hàng tải + lịch sử tải
struct DownloadsScreen: View {
    @EnvironmentObject private var downloader: Downloader
    @EnvironmentObject private var history: DownloadHistory
    @Environment(\.openURL) private var openURL
    @State private var search = ""
    @State private var confirmClear = false

    private var entries: [HistoryEntry] {
        _ = history.version
        let q = search.trimmed.lowercased()
        let all = history.all()
        guard !q.isEmpty else { return Array(all.prefix(500)) }
        return Array(all.filter { "\($0.user) \($0.platform) \($0.file) \($0.postUrl)".lowercased().contains(q) }.prefix(500))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Label(tr("dlStats", ["a": downloader.active.count, "q": downloader.queue.count, "d": downloader.doneCount]), systemImage: "arrow.down.circle")
                            .font(.footnote)
                        Spacer()
                        Button(downloader.paused ? tr("resume") : tr("pause")) { downloader.paused.toggle() }
                            .buttonStyle(.bordered)
                    }
                    ForEach(Array(downloader.active.values).sorted { $0.key < $1.key }) { job in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(PlatformID(rawValue: job.post.platform)?.name ?? job.post.platform) · @\(job.post.user)").font(.subheadline)
                            if job.total > 0 {
                                ProgressView(value: Double(job.bytes), total: Double(max(job.total, job.bytes)))
                                Text("\(formatBytes(Double(job.bytes))) / \(formatBytes(Double(job.total)))").font(.caption2).foregroundStyle(.secondary)
                            } else {
                                ProgressView().progressViewStyle(.linear)
                            }
                        }
                    }
                    if !downloader.queue.isEmpty {
                        Button(tr("cancelQueue", ["n": downloader.queue.count]), role: .destructive) { downloader.cancelQueued() }
                    }
                } header: {
                    Text(tr("dlQueueTitle"))
                }

                if !downloader.failed.isEmpty {
                    Section {
                        ForEach(downloader.failed) { job in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("@\(job.post.user) · \(job.media.type.rawValue)").font(.subheadline)
                                Text(job.error ?? "").font(.caption).foregroundStyle(.red).lineLimit(2)
                            }
                        }
                        HStack {
                            Button(tr("retryAll")) { downloader.retryFailed() }
                            Spacer()
                            Button(tr("clear"), role: .destructive) { downloader.clearFailed() }
                        }
                        .buttonStyle(.borderless)
                    } header: {
                        Text(tr("failedTitle", ["n": downloader.failed.count]))
                    }
                }

                Section {
                    Button {
                        // Mở app Tệp ở thư mục của Multitab
                        let path = Downloader.documentsDir.path
                        if let u = URL(string: "shareddocuments://" + (path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)) { openURL(u) }
                    } label: { Label(tr("openFiles"), systemImage: "folder") }
                    ForEach(entries) { e in
                        HistoryRow(entry: e)
                            .swipeActions {
                                Button(tr("delete"), role: .destructive) { history.remove([e.key]) }
                            }
                    }
                } header: {
                    Text(tr("historyTitle", ["n": history.entries.count]))
                } footer: {
                    Text(tr("historyFoot"))
                }
            }
            .searchable(text: $search, prompt: tr("historySearch"))
            .navigationTitle(tr("navDownloads"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(tr("clearHistory"), role: .destructive) { confirmClear = true }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .alert(tr("confirmClearHistory"), isPresented: $confirmClear) {
                Button(tr("cancel"), role: .cancel) {}
                Button(tr("clear"), role: .destructive) { history.clear() }
            }
        }
    }
}

struct HistoryRow: View {
    let entry: HistoryEntry
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PlatformBadge(platform: PlatformID(rawValue: entry.platform)).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("@" + entry.user).font(.subheadline.weight(.semibold))
                    Image(systemName: entry.type == "photo" ? "photo" : "video").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(formatDate(entry.ts)).font(.caption2).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if entry.photoId != nil { Label(tr("inPhotos"), systemImage: "photo.on.rectangle").font(.caption2) }
                    if let p = entry.filesPath { Label(p, systemImage: "folder").font(.caption2).lineLimit(1) }
                    if entry.photoId == nil && entry.filesPath == nil { Text(tr("fromPC")).font(.caption2).foregroundStyle(.secondary) }
                }
                .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            if let u = URL(string: entry.postUrl), entry.postUrl.hasPrefix("http") {
                Button { openURL(u) } label: { Label(tr("openPostSafari"), systemImage: "safari") }
                Button { UIPasteboard.general.string = entry.postUrl } label: { Label(tr("copyLink"), systemImage: "doc.on.doc") }
            }
        }
    }
}
