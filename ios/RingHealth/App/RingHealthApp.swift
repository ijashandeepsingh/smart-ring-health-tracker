import SwiftUI

@main
struct RingHealthApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onChange(of: scenePhase) { phase in
                    // Save when the app leaves the foreground, so a crash or a kill loses little.
                    if phase != .active {
                        model.saveNow()
                    }
                }
        }
    }
}
