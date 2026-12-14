import Foundation

nonisolated struct GameResult: Identifiable, Sendable {
    let id: String
    let title: String
    let image: URL?
    let epic: Bool

    func destination() async throws -> URL {
        if !epic { return URL(string: "https://store.steampowered.com/app/\(id)/")! }
        struct Offer: Decodable {
            struct Page: Decodable { let pageSlug: String? }
            let offerMappings: [Page]?
            let productSlug: String?
        }
        let url = URL(string: "https://api.egdata.app/offers/")!.appendingPathComponent(id)
        let offer: Offer = try await GameSearch.fetch(url)
        if let slug = offer.offerMappings?.compactMap(\.pageSlug).first ?? offer.productSlug, !slug.isEmpty {
            return URL(string: "https://store.epicgames.com/en-US/p/")!.appendingPathComponent(slug)
        }
        var parts = URLComponents(string: "https://store.epicgames.com/en-US/browse")!
        parts.queryItems = [URLQueryItem(name: "q", value: title)]
        guard let link = parts.url else { throw URLError(.badURL) }
        return link
    }
}

nonisolated enum GameSearch {
    private struct Steam: Decodable {
        struct Item: Decodable {
            let id: Int
            let name, type: String
            let tiny_image: URL?
        }
        let items: [Item]
    }
    // Steam storesearch calls both games and DLC "app". Verify all IDs in one request.
    private struct Browse: Decodable {
        struct Entry: Decodable {
            let id, type, success: Int?
        }
        struct Response: Decodable { let store_items: [Entry]? }
        let response: Response
    }

    private static func baseGames(_ items: [Steam.Item]) async throws -> Set<Int> {
        guard !items.isEmpty else { return [] }
        try Task.checkCancellation()
        let input: [String: Any] = [
            "ids": items.map { ["appid": $0.id] },
            "context": ["language": "english", "country_code": Locale.current.region?.identifier ?? "IN"]
        ]
        var url = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1/")!
        let json = try JSONSerialization.data(withJSONObject: input)
        url.queryItems = [URLQueryItem(name: "input_json", value: String(decoding: json, as: UTF8.self))]
        guard let endpoint = url.url else { throw URLError(.badURL) }
        let result: Browse = try await fetch(endpoint)
        return Set((result.response.store_items ?? []).compactMap { item in
            item.success == 1 && item.type == 0 ? item.id : nil
        })
    }

    private struct Epic: Decodable {
        struct Item: Decodable {
            struct Art: Decodable { let type, url: String }
            let id, title: String
            let offerType: String?
            let keyImages: [Art]?
        }
        let offers: [Item]
    }

    static func fetch<T: Decodable>(_ url: URL) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func results(_ query: String, epic: Bool) async throws -> [GameResult] {
        var parts = URLComponents(string: epic ? "https://api.egdata.app/search/v2/search" : "https://store.steampowered.com/api/storesearch/")!
        parts.queryItems = [URLQueryItem(name: epic ? "title" : "term", value: query)]
        if !epic {
            parts.queryItems?.append(URLQueryItem(name: "l", value: "english"))
            parts.queryItems?.append(URLQueryItem(name: "cc", value: Locale.current.region?.identifier ?? "IN"))
        }
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw URLError(.badURL) }
        var matches: [GameResult]
        if epic {
            let page: Epic = try await fetch(url)
            var seen = Set<String>()
            matches = page.offers.compactMap { item in
                guard item.offerType == "BASE_GAME", seen.insert(item.title.lowercased()).inserted else { return nil }
                let art = item.keyImages?.first { $0.type == "OfferImageWide" }?.url
                return GameResult(id: item.id, title: item.title, image: art.flatMap(URL.init(string:)), epic: true)
            }
        } else {
            let page: Steam = try await fetch(url)
            let apps = page.items.filter { $0.type == "app" }
            let ids = try await baseGames(apps)
            matches = apps.filter { ids.contains($0.id) }.map {
                GameResult(id: String($0.id), title: $0.name, image: $0.tiny_image, epic: false)
            }
        }
        let term = query.lowercased()
        return matches.sorted { $0.title.lowercased().hasPrefix(term) && !$1.title.lowercased().hasPrefix(term) }
    }
}

nonisolated struct UnifiedGame: Identifiable, Sendable {
    let id: String
    let title: String
    var steam: GameResult?
    var epic: GameResult?
    var image: URL? { epic?.image ?? steam?.image }

    // Keep sequel numbers and edition names while ignoring storefront typography.
    static func key(_ title: String) -> String {
        title.replacingOccurrences(of: "[™®©’']", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&", with: " and ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                     locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func merge(_ listings: [GameResult], query: String) -> [Self] {
        let term = key(query)
        var rows: [Self] = []
        var indices: [String: Int] = [:]
        for listing in listings {
            let normalized = key(listing.title)
            let id = normalized.isEmpty ? listing.title : normalized
            if indices[id] == nil {
                indices[id] = rows.count
                rows.append(Self(id: id, title: listing.title))
            }
            guard let index = indices[id] else { continue }
            if listing.epic {
                if rows[index].epic == nil { rows[index].epic = listing }
            } else if rows[index].steam == nil { rows[index].steam = listing }
        }
        func priority(_ item: Self) -> Int {
            item.id == term ? 0 : item.id.hasPrefix(term) ? 1 : 2
        }
        return rows.sorted { priority($0) < priority($1) }
    }
}
