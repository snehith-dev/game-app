import SwiftUI

@main struct MyApp: App {
    @StateObject private var accent = AccentColorManager.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(accent.currentAccentColor)
        }
    }
}
