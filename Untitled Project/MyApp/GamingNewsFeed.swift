import Foundation

nonisolated enum NewsSource: String, CaseIterable, Codable, Sendable {
    case ign = "IGN", gamespot = "GameSpot", pc = "PC Gamer"
    case steam = "Steam News", community = "Steam Community"

    var endpoint: String {
        switch self {
        case .ign: "https://feeds.feedburner.com/ign/games-all"
        case .gamespot: "https://www.gamespot.com/feeds/news/"
        case .pc: "https://www.pcgamer.com/rss/"
        case .steam: "https://store.steampowered.com/feeds/news/"
        case .community: "https://steamcommunity.com/games/CSGO/rss/"
        }
    }

    static let additionalGames = [(570,"Dota 2"), (1086940,"Baldur’s Gate 3"), (1245620,"Elden Ring")]

    func fetch() async -> [GamingStory] {
        async let main = readFeed(endpoint)
        var sources: [(String, Bool, String?)] = []
        switch self {
        case .ign:
            sources = ["pc-articles", "ps3-articles", "reviews", "articles", "news", "videos"].map {
                ("https://feeds.feedburner.com/ign/" + $0, !$0.hasSuffix("-articles"), nil)
            }
        case .gamespot:
            sources = ["reviews", "deals"].map { ("https://www.gamespot.com/feeds/" + $0 + "/", false, nil) }
        case .steam:
            sources = [("https://store.steampowered.com/feeds/news/app/593110/", false, nil)]
        case .community:
            var games = Self.additionalGames
            let chart = await HomeCache.shared.read("chart", as: [SteamGame].self) ?? []
            for game in chart where game.id > 0 && game.id != 730 && !games.contains(where: { $0.0 == game.id }) {
                games.append((game.id,game.name))
            }
            sources = games.map { ("https://store.steampowered.com/feeds/news/app/\($0.0)/", false, $0.1) }
        case .pc: break
        }
        let extra = await withTaskGroup(of: [GamingStory].self) { group in
            var rows: [GamingStory] = []
            for (index, source) in sources.enumerated() {
                guard !Task.isCancelled else { break }
                if index >= 4, let batch = await group.next() { rows += batch }
                group.addTask {
                    let items = await readFeed(source.0, reviews: source.1)
                    guard let name = source.2 else { return items }
                    return items.map { article in
                        GamingStory(source: self, title: name + " · " + article.title, summary: article.summary,
                                    link: article.link, image: article.image, date: article.date, articleHTML: article.articleHTML)
                    }
                }
            }
            for await batch in group { rows += batch }
            return rows
        }
        return await main + extra
    }

    private func readFeed(_ endpoint: String, reviews: Bool = false) async -> [GamingStory] {
        do {
            guard let url = URL(string: endpoint), url.scheme == "https" else { return [] }
            let request = URLRequest(url: url, timeoutInterval: 14)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count < 5_000_000, !Task.isCancelled else { return [] }
            return GamingRSS().read(data, source: self, reviews: reviews)
        } catch { return [] }
    }
}

nonisolated struct GamingStory: Identifiable, Codable, Sendable, Hashable {
    let source: NewsSource
    let title: String
    let summary: String
    let link: URL
    let image: URL?
    let date: Date?
    var articleHTML: String? = nil
    var id: URL { link }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.link == rhs.link }
    func hash(into hasher: inout Hasher) { hasher.combine(link) }
}

nonisolated final class GamingRSS: NSObject, XMLParserDelegate {
    private var source: NewsSource = .ign
    private var stories: [GamingStory] = []
    private var fields: [String:String]?
    private var field = ""
    private var image: URL?
    private let formatter = DateFormatter()

    private var reviews = false
    func read(_ data: Data, source: NewsSource, reviews: Bool = false) -> [GamingStory] {
        self.reviews = reviews
        self.source = source
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        return parser.parse() ? stories : []
    }

    private func secureURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String:String]) {
        if name == "item" { fields = [:]; image = nil }
        guard fields != nil else { return }
        field = ["title", "link", "pubDate", "description"].contains(name) ? name : ""
        if name == "content:encoded" { field = "review" }
        if image == nil, ["media:thumbnail", "media:content", "enclosure"].contains(name),
           (attributes["type"] ?? "image/").hasPrefix("image/") {
            image = secureURL(attributes["url"])
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if !field.isEmpty { fields?[field, default: ""] += text }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        field = ""
        guard name == "item", let item = fields else { return }
        fields = nil
        guard let title = item["title"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty, let url = secureURL(item["link"]) else { return }
        let date = item["pubDate"].flatMap { formatter.date(from: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if reviews {
            let review = title + " " + (item["description"] ?? "") + " " + (item["review"] ?? "")
            guard review.range(of: #"(?i)\b(gameplay|games?|gaming|playstation|xbox|nintendo|ps5|steam|switch 2|rpg|esports|dlc|multiplayer)\b"#, options: .regularExpression) != nil else { return }
        }
        let description = item["description"] ?? ""
        let full = item["review"] ?? description
        let html = String((description.isEmpty ? full : description).prefix(12000))
        if image == nil, let match = html.firstMatch(of: /<img[^>]*?\ssrc=["'](https:\/\/[^"']+)["']/) {
            image = secureURL(String(match.1).replacingOccurrences(of: "&amp;", with: "&"))
        }
        let plain = html.replacing(/<[^>]*>/, with: " ")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&#8217;", with: "’")
            .replacingOccurrences(of: "&amp;", with: "&")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let snippet = plain.count > 650 ? String(plain.prefix(650)) + "…" : plain
        stories.append(GamingStory(source: source, title: title, summary: snippet == title ? "" : snippet,
                                   link: url, image: image, date: date,
                                   articleHTML: full.isEmpty ? nil : full))
    }
}
