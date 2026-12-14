import AVFoundation
import SwiftUI

@MainActor
final class TrailerPalette {
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    private weak var item: AVPlayerItem?
    private var task: Task<Void, Never>?
    var publish: ((Color) -> Void)?

    func start(_ player: AVPlayer) {
        guard task == nil, let item = player.currentItem else { return }
        self.item = item
        item.add(output)
        task = Task { [weak self, weak player, output] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let player, player.timeControlStatus == .playing else { continue }
                let time = player.currentTime()
                guard output.hasNewPixelBuffer(forItemTime: time),
                      let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
                      let rgb = await Frame(buffer: buffer).shade(), !Task.isCancelled else { continue }
                self?.publish?(Color(red: rgb.x, green: rgb.y, blue: rgb.z))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        item?.remove(output)
        item = nil
    }

    // Retain one decoded frame for read-only access on the concurrent executor.
    private nonisolated struct Frame: @unchecked Sendable {
        let buffer: CVPixelBuffer

        @concurrent func shade() async -> SIMD3<Double>? {
            guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let bytes = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)
            let row = CVPixelBufferGetBytesPerRow(buffer)
            var sum = SIMD3<Double>.zero
            var weight = 0.0
            // Favor the lower center visible in the portrait crop. Ignore fades to black.
            for y in stride(from: height / 2, to: height * 9 / 10, by: max(1, height / 32)) {
                for x in stride(from: width / 3, to: width * 2 / 3, by: max(1, width / 48)) {
                    let i = y * row + x * 4
                    let rgb = SIMD3(Double(bytes[i+2]), Double(bytes[i+1]), Double(bytes[i])) / 255
                    let peak = rgb.max()
                    guard peak > 0.07 else { continue }
                    let saturation = 1 - rgb.min() / peak
                    let w = 0.08 + saturation * saturation
                    sum += rgb * w
                    weight += w
                }
            }
            guard weight > 1 else { return nil }
            let mean = sum / weight
            return mean * min(0.65, 0.25 / mean.max())
        }
    }
}
