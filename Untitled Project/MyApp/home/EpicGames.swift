import Foundation

nonisolated enum EpicGames {
    private struct Offer: Decodable {
        struct Tag: Decodable { let name: String? }
        let tags: [Tag]?

        // Epic mixes genres with platform, multiplayer and promotional tags.
        private static let genres = [
            "Action", "Action-Adventure", "Adventure", "Arcade", "Battle Royale",
            "Card Game", "Casual", "City Builder", "Comedy", "Dungeon Crawler",
            "Exploration", "Fantasy", "Fighting", "FPS", "Horror", "Indie",
            "Metroidvania", "MMO", "MMORPG", "MOBA", "Music", "Open World",
            "Party", "Platformer", "Puzzle", "Racing", "Rhythm", "Rogue-Lite",
            "Roguelike", "RPG", "RTS", "Sandbox", "Sci-Fi", "Shooter",
            "Simulation", "Sports", "Stealth", "Strategy", "Survival Horror",
            "Survival", "Tactical", "Tower Defense", "Turn-Based", "Visual Novel"
        ]

        var genreText: String {
            let labels = Set((tags ?? []).compactMap { $0.name?.lowercased() })
            return Self.genres.filter { labels.contains($0.lowercased()) }
                .prefix(2).joined(separator: " · ")
        }

        struct Art: Decodable { let type, url: String }
        struct Mapping: Decodable { let pageSlug: String? }
        struct Promotions: Decodable {
            struct Group: Decodable {
                struct Window: Decodable {
                    struct Discount: Decodable { let discountPercentage: Int }
                    let startDate, endDate: String
                    let discountSetting: Discount
                }
                let promotionalOffers: [Window]
            }
            let promotionalOffers: [Group]
        }
        struct Price: Decodable {
            struct Total: Decodable { let discountPrice: Int? }
            let totalPrice: Total?
        }
        let id, title: String
        let description, productSlug, offerType: String?
        let keyImages: [Art]
        let offerMappings: [Mapping]?
        let promotions: Promotions?
        let price: Price?

        var freeNow: Bool {
            guard price?.totalPrice?.discountPrice == 0, let promotions else { return false }
            let parser = ISO8601DateFormatter()
            parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let now = Date()
            return promotions.promotionalOffers.flatMap(\.promotionalOffers).contains {
                guard let start = parser.date(from: $0.startDate), let end = parser.date(from: $0.endDate) else { return false }
                return start <= now && now < end && $0.discountSetting.discountPercentage == 0
            }
        }

        func game(rank: Int) -> SteamGame? {
            guard let slug = offerMappings?.compactMap(\.pageSlug).first ?? productSlug,
                  !slug.isEmpty, !title.lowercased().contains("mystery game") else { return nil }
            func art(_ type: String) -> URL? {
                guard let raw = keyImages.first(where: { $0.type == type })?.url,
                      let url = URL(string: raw), url.scheme == "https" else { return nil }
                return url
            }
            guard let wide = art("OfferImageWide") ?? art("DieselStoreFrontWide") ?? art("Thumbnail") else { return nil }
            let tall = art("OfferImageTall") ?? art("Thumbnail") ?? wide
            // Reserve negative identifiers for Epic cards in the shared carousel.
            let identifier = id.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
            return SteamGame(id: -1 - Int(identifier >> 1), rank: rank, name: title,
                synopsis: description ?? "", genre: genreText, trailer: nil, scene: wide,
                artwork: wide, poster: tall, standardPoster: wide, standardHeader: tall,
                epicID: id, epicStore: URL(string: "https://store.epicgames.com/en-US/p/")!.appendingPathComponent(slug))
        }
    }
    private struct Page: Decodable { let elements: [Offer] }
    private struct Giveaway: Decodable {
        struct Payload: Decodable {
            struct CatalogData: Decodable { let searchStore: Page }
            let Catalog: CatalogData
        }
        let data: Payload
    }

    static func load(free: Bool) async throws -> [SteamGame] {
        let country = Locale.current.region?.identifier ?? "IN"
        let address = free
            ? "https://store-site-backend-static.ak.epicgames.com/freeGamesPromotions?locale=en-US&country=\(country)&allowCountries=\(country)"
            : "https://api.egdata.app/offers/top-sellers"
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: URL(string: address)!, timeoutInterval: 12))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        let page = try free ? decoder.decode(Giveaway.self, from: data).data.Catalog.searchStore : decoder.decode(Page.self, from: data)
        var seen = Set<String>()
        let games = page.elements.filter { (free ? $0.freeNow : $0.offerType == "BASE_GAME") && seen.insert($0.id).inserted }
            .enumerated().compactMap { $0.element.game(rank: $0.offset + 1) }
        if !free && games.isEmpty { throw URLError(.cannotParseResponse) }
        return games
    }
}
