import SwiftUI

struct SteamCarousel: View {
    let games: [SteamGame]
    let top: CGFloat
    @Binding var coverColor: Color
    let gradient: Bool
    @AppStorage("dynamicTrailerGradient") private var dynamicTrailerGradient = true
    var paused = false
    var openInfo: ((SteamGame) -> Void)? = nil
    var openTrailer: ((URL) -> Void)? = nil
    var muteTopPadding: CGFloat = 62
    @State private var palette: [Int: Color] = [:]
    @State private var trailerPage: Int?
    @State private var position: CGFloat = 0
    @State private var selected: Int? = 0
    @State private var muted = true
    @State private var visible = false
    @State private var resting = true
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Virtual pages have distinct identities, but share the same game data.
    private var pages: Range<Int> {
        let count = games.count
        return count > 1 ? (-4 * count)..<(5 * count) : 0..<count
    }

    private func index(_ page: Int) -> Int {
        let count = max(1, games.count)
        return (page % count + count) % count
    }

    private var current: SteamGame? {
        games.isEmpty ? nil : games[index(selected ?? 0)]
    }

    // Each repeated block starts at the same color. At the last page,
    // interpolate toward the first cover, including during a reverse swipe.
    private func updateShade(at offset: CGFloat, artworkLoaded: Bool = false) {
        guard trailerPage == nil, gradient, !games.isEmpty, offset.isFinite else { return }
        let page = Int(floor(offset))
        let t = Double(offset - CGFloat(page))
        let left = palette[games[index(page)].id]
        let right = palette[games[index(page + 1)].id]
        let color: Color
        if let left, let right {
            let fraction = t * t * (3 - 2 * t)
            color = left.mix(with: right, by: fraction, in: .perceptual)
        } else if let available = t < 0.5 ? left : right {
            color = available
        } else {
            return
        }
        guard color != coverColor else { return }
        if artworkLoaded && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.32)) { coverColor = color }
        } else {
            coverColor = color
        }
    }

    private func setTrailerShade(_ color: Color?, page: Int) {
        if let color {
            guard gradient, dynamicTrailerGradient, resting, selected == page, visible, !paused, !reduceMotion else { return }
            trailerPage = page
            let blended = coverColor.mix(with: color, by: 0.65, in: .perceptual)
            withAnimation(.easeInOut(duration: 0.5)) { coverColor = blended }
        } else if trailerPage == page {
            trailerPage = nil
            updateShade(at: position, artworkLoaded: true)
        }
    }

    private func go(to id: Int) {
        guard let target = games.firstIndex(where: { $0.id == id }) else { return }
        let page = selected ?? 0
        let base = page - index(page) + target
        let closest = [base, base - games.count, base + games.count]
            .filter { pages.contains($0) }
            .min { abs($0 - page) < abs($1 - page) }
        withAnimation(reduceMotion ? nil : .snappy) { selected = closest }
    }

    private func settle() {
        // Recenter off the visible seam, only once horizontal motion has stopped.
        if let page = selected, games.count > 1, abs(page) >= 2 * games.count {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { selected = index(page) }
        }
        resting = true
    }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pages, id: \.self) { page in
                        let game = games[index(page)]
                        let active = page == selected
                        SteamSlide(game: game, top: top, muted: $muted,
                                   palette: $palette, gradient: gradient, sampleTrailer: gradient && dynamicTrailerGradient, shade: gradient ? coverColor : .black,
                                   allowsParallax: games.count > 1,
                                   playing: active && resting && visible && scene == .active && !reduceMotion && !paused, openInfo: openInfo, openTrailer: openTrailer, muteTopPadding: muteTopPadding,
                                   onShade: { setTrailerShade($0, page: page) })
                            .frame(width: geometry.size.width, height: height)
                            .clipped()
                            .id(page)
                    }
                }
                .scrollTargetLayout()
            }
            .id(games.map(\.id))
            .scrollIndicators(.hidden)
            .scrollDisabled(games.count <= 1)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $selected, anchor: .center)
            .onScrollGeometryChange(for: CGFloat.self) { scroll in
                let width = scroll.containerSize.width
                guard width > 0 else { return 0 }
                return (scroll.contentOffset.x + scroll.contentInsets.leading) / width
            } action: { _, offset in
                position = offset
                updateShade(at: offset)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .idle { settle() } else { resting = false }
            }
            .onScrollVisibilityChange(threshold: 0.5) { visible = $0 }
            .onChange(of: games.map(\.id)) { _, ids in
                if !pages.contains(selected ?? 0) || selected == nil { selected = ids.isEmpty ? nil : 0 }
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 0) {
                    ForEach(games.count > 1 ? games : []) { game in
                        Button {
                            go(to: game.id)
                        } label: {
                            Circle()
                                .fill(.white.opacity(current?.id == game.id ? 1 : 0.38))
                                .frame(width: 7, height: 7)
                                .frame(width: 18, height: 36)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(game.name)
                        .accessibilityAddTraits(current?.id == game.id ? .isSelected : [])
                    }
                }
            }
        }
        .onChange(of: palette, initial: true) { _, _ in
            updateShade(at: position, artworkLoaded: true)
        }
        .onChange(of: dynamicTrailerGradient) { _, enabled in
            if !enabled, let page = trailerPage { setTrailerShade(nil, page: page) }
        }
        .onChange(of: gradient) { _, enabled in
            trailerPage = nil
            if enabled { updateShade(at: position, artworkLoaded: true) }
        }
        .onDisappear { visible = false }
    }
}

