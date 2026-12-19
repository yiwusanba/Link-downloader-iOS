import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var downloads: DownloadManager

    var body: some View {
        TabView(selection: $store.selectedTab) {
            HomeView()
                .tabItem { Label("解析", systemImage: "link") }
                .tag(AppTab.home)

            DownloadsView()
                .tabItem { Label("下载", systemImage: "arrow.down.circle") }
                .badge(downloads.activeCount)
                .tag(AppTab.downloads)

            HistoryView()
                .tabItem { Label("历史", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.history)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(Theme.indigo)
    }
}
