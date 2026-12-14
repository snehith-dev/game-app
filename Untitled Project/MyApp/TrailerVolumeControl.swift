import SwiftUI

struct TrailerVolumeControl: View {
    @Binding var muted: Bool

    var body: some View {
        Button { muted.toggle() } label: {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(muted ? "Unmute trailer" : "Mute trailer")
    }
}
