import Foundation

nonisolated struct SteamCategory: Identifiable, Sendable, Codable {
    let id: String
    let title: String
    let games: [SteamGame]

    private struct Item: Decodable {
        let id: Int
        let type: Int
        let name: String
        let header_image: String?
    }
    private struct Shelf: Decodable { let items: [Item] }
    private struct Feed: Decodable {
        let top_sellers, new_releases, specials, coming_soon: Shelf?
    }
    private struct Lookup: Decodable {
        struct Entry: Decodable {
            struct Assets: Decodable { let header_2x: String? }
            let id: Int
            let type: Int?
            let assets: Assets?
        }
        struct Response: Decodable { let store_items: [Entry] }
        let response: Response
    }

    static func load() async throws -> [Self] {
        let url = URL(string: "https://store.steampowered.com/api/featuredcategories?l=english")!
        let (data, _) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 12))
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        let sections = [("top_sellers", "Top Sellers", feed.top_sellers),
                        ("new_releases", "New Releases", feed.new_releases),
                        ("specials", "Special Offers", feed.specials),
                        ("coming_soon", "Coming Soon", feed.coming_soon)]
        let ids = Set(sections.flatMap { $0.2?.items.prefix(15).filter { $0.type == 0 }.map(\.id) ?? [] })
        guard !ids.isEmpty else { throw URLError(.badServerResponse) }
        let input: [String: Any] = [
            "ids": ids.sorted().map { ["appid": $0] },
            "context": ["language": "english", "country_code": Locale.current.region?.identifier ?? "US"],
            "data_request": ["include_assets": true]
        ]
        var parts = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1/")!
        let json = try JSONSerialization.data(withJSONObject: input)
        parts.queryItems = [URLQueryItem(name: "input_json", value: String(decoding: json, as: UTF8.self))]
        let (details, _) = try await URLSession.shared.data(for: URLRequest(url: parts.url!, timeoutInterval: 12))
        let entries = try JSONDecoder().decode(Lookup.self, from: details).response.store_items
        var result: [Self] = []
        for (key, title, shelf) in sections {
            var games: [SteamGame] = []
            var seen = Set<Int>()
            for item in shelf?.items.prefix(15) ?? [] {
                guard item.type == 0, seen.insert(item.id).inserted,
                      let entry = entries.first(where: { $0.id == item.id && $0.type == 0 }) else { continue }
                let header = item.header_image.flatMap(URL.init(string:))
                let high = entry.assets?.header_2x.flatMap {
                    URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(item.id)/\($0)")
                }
                games.append(SteamGame(id: item.id, rank: games.count + 1, name: item.name,
                    synopsis: "", genre: "", trailer: nil, scene: nil, artwork: high ?? header, standardHeader: header))
                if games.count == 12 { break }
            }
            if !games.isEmpty { result.append(Self(id: key, title: title, games: games)) }
        }
        guard !result.isEmpty else { throw URLError(.cannotParseResponse) }
        return result
    }
}
