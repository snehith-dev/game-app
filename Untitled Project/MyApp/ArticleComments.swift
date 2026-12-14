import Foundation

nonisolated struct ArticleComments: Sendable {
    let page: String
    let next: URL?
    let forum: String

    private struct SteamEvent: Decodable {
        struct Announcement: Decodable {
            let gid: String
            let forum_topic_id: String?
        }
        let gid: String
        let appid: Int
        let announcement_body: Announcement?
    }

    static func thread(in html: String, article: URL) -> URL? {
        guard let match = html.firstMatch(of: /data-partnereventstore="([^"]+)"/) else { return nil }
        let json = String(match.1).replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&amp;", with: "&")
        guard let events = try? JSONDecoder().decode([SteamEvent].self, from: Data(json.utf8)) else { return nil }
        let id = article.lastPathComponent
        // Adjacent announcements can be included on the same page.
        let event = events.first { $0.gid == id || $0.announcement_body?.gid == id }
            ?? (article.path.contains("/externalpost/") ? events.first : nil)
        guard let event, event.appid > 0, let topic = event.announcement_body?.forum_topic_id,
              let number = UInt64(topic), number > 0 else { return nil }
        return URL(string: "https://steamcommunity.com/app/\(event.appid)/eventcomments/\(number)/")
    }

    static func load(_ story: GamingStory) async throws -> Self {
        let html = try await page(story.link)
        try Task.checkCancellation()
        if story.source == .steam || story.source == .community,
           let url = thread(in: html, article: story.link) {
            return try await steamPage(url)
        }
        return Self(page: html, next: nil, forum: "")
    }

    static func steamPage(_ url: URL) async throws -> Self {
        guard url.host == "steamcommunity.com" else { throw URLError(.badURL) }
        let html = try await page(url)
        var next: URL?
        if let m = html.firstMatch(of: /"total_count":(\d+),"start":(\d+),"pagesize":(\d+)/),
           let total = Int(m.1), let start = Int(m.2), let size = Int(m.3), size > 0,
           start < total, total - start > size {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let current = parts?.queryItems?.first(where: { $0.name == "ctp" })?.value ?? "1"
            guard Int(current) == start / size + 1 else { throw URLError(.cannotParseResponse) }
            parts?.queryItems = [URLQueryItem(name: "ctp", value: String(start / size + 2))]
            next = parts?.url
        }
        return Self(page: "", next: next, forum: html)
    }

    private static func page(_ url: URL) async throws -> String {
        guard url.scheme == "https" else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 14))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              data.count < 7_000_000 else { throw URLError(.badServerResponse) }
        return String(decoding: data, as: UTF8.self)
    }
}
