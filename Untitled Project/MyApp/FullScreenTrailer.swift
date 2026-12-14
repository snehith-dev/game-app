import Combine
import SwiftUI
import AVKit

struct FullScreenTrailer: View {
    struct Clip: Identifiable {
        let url: URL
        var id: URL { url }
    }

    let clip: Clip
    @Environment(\.dismiss) private var dismiss
    @State private var player = AVPlayer()
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GlassBackButton { dismiss() }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)

            if failed {
                ContentUnavailableView {
                    Label("Trailer unavailable", systemImage: "film")
                } actions: {
                    Button("Try Again") { play() }.buttonStyle(.glass)
                }
            } else {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .swipeBack { dismiss() }
        .preferredColorScheme(.dark)
        .onAppear { play() }
        .onReceive(player.publisher(for: \.currentItem)
            .compactMap { $0 }
            .map { $0.publisher(for: \.status) }
            .switchToLatest()
            .receive(on: RunLoop.main)) { status in
                if status == .failed { failed = true }
            }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
    }

    private func play() {
        failed = false
        player.replaceCurrentItem(with: AVPlayerItem(url: clip.url))
        player.play()
    }
}
