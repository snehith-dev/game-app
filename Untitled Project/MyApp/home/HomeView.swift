import SwiftUI

struct HomeView: View {
    @AppStorage("carouselGradient") private var gradient = true
    @Namespace private var gameZoom
    private struct Selection: Identifiable {
        let game: SteamGame
        let id: String
    }
    @State private var selectedGame: Selection?
    @State private var coverColor: Color = .black
    @State private var games: [SteamGame] = []
    @State private var categories: [SteamCategory] = []
    @State private var categoryError = false
    private enum Feed: CaseIterable { case chart, categories, sellers, giveaways }
    @State private var pending = Set(Feed.allCases)
    @State private var loading = false
    @State private var failed = false
    @State private var retry = 0

    @State private var epic: [SteamGame] = []
    @State private var giveaways: [SteamGame] = []
    @State private var epicError = false
    @State private var giveawayError = false

    private var featured: [SteamGame] {
        let offers = epic.isEmpty ? giveaways : epic
        var picks: [SteamGame] = []
        for i in 0..<max(games.count, offers.count) {
            if games.indices.contains(i) { picks.append(games[i]) }
            if offers.indices.contains(i) { picks.append(offers[i]) }
        }
        return Array(picks.prefix(10))
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if featured.isEmpty && !pending.isEmpty {
                        CarouselSkeleton()
                            .frame(height: max(420, min(760, proxy.size.height * 0.76)))
                    } else if !featured.isEmpty {
                        GeometryReader { hero in
                            let top = hero.frame(in: .named("homeFeed")).minY
                            let pull = max(0, top)
                            SteamCarousel(games: featured, top: top, coverColor: $coverColor, gradient: gradient, paused: selectedGame != nil, openInfo: { selectedGame = Selection(game: $0, id: "hero") })
                                .matchedTransitionSource(id: "hero", in: gameZoom)
                                .frame(height: hero.size.height + pull)
                                .offset(y: -pull)
                        }
                        .frame(height: max(420, min(760, proxy.size.height * 0.76)))
                    }
                    if !giveaways.isEmpty { shelf("Free This Week on Epic", giveaways, proxy.size.width) }
                    else if pending.contains(.giveaways) {
                        ShelfSkeleton(width: proxy.size.width, ratio: 16.0 / 9)
                    }
                    if !epic.isEmpty { shelf("Epic Games · Top Sellers", epic, proxy.size.width) }
                    else if pending.contains(.sellers) {
                        ShelfSkeleton(width: proxy.size.width, ratio: 16.0 / 9)
                    }
                    if epicError || giveawayError {
                        Button("Retry Epic Games") { retry += 1 }
                            .buttonStyle(.glass).padding(.horizontal, 18)
                    }
                    if !games.isEmpty { shelf("Trending on Steam", games, proxy.size.width) }
                    else if pending.contains(.chart) {
                        ShelfSkeleton(width: proxy.size.width, ratio: 460.0 / 215)
                    }
                    if categories.isEmpty && pending.contains(.categories) {
                        ForEach(0..<4, id: \.self) { _ in
                            ShelfSkeleton(width: proxy.size.width, ratio: 460.0 / 215)
                        }
                    }
                    ForEach(categories) { category in
                        shelf("Steam · " + category.title, category.games, proxy.size.width)
                    }
                    if categoryError && !failed {
                        Button("Retry Steam categories") { retry += 1 }
                            .buttonStyle(.glass)
                            .padding(.horizontal, 18)
                    }
                    if failed {
                        VStack(spacing: 12) {
                            Text(games.isEmpty ? "Couldn’t load the Steam chart." : "Couldn’t refresh the Steam chart.")
                            Button("Try Again") { retry += 1 }.buttonStyle(.glass)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 100)
                    }
                }
                .padding(.bottom, 36)
            }
            .coordinateSpace(name: "homeFeed")
            .background {
                (gradient ? coverColor : Color.black)
                    .ignoresSafeArea()
            }
            .environment(\.colorScheme, .dark)
            .refreshable { await refresh() }
        }
        .ignoresSafeArea(edges: .top)
        .fullScreenCover(item: $selectedGame) { selection in
            GameInfoView(game: UnifiedGame(home: selection.game), original: selection.game)
                .navigationTransition(.zoom(sourceID: selection.id, in: gameZoom))
        }
        .task(id: retry) {
            guard games.isEmpty || failed || categoryError || epicError || giveawayError else { return }
            if retry == 0 && games.isEmpty {
                let cache = HomeCache.shared
                games = await cache.read("chart", as: [SteamGame].self) ?? []
                epic = await cache.read("epic-genres-v2", as: [SteamGame].self) ?? []
                categories = await cache.read("categories", as: [SteamCategory].self) ?? []
            }
            await refresh()
        }
    }

    @ViewBuilder
    private func shelf(_ title: String, _ games: [SteamGame], _ width: CGFloat) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal, 18)
        let cardWidth = min(310, max(1, width * 0.67))
        let ratio: CGFloat = games.first?.epicStore == nil ? 460.0 / 215 : 16.0 / 9
        let size = CGSize(width: cardWidth, height: (cardWidth / ratio).rounded(.up))
        GameShelf(games: games, size: size) { game in
            let source = Selection(game: game, id: "\(title)-\(game.id)")
            Group {
                if game.epicStore != nil {
                    Button { selectedGame = source } label: {
                        Color.secondary.opacity(0.12)
                            .aspectRatio(16.0 / 9, contentMode: .fit)
                            .overlay {
                                AsyncImage(url: game.artwork) { phase in
                                    if let image = phase.image {
                                        image.resizable().scaledToFill()
                                    } else if phase.error != nil {
                                        Text(game.name).padding()
                                    } else { LoadingSkeleton() }
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(game.name)
                    .accessibilityHint("Opens game details")
                } else { SteamGameCard(game: game) { selectedGame = source } }
            }
            .matchedTransitionSource(id: source.id, in: gameZoom) { source in
                source.clipShape(RoundedRectangle(cornerRadius: 22))
            }
        }
        .frame(height: size.height)
        .id(title)
    }

    private func refresh() async {
        guard !loading else { return }
        loading = true
        if featured.isEmpty { pending = Set(Feed.allCases) }
        failed = false
        categoryError = false
        epicError = false
        giveawayError = false
        async let sellers: Void = loadEpic(free: false)
        async let offers: Void = loadEpic(free: true)
        async let shelves: Void = loadCategories()
        defer { loading = false }
        do {
            games = try await SteamCharts.popular()
            await HomeCache.shared.save(games, key: "chart")
        } catch {
            if !Task.isCancelled { failed = true }
        }
        pending.remove(.chart)
        _ = await (sellers, offers, shelves)
    }

    private func loadCategories() async {
        defer { pending.remove(.categories) }
        do {
            categories = try await SteamCategory.load()
            await HomeCache.shared.save(categories, key: "categories")
        } catch {
            if !Task.isCancelled { categoryError = true }
        }
    }

    private func loadEpic(free: Bool) async {
        defer { pending.remove(free ? .giveaways : .sellers) }
        do {
            let items = try await EpicGames.load(free: free)
            if free {
                giveaways = items
            } else {
                epic = items
                await HomeCache.shared.save(items, key: "epic-genres-v2")
            }
        } catch {
            guard !Task.isCancelled else { return }
            if free { giveawayError = true } else { epicError = true }
        }
    }
}
