import SwiftUI

@main
struct MultitabApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(model.posts)
                .environmentObject(model.history)
                .environmentObject(model.downloader)
                .environmentObject(model.pool)
                .environmentObject(model.more)
                .environmentObject(model.collections)
                .environmentObject(model.jobs)
                .environmentObject(model.follows)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() }
            if phase == .background {
                model.store.saveNow()
                model.posts.saveNow()
            }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var downloader: Downloader
    @Environment(\.scenePhase) private var scenePhase
    @State private var section = 0

    var body: some View {
        TabView(selection: $section) {
            TabsScreen()
                .tabItem { Label(tr("navTabs"), systemImage: "square.grid.2x2") }
                .tag(0)
            MediaScreen()
                .tabItem { Label(tr("navMedia"), systemImage: "photo.on.rectangle.angled") }
                .tag(1)
            DownloadsScreen()
                .tabItem { Label(tr("navDownloads"), systemImage: "arrow.down.circle") }
                .badge(downloader.pendingCount)
                .tag(2)
            SettingsScreen()
                .tabItem { Label(tr("navSettings"), systemImage: "gearshape") }
                .tag(3)
        }
        .tint(GradientTheme.pick(store.state.settings.gradient)?.a)
        .overlay(alignment: .bottom) { JobBanner() }
        .overlay {
            // 🔒 Che nội dung trong trình chuyển app
            if store.state.settings.privacyBlur && scenePhase != .active { PrivacyCover() }
        }
        .preferredColorScheme(store.colorScheme)
        .id(store.state.settings.lang) // đổi ngôn ngữ → vẽ lại toàn bộ
    }
}
