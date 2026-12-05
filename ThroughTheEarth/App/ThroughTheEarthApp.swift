import SwiftUI

@main
struct ThroughTheEarthApp: App {
    init() { PerfMonitor.shared.mark("app start") }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
