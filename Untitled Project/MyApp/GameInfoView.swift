import SwiftUI

struct GameInfoView: View {
    private let muteSpacingBelowShare: CGFloat = 12
    let game: UnifiedGame
    var original: SteamGame? = nil
    @Environment(\.dismiss) private var dismiss
    @AppStorage("carouselGradient") private var gradient = true
    @State private var shade: Color = .black
    @State private var cast = GameCastLoader()
    @State private var castRetry = 0
    @State private var info: GameInfo?
    @State private var retry = 0
    @State private var clip: FullScreenTrailer.Clip?
    @State private var photo: Int?
    @State private var expanded = false

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let info {
                        GeometryReader { header in
                            let top = header.frame(in: .named("details")).minY
                            let pull = max(0, top)
                            SteamCarousel(games: [info.hero], top: top, coverColor: $shade,
                                          gradient: gradient, paused: photo != nil || clip != nil,
                                          openTrailer: { clip = .init(url: $0) },
                                          muteTopPadding: screen.safeAreaInsets.top + 6 + 44
                                              + muteSpacingBelowShare + max(0, -top))
                                .frame(height: header.size.height + pull)
                                .offset(y: -pull)
                        }
                        .frame(height: max(390, min(710, screen.size.height * 0.68)))
                        .accessibilityLabel(game.title)
                        details(info)
                    } else {
                        Color.black
                            .frame(height: max(390, min(710, screen.size.height * 0.68)))
                            .overlay {
                                AsyncImage(url: original?.poster ?? original?.artwork ?? game.image) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else {
                                        CarouselSkeleton()
                                    }
                                }
                            }
                            .clipped()
                            .overlay {
                                LinearGradient(colors: [.clear, .clear, .black], startPoint: .top, endPoint: .bottom)
                            }
                            .overlay(alignment: .bottom) {
                                Text(game.title).font(.largeTitle.bold())
                                    .multilineTextAlignment(.center).padding(20)
                            }
                        ShelfSkeleton(width: screen.size.width, ratio: 16.0 / 9)
                    }
                }
                .padding(.bottom, 36)
            }
            .coordinateSpace(name: "details")
            .background((gradient ? shade : Color.black).ignoresSafeArea())
            .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .topLeading) {
            HStack {
                GlassBackButton { dismiss() }
                Spacer()
                if let url = info?.steam ?? info?.epic {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: Circle())
                }
            }
            .padding(.horizontal, 16).padding(.top, 6)
        }
        .swipeBack { dismiss() }
        .preferredColorScheme(.dark)
        .task(id: castRetry) { await cast.load(game) }
        .task(id: retry) {
            let result = await GameInfo.load(game, original: original)
            if !Task.isCancelled { info = result }
        }
        .fullScreenCover(item: $clip) { selected in
            FullScreenTrailer(clip: selected)
        }
        .fullScreenCover(isPresented: Binding(get: { photo != nil }, set: { if !$0 { photo = nil } })) {
            if let info {
                TabView(selection: Binding(get: { photo ?? 0 }, set: { photo = $0 })) {
                    ForEach(info.screenshots.indices, id: \.self) { index in
                        screenshot(info.screenshots[index], fit: true).tag(index)
                    }
                }
                .tabViewStyle(.page)
                .background(Color.black.ignoresSafeArea())
                .overlay(alignment: .topLeading) { GlassBackButton { photo = nil }.padding() }
                .swipeBack { photo = nil }
            }
        }
    }

    @ViewBuilder
    private func details(_ item: GameInfo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(game.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack { stores(item) }.fixedSize()
                VStack(alignment: .leading) { stores(item) }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            if !item.hasMetadata {
                Button("Retry game details") { retry += 1 }.buttonStyle(.glass)
            }
            if !item.hero.synopsis.isEmpty {
                Text("About").font(.title2.bold()).padding(.top, 6)
                Text(item.hero.synopsis).lineSpacing(4).lineLimit(expanded ? nil : 5)
                if item.hero.synopsis.count > 180 {
                    Button(expanded ? "Show less" : "Read more") { expanded.toggle() }
                }
            }
        }
        .padding(.horizontal, 20)

        if !item.screenshots.isEmpty {
            Text("Screenshots").font(.title2.bold()).padding(.horizontal, 20)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(item.screenshots.indices, id: \.self) { index in
                        Button { photo = index } label: {
                            Color.clear.frame(width: 288, height: 162)
                                .overlay { screenshot(item.screenshots[index], fit: false) }
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                        }
                        .accessibilityLabel("Screenshot \(index + 1)")
                    }
                }.scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
        }
        if item.hasMetadata {
            VStack(alignment: .leading, spacing: 14) {
                Text("Game details").font(.title2.bold())
                fact("Release date", item.release)
                fact("Developer", item.developer)
                fact("Publisher", item.publisher)
                fact("Steam platforms", item.platforms)
                fact("Steam achievements", item.achievements.map { String($0) })
                fact("Tags", item.tags.prefix(5).joined(separator: " · "))
            }.padding(.horizontal, 20)
        }
        GameCast(loader: cast) { castRetry += 1 }.id(game.id)
    }

    @ViewBuilder
    private func stores(_ item: GameInfo) -> some View {
        if let url = item.steam {
            Link(destination: url) {
                Label(item.price.map { "Steam · " + $0 } ?? "Steam", systemImage: "arrow.up.right")
            }
        }
        if let url = item.epic {
            Link(destination: url) { Label("Epic Games", systemImage: "arrow.up.right") }
        }
    }

    @ViewBuilder
    private func fact(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            Divider()
            LabeledContent(title) { Text(value).multilineTextAlignment(.trailing) }
        }
    }

    private func screenshot(_ url: URL, fit: Bool) -> some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else if phase.error != nil {
                Image(systemName: "photo").foregroundStyle(.secondary)
            } else { LoadingSkeleton() }
        }
    }
}
