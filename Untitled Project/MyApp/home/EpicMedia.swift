import Foundation

nonisolated struct EpicMedia: Sendable, Codable {
    var logo: URL?
    var trailer: URL?

    private struct Media: Decodable {
        struct Video: Decodable {
            struct Output: Decodable {
                let url, contentType: String?
                let height: Int?
            }
            let outputs: [Output]?
        }
        let logo: String?
        let videos: [Video]?
    }
    private struct Search: Decodable {
        struct App: Decodable { let name, type: String; let id: Int }
        let items: [App]
    }
    private struct Details: Decodable {
        struct Info: Decodable {
            struct Movie: Decodable { let hls_h264: String? }
            let movies: [Movie]?
        }
        let data: Info?
    }
    private static func fetch<T: Decodable>(_ url: URL, _ type: T.Type) async -> T? {
        guard !Task.isCancelled,
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func clean(_ name: String) -> String {
        name.replacingOccurrences(of: "[™®©]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func secure(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }

    static func load(id: String, name: String) async -> Self {
        let url = URL(string: "https://api.egdata.app/offers/")!.appendingPathComponent(id).appendingPathComponent("media")
        let media = await fetch(url, Media.self)
        var result = Self(logo: secure(media?.logo))
        for video in media?.videos ?? [] {
            let files = video.outputs ?? []
            let hls = files.first { $0.contentType == "application/vnd.apple.mpegurl" }
            let mp4 = files.filter { $0.contentType == "video/mp4" }.max { ($0.height ?? 0) < ($1.height ?? 0) }
            if let playable = secure(hls?.url) ?? secure(mp4?.url) {
                result.trailer = playable
                break
            }
        }
        guard result.logo == nil || result.trailer == nil else { return result }
        var search = URLComponents(string: "https://store.steampowered.com/api/storesearch/")!
        search.queryItems = [URLQueryItem(name: "term", value: clean(name)), URLQueryItem(name: "l", value: "english"), URLQueryItem(name: "cc", value: "US")]
        guard let endpoint = search.url, let hits = await fetch(endpoint, Search.self) else { return result }
        let matches = hits.items.filter { $0.type == "app" && clean($0.name) == clean(name) }
        guard matches.count == 1, let app = matches.first else { return result }
        if result.logo == nil {
            result.logo = URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(app.id)/logo.png")
        }
        if result.trailer == nil {
            let details = URL(string: "https://store.steampowered.com/api/appdetails?appids=\(app.id)&filters=movies")!
            let listing = await fetch(details, [String: Details].self)
            result.trailer = listing?[String(app.id)]?.data?.movies?.compactMap { secure($0.hls_h264) }.first
        }
        return result
    }
}

actor EpicMediaCache {
    static let shared = EpicMediaCache()
    private var entries: [String: EpicMedia] = [:]
    private var pending: [String: Task<EpicMedia, Never>] = [:]
    func media(id: String, name: String) async -> EpicMedia {
        if let item = entries[id] { return item }
        if let request = pending[id] { return await request.value }
        let request = Task {
            let key = "media-" + String(id.utf8.map { String($0, radix: 16) }.joined().prefix(160))
            if let cached = await HomeCache.shared.read(key, as: EpicMedia.self) { return cached }
            let result = await EpicMedia.load(id: id, name: name)
            if result.logo != nil && result.trailer != nil {
                await HomeCache.shared.save(result, key: key)
            }
            return result
        }
        pending[id] = request
        let item = await request.value
        pending[id] = nil
        if item.trailer != nil || item.logo != nil { entries[id] = item }
        return item
    }
}
