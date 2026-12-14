import SwiftUI

struct AppearanceView: View {
    @AppStorage("carouselGradient") private var gradient = true
    @AppStorage("dynamicTrailerGradient") private var dynamicTrailerGradient = true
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
                Toggle("Dynamic Trailer Gradient", isOn: $dynamicTrailerGradient)
                    .disabled(!gradient)
            } header: {
                Text("Carousel")
            } footer: {
                Text("Use cover colors on Home and Game Info. Turn on Dynamic Trailer Gradient to follow the colors of the playing trailer.")
            }

            Section {
                Button("Reset to Default", role: .destructive) {
                    manager.reset()
                    gradient = true
                    dynamicTrailerGradient = true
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
