import SwiftUI

struct AppearanceView: View {
    @AppStorage("carouselGradient") private var gradient = true
    @ObservedObject private var manager = AccentColorManager.shared

    var body: some View {
        List {
            Section {
                ColorPicker("Accent Color", selection: Binding(
                    get: { manager.currentAccentColor },
                    set: { manager.saveAccentColor($0) }
                ), supportsOpacity: false)
            } header: {
                Text("Interface")
            } footer: {
                Text("Choose a color for buttons, links, and selected tabs throughout the app.")
            }

            Section {
                Toggle("Gradient", isOn: $gradient)
            } header: {
                Text("Carousel")
            } footer: {
                Text("Blend the game’s cover colors into the background on Home.")
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    manager.reset()
                    gradient = true
                }
            }
        }
        .navigationTitle("Appearance")
        .background(AccentBackIndicator().frame(width: 0, height: 0))
    }
}

#Preview {
    NavigationStack {
        AppearanceView()
    }
}
