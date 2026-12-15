import SwiftUI

@main
struct ZhijianApp: App {
    @State private var session = SessionStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .tint(Theme.accent)
        }
    }
}
// retrigger: run 52 cancelled in queue (no runner)
