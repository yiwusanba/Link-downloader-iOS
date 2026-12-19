import SwiftUI

@main
struct LinkDLApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            Group {
                if SelfTest.isEnabled {
                    SelfTestView()
                } else {
                    ContentView()
                }
            }
            .environmentObject(store)
            .environmentObject(store.downloads)
        }
    }
}
