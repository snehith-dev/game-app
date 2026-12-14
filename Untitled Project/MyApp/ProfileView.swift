import SwiftUI

struct ProfileView: View {
    var body: some View {
        NavigationStack {
            Color.clear
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            SettingsView()
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                                .labelStyle(.iconOnly)
                        }
                    }
                }
        }
    }
}
