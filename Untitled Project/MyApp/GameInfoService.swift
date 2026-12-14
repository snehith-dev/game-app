import Foundation

nonisolated extension UnifiedGame {
    init(home game: SteamGame) {
        let item = GameResult(id: game.epicID ?? String(game.id), title: game.name,
                              image: game.artwork, epic: game.epicID != nil)
        self.init(id: Self.key(game.name), title: game.name,
                  steam: item.epic ? nil : item, epic: item.epic ? item : nil)
    }
}

nonisolated struct GameInfo: Sendable {
    let hero: SteamGame
    let steam: URL?
    let epic: URL?
    let developer: String?
    let publisher: String?
    let release: String?
    let screenshots: [URL]
    let tags: [String]
    let price: String?
    let achievements: Int?
    let platforms: String?
    let hasMetadata: Bool

    private struct Steam: Decodable {
        struct DateInfo: Decodable { let date: String? }
        struct Credit: Decodable { let description: String }
        struct Shot: Decodable { let path_full: String? }
        struct Film: Decodable { let hls_h264: String? }
        struct Price: Decodable { let final_formatted: String? }
        struct Awards: Decodable { let total: Int? }
        struct Systems: Decodable { let windows, mac, linux: Bool? }
        let developers, publishers: [String]?
        let release_date: DateInfo?
        let short_description, header_image: String?
        let genres: [Credit]?
        let screenshots: [Shot]?
        let movies: [Film]?
        let price_overview: Price?
        let is_free: Bool?
        let achievements: Awards?
        let platforms: Systems?
    }
    private struct Listing: Decodable { let data: Steam? }
    private struct Epic: Decodable {
        struct Image: Decodable { let type, url: String }
        struct Tag: Decodable { let name: String? }
        struct Mapping: Decodable { let pageSlug: String? }
        let developerDisplayName, publisherDisplayName, releaseDate, description, productSlug: String?
        let keyImages: [Image]?
        let tags: [Tag]?
        let offerMappings: [Mapping]?
        func images(_ type: String) -> [URL] {
            (keyImages ?? []).filter { $0.type == type }.compactMap { GameInfo.web($0.url) }
        }
    }

    private static func web(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme == "https" else { return nil }
        return url
    }

    private static func match(_ source: UnifiedGame, epic: Bool) async -> GameResult? {
        if let item = epic ? source.epic : source.steam { return item }
        let hits = try? await GameSearch.results(source.title, epic: epic)
        let exact = hits?.filter { UnifiedGame.key($0.title) == source.id } ?? []
        return exact.count == 1 ? exact.first : nil
    }

    private static func steamDetails(_ item: GameResult?) async -> Steam? {
        guard let id = item?.id, Int(id) != nil else { return nil }
        let region = Locale.current.region?.identifier ?? "IN"
        guard let url = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(id)&cc=\(region)&l=english") else { return nil }
        let page: [String: Listing]? = try? await GameSearch.fetch(url)
        return page?[id]?.data
    }

    private static func epicDetails(_ item: GameResult?) async -> Epic? {
        guard let id = item?.id else { return nil }
        return try? await GameSearch.fetch(URL(string: "https://api.egdata.app/offers/")!.appendingPathComponent(id))
    }

    static func load(_ source: UnifiedGame, original: SteamGame? = nil) async -> Self {
        async let steamMatch = match(source, epic: false)
        async let epicMatch = match(source, epic: true)
        let (s, e) = await (steamMatch, epicMatch)
        async let steamData = steamDetails(s)
        async let epicData = epicDetails(e)
        let (a, b) = await (steamData, epicData)
        let steamURL = s.flatMap { URL(string: "https://store.steampowered.com/app/\($0.id)/") }
        var epicURL = original?.epicStore
        if let slug = b?.offerMappings?.compactMap(\.pageSlug).first ?? b?.productSlug, !slug.isEmpty {
            epicURL = URL(string: "https://store.epicgames.com/en-US/p/")!.appendingPathComponent(slug)
        }
        if epicURL == nil, let e {
            var url = URLComponents(string: "https://store.epicgames.com/en-US/browse")!
            url.queryItems = [URLQueryItem(name: "q", value: e.title)]
            epicURL = url.url
        }
        let steamID = s.flatMap { Int($0.id) }
        let cover = steamID.flatMap { URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\($0)/library_600x900_2x.jpg") }
        let tall = b?.images("OfferImageTall").first
        let wide = web(a?.header_image) ?? b?.images("OfferImageWide").first ?? source.image
        let shots = a?.screenshots?.compactMap { web($0.path_full) } ?? []
        let gallery = shots.isEmpty ? b?.images("featuredMedia") ?? [] : shots
        let genres = a?.genres?.map(\.description) ?? []
        let tags = genres.isEmpty ? b?.tags?.compactMap(\.name) ?? [] : genres
        let trailer = original?.trailer ?? a?.movies?.compactMap { web($0.hls_h264) }.first
        let synopsis = a?.short_description ?? b?.description ?? original?.synopsis ?? ""
        let hero = SteamGame(id: steamID ?? original?.id ?? -1, rank: 0, name: source.title,
            synopsis: synopsis, genre: tags.prefix(2).joined(separator: " · "), trailer: trailer,
            scene: gallery.first ?? wide, artwork: wide, poster: original?.poster ?? tall ?? cover ?? wide,
            standardPoster: original?.standardPoster ?? gallery.first ?? wide,
            epicID: e?.id, epicStore: steamID == nil ? epicURL : nil)
        var platforms: [String] = []
        if a?.platforms?.windows == true { platforms.append("Windows") }
        if a?.platforms?.mac == true { platforms.append("macOS") }
        if a?.platforms?.linux == true { platforms.append("Linux") }
        let epicDate = b?.releaseDate.map { String($0.prefix(10)) }
        return Self(hero: hero, steam: steamURL, epic: epicURL,
                    developer: a?.developers?.joined(separator: ", ") ?? b?.developerDisplayName,
                    publisher: a?.publishers?.joined(separator: ", ") ?? b?.publisherDisplayName,
                    release: a?.release_date?.date ?? epicDate, screenshots: gallery, tags: tags,
                    price: a?.is_free == true ? "Free" : a?.price_overview?.final_formatted,
                    achievements: a?.achievements?.total,
                    platforms: platforms.isEmpty ? nil : platforms.joined(separator: ", "),
                    hasMetadata: a != nil || b != nil)
    }
}
