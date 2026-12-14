import Foundation

nonisolated struct NewsArchive: Codable, Sendable {
    var stories: [GamingStory] = []
    var before: Int?
    var exhausted = false
    private var gameCursors: [Int:Int]?
    private var checkedMonth: Date?

    var canLoadCommunity: Bool {
        !exhausted || NewsSource.additionalGames.contains { gameCursors?[$0.0] != 0 }
    }

    private mutating func addCommunityPages() async throws {
        var games = NewsSource.additionalGames
        games.insert((730,""), at: 0)
        var succeeded = false
        for (id,name) in games {
            try Task.checkCancellation()
            let cursor = id == 730 ? before : gameCursors?[id]
            if (id == 730 && exhausted) || cursor == 0 { continue }
            let address = "https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=\(id)&count=50&feeds=steam_community_announcements&maxlength=600" + (cursor.map { "&enddate=\($0)" } ?? "")
            do {
                let request = URLRequest(url: URL(string: address)!, timeoutInterval: 12)
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                var page = Self()
                page.before = cursor
                try page.readSteam(data, .community)
                if id == 730 {
                    exhausted = page.exhausted
                    before = page.before
                } else {
                    if gameCursors == nil { gameCursors = [:] }
                    gameCursors?[id] = page.exhausted ? 0 : page.before
                }
                merge(page.stories.map { story in
                    GamingStory(source: .community, title: name.isEmpty ? story.title : name + " · " + story.title,
                                summary: story.summary, link: story.link, image: story.image, date: story.date)
                }, older: true)
                succeeded = true
            } catch { try Task.checkCancellation() }
        }
        if !succeeded { throw URLError(.badServerResponse) }
    }

    mutating func merge(_ additions: [GamingStory], older: Bool) {
        var seen = Set<URL>()
        var announcements = Set<String>()
        let combined = older ? stories + additions : additions + stories
        stories = combined.filter { article in
            guard seen.insert(article.link).inserted else { return false }
            if article.source == .community, let date = article.date {
                return announcements.insert(article.title + String(Int(date.timeIntervalSince1970 / 86400))).inserted
            }
            return true
        }
    }

    private static func file(_ source: NewsSource) -> URL {
        URL.applicationSupportDirectory.appending(path: "ExploreHistory/\(source.rawValue).json")
    }

    @concurrent static func load(_ source: NewsSource) async -> NewsArchive {
        guard let data = try? Data(contentsOf: file(source)),
              let archive = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return archive
    }

    @concurrent func save(_ source: NewsSource) async throws {
        let url = Self.file(source)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    @concurrent func update(_ source: NewsSource, older: Bool) async throws -> Self {
        var result = self
        if !older {
            let latest = await source.fetch()
            guard !latest.isEmpty else { throw URLError(.cannotParseResponse) }
            result.merge(latest, older: false)
            if source == .pc, before != nil, checkedMonth.map({ !Self.calendar.isDateInToday($0) }) ?? true {
                // Refresh the current month without moving the historical cursor.
                var months = [Date()]
                if let last = checkedMonth, !Self.calendar.isDate(last, equalTo: Date(), toGranularity: .month),
                   let previous = Self.calendar.date(byAdding: .month, value: -1, to: Date()) {
                    months.append(previous)
                }
                for date in months {
                    var page = Self()
                    page.before = Int(date.timeIntervalSince1970)
                    if let updated = try? await page.update(.pc, older: true) {
                        result.merge(updated.stories, older: true)
                        result.checkedMonth = Date()
                    }
                }
            }
            if source == .community, before != nil, gameCursors == nil {
                try? await result.addCommunityPages()
            }
            return result
        }
        let address: String
        let month = before.map { Date(timeIntervalSince1970: Double($0)) } ?? Date()
        switch source {
        case .pc:
            let parts = Self.calendar.dateComponents([.year,.month], from: month)
            address = String(format: "https://www.pcgamer.com/archive/%04d/%02d/", parts.year!, parts.month!)
        case .community:
            try await result.addCommunityPages()
            return result
        case .steam:
            let app = 593110
            address = "https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/?appid=\(app)&count=50&feeds=steam_community_announcements&maxlength=600" + (before.map { "&enddate=\($0)" } ?? "")
        default: return result
        }
        let request = URLRequest(url: URL(string: address)!, timeoutInterval: 18)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 6_000_000 else {
            throw URLError(.badServerResponse)
        }
        try Task.checkCancellation()
        if source == .pc { try result.readMonth(data, month) }
        else { try result.readSteam(data, source) }
        return result
    }

    mutating func readSteam(_ data: Data, _ source: NewsSource) throws {
        struct Response: Decodable {
            struct Page: Decodable { let newsitems: [Item] }
            struct Item: Decodable { let gid, title, contents: String; let date: Int }
            let appnews: Page
        }
        let items = try JSONDecoder().decode(Response.self, from: data).appnews.newsitems
        guard let oldest = items.map(\.date).min(), oldest < (before ?? Int.max) else {
            exhausted = true
            return
        }
        let rows = items.compactMap { item -> GamingStory? in
            guard UInt64(item.gid) != nil,
                  let link = URL(string: "https://store.steampowered.com/news/externalpost/steam_community_announcements/" + item.gid) else { return nil }
            let text = item.contents.replacing(/\{STEAM_CLAN_LOC_IMAGE\}\/\S+/, with: "")
                .replacing(/<[^>]*>/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return GamingStory(source: source, title: item.title, summary: text, link: link,
                image: nil, date: Date(timeIntervalSince1970: Double(item.date)))
        }
        merge(rows, older: true)
        before = oldest - 1
    }

    mutating func readMonth(_ data: Data, _ month: Date) throws {
        let html = String(decoding: data, as: UTF8.self)
        let calendar = Self.calendar
        let start = calendar.dateInterval(of: .month, for: month)!.start
        var rows: [GamingStory] = []
        for day in html.components(separatedBy: "list-title date-heading\">").dropFirst() {
            guard let number = Int(day.prefix(while: { $0 != "<" }).split(separator: " ").last ?? ""),
                  (1...31).contains(number), let date = calendar.date(byAdding: .day, value: number - 1, to: start) else { continue }
            for match in day.matches(of: /<li class="day-article">\s*<a href="(https:\/\/www\.pcgamer\.com\/[^"]+)">([^<]+)<\/a>/) {
                guard let link = URL(string: String(match.1)) else { continue }
                let title = String(match.2).trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
                    .replacingOccurrences(of: "&quot;", with: "\"")
                rows.append(GamingStory(source: .pc, title: title, summary: "", link: link, image: nil, date: date))
            }
        }
        guard !rows.isEmpty else { throw URLError(.cannotParseResponse) }
        merge(rows, older: true)
        if before == nil { checkedMonth = Date() }
        before = Int(start.timeIntervalSince1970) - 1
    }
}