private struct SteamSlide: View {
    let game: SteamGame
    let top: CGFloat
    @Binding var muted: Bool
    @Binding var palette: [Int: Color]
    let gradient: Bool
    let sampleTrailer: Bool
    let shade: Color
    let allowsParallax: Bool
    let playing: Bool
    let openInfo: ((SteamGame) -> Void)?
    let openTrailer: ((URL) -> Void)?
    let muteTopPadding: CGFloat
    let onShade: (Color?) -> Void

    private func showCover(_ image: Image) -> some View {
        image.resizable().interpolation(.high).scaledToFill()
            .onAppear { coverShown = true }
            .task(id: gradient) {
                guard gradient, palette[game.id] == nil else { return }
                palette[game.id] = Self.coverShade(image)
            }
    }

    // Sample the already decoded poster once per game for the fallback gradient.
    private static func coverShade(_ image: Image) -> Color {
        let thumbnail = ImageRenderer(content: image.resizable().frame(width: 12, height: 16))
        guard let cg = thumbnail.cgImage else { return .black }
        var bytes = [UInt8](repeating: 0, count: 12 * 16 * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 12, height: 16,
                bitsPerComponent: 8, bytesPerRow: 48, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 12, height: 16))
            return true
        }
        guard drawn else { return .black }
        var sum = SIMD3<Double>.zero
        var weight = 0.0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let rgb = SIMD3(Double(bytes[i]), Double(bytes[i+1]), Double(bytes[i+2])) / 255
            let high = rgb.max()
            guard high > 0.07, bytes[i+3] > 128 else { continue }
            let saturation = (high - rgb.min()) / high
            let w = 0.08 + saturation * saturation
            sum += rgb * w
            weight += w
        }
        guard weight > 0 else { return .black }
        // Cap luminance for white title art and captions, including bright covers.
        let mean = sum / weight
        let shade = mean * min(0.65, 0.25 / mean.max())
        return Color(red: shade.x, green: shade.y, blue: shade.z)
    }
    @State private var trailerPlaying = false
    @State private var titleHidden = false
    @State private var activity = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var idleKey: Int? {
        canPreview && ready && trailerPlaying && !voiceOver ? activity : nil
    }

    private func showTitle() {
        guard trailerPlaying || titleHidden else { return }
        titleHidden = false
        activity &+= 1
    }

    @State private var ready = false
    @State private var coverShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cover: URL? {
        game.poster ?? URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(game.id)/library_600x900.jpg")
    }

    @State private var epicMedia: EpicMedia?
    private var trailerURL: URL? { game.trailer ?? epicMedia?.trailer }
    private var canPreview: Bool { playing && coverShown && trailerURL != nil }

    @ViewBuilder private var poster: some View {
        AsyncImage(url: cover) { phase in
            switch phase {
            case .success(let image):
                showCover(image)
            case .failure:
                AsyncImage(url: game.standardPoster ?? game.scene ?? game.artwork) { fallback in
                    if let image = fallback.image {
                        showCover(image)
                    } else if fallback.error != nil {
                        Color.black.onAppear { coverShown = true }
                    } else {
                        LoadingSkeleton()
                    }
                }
            default:
                LoadingSkeleton()
            }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { bounds in
                let width = bounds.size.width
                let height = bounds.size.height
                let x = bounds.frame(in: .scrollView(axis: .horizontal)).minX
                let shift = (reduceMotion || !allowsParallax) ? 0 : -min(width, max(-width, x)) * 0.25
                Color.black
                    .overlay { poster }
                    .overlay {
                        if canPreview, let url = trailerURL {
                            SteamTrailer(url: url, muted: muted, play: ready, onShade: sampleTrailer ? onShade : nil) { active in
                                trailerPlaying = active
                                if !active { titleHidden = false; onShade(nil) }
                            }
                                .onDisappear {
                                    onShade(nil)
                                    trailerPlaying = false
                                    titleHidden = false
                                }
                                .opacity(ready ? 1 : 0)
                                .animation(.easeInOut(duration: 0.3), value: ready)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: width, height: height)
                    .clipped()
                    .scaleEffect(1 + max(0, top) / max(1, height) * 0.32, anchor: .top)
                    .offset(x: shift, y: max(0, -top))
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(0.35), location: 0),
                .init(color: .clear, location: 0.25),
                .init(color: .clear, location: 0.70),
                .init(color: shade.opacity(0.25), location: 0.787),
                .init(color: shade.opacity(0.92), location: 0.907),
                .init(color: shade, location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 9) {
                SteamTitleArtwork(game: game, logo: epicMedia?.logo ?? game.titleLogo)
                if !game.genre.isEmpty {
                    Text(game.genre).font(.subheadline.weight(.medium))
                }
            }
            .opacity(titleHidden ? 0 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: titleHidden ? 0.4 : 0.2),
                       value: titleHidden)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.bottom, openInfo == nil ? 16 : 42)
            .accessibilityHidden(openInfo != nil)

            // Keep the hit area independent of the fading title and below playback controls.
            if let openInfo {
                Button { openInfo(game) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(game.name)
                .accessibilityHint("Opens game details")
            } else if let openTrailer, let url = trailerURL {
                Button { openTrailer(url) } label: {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play trailer full screen")
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { showTitle() })
        .onChange(of: top) { _, _ in showTitle() }
        .onChange(of: muted) { _, _ in showTitle() }
        .task(id: idleKey) {
            titleHidden = false
            guard idleKey != nil else { return }
            do {
                try await Task.sleep(for: .milliseconds(2500))
                try Task.checkCancellation()
                titleHidden = true
            } catch { return }
        }
        .overlay(alignment: .topTrailing) {
            if playing && ready && trailerURL != nil {
                TrailerVolumeControl(muted: $muted)
                    .padding(.top, muteTopPadding).padding(.trailing, 16)
            }
        }
        .task(id: game.id) {
            epicMedia = nil
            guard let id = game.epicID else { return }
            let media = await EpicMediaCache.shared.media(id: id, name: game.name)
            if !Task.isCancelled { epicMedia = media }
        }
        .task(id: playing && coverShown) {
            ready = false
            guard playing && coverShown else { return }
            try? await Task.sleep(for: .milliseconds(2500))
            if !Task.isCancelled { ready = true }
        }
    }
}

private struct SteamTitleArtwork: View {
    let game: SteamGame
    let logo: URL?

    var body: some View {
        AsyncImage(url: logo, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            if let image = phase.image {
                image.resizable()
                    .scaledToFit()
                    .shadow(color: .black.opacity(0.85), radius: 6, y: 2)
            } else {
                Text(game.name)
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(maxWidth: 280)
        .frame(height: 96, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.name)
    }
}
