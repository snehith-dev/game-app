import Foundation

nonisolated struct SteamGame: Identifiable, Sendable, Codable {
    let id: Int
    let rank: Int
    let name: String
    let synopsis: String
    let genre: String
    let trailer: URL?
    let scene: URL?
    var artwork: URL?
    var poster: URL?
    var standardPoster: URL?
    var standardHeader: URL?
    var epicID: String?
    var epicStore: URL?
    var titleLogo: URL? {
        guard epicStore == nil else { return nil }
        return URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(id)/logo.png")
    }
    var store: URL { epicStore ?? URL(string: "https://store.steampowered.com/app/\(id)/")! }
    var fallback: URL? {
        standardHeader ?? URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(id)/header.jpg")
    }
}

nonisolated enum SteamCharts {
    private struct Chart: Decodable {
        struct Response: Decodable { let ranks: [Entry] }
        let response: Response
    }
    private struct Entry: Decodable, Sendable {
        let rank, appid: Int
    }
    private struct Listing: Decodable {
        struct Info: Decodable {
            let name, type: String
            struct Genre: Decodable { let id: String; let description: String? }
            struct Movie: Decodable { let hls_h264: String? }
            struct Shot: Decodable { let path_full: String? }
            let movies: [Movie]?
            let screenshots: [Shot]?
            let short_description: String?
            let genres: [Genre]?
            let header_image: String?
        }
        let data: Info?
    }

    private static func fetch<T: Decodable>(_ url: URL, as: T.Type) async throws -> T {
        let request = URLRequest(url: url, timeoutInterval: 12)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func game(_ entry: Entry) async throws -> SteamGame? {
        let id = entry.appid
        let url = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(id)&filters=basic,genres,movies,screenshots")!
        let result = try await fetch(url, as: [String: Listing].self)
        guard let info = result[String(id)]?.data, info.type == "game" else { return nil }
        // Steam also labels some utility software as games.
        if info.genres?.contains(where: { $0.id == "57" }) == true { return nil }
        return SteamGame(id: id, rank: entry.rank, name: info.name,
                         synopsis: info.short_description ?? "",
                         genre: info.genres?.compactMap(\.description).prefix(2).joined(separator: " · ") ?? "",
                         trailer: info.movies?.compactMap { $0.hls_h264.flatMap(URL.init(string:)) }.first,
                         scene: info.screenshots?.first?.path_full.flatMap(URL.init(string:)),
                         artwork: info.header_image.flatMap { URL(string: $0) })
    }

    private struct Browse: Decodable {
        struct Assets: Decodable {
            let library_capsule_2x, library_capsule, header_2x: String?
        }
        struct Item: Decodable { let id: Int; let assets: Assets? }
        struct Response: Decodable { let store_items: [Item] }
        let response: Response
    }

    private static func artwork(_ ids: [Int]) async throws -> [Browse.Item] {
        let input: [String: Any] = [
            "ids": ids.map { ["appid": $0] },
            "context": ["language": "english", "country_code": "US"],
            "data_request": ["include_assets": true]
        ]
        let json = try JSONSerialization.data(withJSONObject: input)
        var parts = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1/")!
        parts.queryItems = [URLQueryItem(name: "input_json", value: String(decoding: json, as: UTF8.self))]
        guard let url = parts.url else { return [] }
        return try await fetch(url, as: Browse.self).response.store_items
    }

    static func popular() async throws -> [SteamGame] {
        let url = URL(string: "https://api.steampowered.com/ISteamChartsService/GetMostPlayedGames/v1/")!
        let chart = try await fetch(url, as: Chart.self)
        let entries = chart.response.ranks.sorted { $0.rank < $1.rank }.prefix(16)
        async let assets = try? artwork(entries.map(\.appid))
        var games: [SteamGame] = []
        // Refill each open slot immediately. Keep results in chart order.
        await withTaskGroup(of: SteamGame?.self) { group in
            var pending = entries.makeIterator()
            var groupPending = 0
            while groupPending < 6, let entry = pending.next() {
                groupPending += 1
                group.addTask { try? await game(entry) }
            }
            while let result = await group.next() {
                groupPending -= 1
                if let result { games.append(result) }
                if !Task.isCancelled, games.count + groupPending < 12, let entry = pending.next() {
                    groupPending += 1
                    group.addTask { try? await game(entry) }
                }
            }
        }
        try Task.checkCancellation()
        guard !games.isEmpty else { throw URLError(.cannotLoadFromNetwork) }
        let items = await assets ?? []
        for i in games.indices {
            let id = games[i].id
            guard let info = items.first(where: { $0.id == id })?.assets else { continue }
            let base = URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(id)/")!
            games[i].standardPoster = info.library_capsule.map { base.appendingPathComponent($0) }
            games[i].poster = info.library_capsule_2x.map { base.appendingPathComponent($0) } ?? games[i].standardPoster
            if let header = info.header_2x {
                games[i].standardHeader = games[i].artwork
                games[i].artwork = base.appendingPathComponent(header)
            }
        }
        return Array(games.sorted { $0.rank < $1.rank }.prefix(12))
    }
}
