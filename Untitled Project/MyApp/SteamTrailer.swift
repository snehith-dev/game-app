import SwiftUI
import AVFoundation

struct SteamTrailer: UIViewRepresentable {
    let url: URL
    let muted: Bool
    let play: Bool
    var onShade: ((Color) -> Void)? = nil
    let playbackChanged: @MainActor (Bool) -> Void

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer { layer as! AVPlayerLayer }
        var playbackChanged: (@MainActor (Bool) -> Void)?
        let palette = TrailerPalette()
        private var observation: NSKeyValueObservation?
        private var started = false
        private var source: URL?

        func configure(_ url: URL, muted: Bool, play: Bool) {
            if source != url {
                stop()
                source = url
                video.videoGravity = .resizeAspectFill
                let player = AVPlayer(url: url)
                player.isMuted = muted
                player.currentItem?.preferredPeakBitRate = 0
                video.player = player
                if let item = player.currentItem {
                    NotificationCenter.default.addObserver(
                        self, selector: #selector(replay(_:)),
                        name: AVPlayerItem.didPlayToEndTimeNotification, object: item
                    )
                }
                observation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
                    Task { @MainActor [weak self, weak player] in
                        guard let self, let player, self.video.player === player else { return }
                        self.playbackChanged?(player.timeControlStatus == .playing)
                    }
                }
            }
            if play, palette.publish != nil, let player = video.player {
                palette.start(player)
            } else {
                palette.stop()
            }
            if play && !started {
                started = true
                video.player?.play()
            }
            video.player?.isMuted = muted
        }

        @objc private func replay(_ notification: Notification) {
            guard started, let player = video.player,
                  let item = notification.object as? AVPlayerItem,
                  item === player.currentItem else { return }
            Task { @MainActor [weak self, weak player] in
                guard let player, self?.video.player === player,
                      await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero),
                      self?.started == true, self?.video.player === player else { return }
                player.play()
            }
        }

        func stop() {
            NotificationCenter.default.removeObserver(
                self, name: AVPlayerItem.didPlayToEndTimeNotification, object: nil
            )
            palette.stop()
            observation = nil
            video.player?.pause()
            video.player = nil
            started = false
            source = nil
        }
    }

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) {
        view.playbackChanged = playbackChanged
        view.palette.publish = onShade
        view.configure(url, muted: muted, play: play)
    }
    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.stop() }
}
