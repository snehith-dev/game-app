import SwiftUI
import CryptoKit

nonisolated struct GameCredit: Identifiable, Sendable, Codable {
    let id: String
    let name: String
    let photo: URL?
    let job: String
    var roles: [String]
    var wikiTitle: String? = nil
    var subtitle: String { roles.joined(separator: ", ") }

    private struct ResultSet: Decodable {
        struct Field: Decodable { let value: String }
        struct Results: Decodable { let bindings: [[String: Field]] }
        let results: Results
    }

    static func fetch(title: String, steam: String?) async throws -> [Self] {
        let identity = (steam ?? "") + "|" + title
        let key = "credits-v2-" + SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        if let cached = await HomeCache.shared.read(key, as: [Self].self) { return cached }
        try Task.checkCancellation()
        let rows = try await resolve(title: title, steam: steam)
        try Task.checkCancellation()
        if !rows.isEmpty { await HomeCache.shared.save(rows, key: key) }
        return rows
    }

    private static func resolve(title: String, steam: String?) async throws -> [Self] {
        var primary: [Self] = []
        var failure: Error?
        do { primary = try await lookup(title: title, steam: steam) }
        catch { failure = error }
        if primary.count >= 5 { return primary }
        try Task.checkCancellation()
        let clean = title.replacingOccurrences(of: "[™®©]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var credits = primary
        func merge(_ extra: [Self]) {
            var seen = Set(credits.map { $0.name.lowercased() })
            for person in extra where seen.insert(person.name.lowercased()).inserted {
                credits.append(person)
            }
        }
        // Start the independent page lookup while resolving a missing store match.
        async let firstPage = article(clean)
        if primary.isEmpty, let steam, !steam.isEmpty {
            if let alternate = try? await lookup(title: clean, steam: nil) { merge(alternate) }
        }
        if credits.count >= 5 { return credits }
        do {
            for candidate in [clean, clean + " (video game)"] {
                try Task.checkCancellation()
                let result: Page?
                if candidate == clean { result = try await firstPage }
                else { result = try await article(candidate) }
                guard let page = result else { continue }
                let rows = page.text.matches(of: /(?s)<tr[^>]*>.*?<th[^>]*class="infobox-label"[^>]*>(.*?)<\/th>\s*<td[^>]*>(.*?)<\/td>/)
                guard rows.contains(where: { String($0.1).contains("Developer") }),
                      rows.contains(where: { String($0.1).contains("Platform") }) else { continue }
                if credits.isEmpty, let qid = page.properties.wikibase_item,
                   qid.wholeMatch(of: /Q[0-9]+/) != nil,
                   let linked = try? await lookup(title: clean, steam: nil, entity: qid) {
                    merge(linked)
                }
                for row in rows {
                    let job = plain(String(row.1)).replacingOccurrences(of: #"s$|\(s\)$"#, with: "", options: .regularExpression)
                    guard ["Director","Producer","Designer","Programmer","Artist","Writer","Composer","Starring"].contains(job) else { continue }
                    let cell = String(row.2)
                        .replacingOccurrences(of: #"(?is)<(style|sup)\b.*?</\1>"#, with: "", options: .regularExpression)
                        .replacingOccurrences(of: #"(?i)</li>|<br[^>]*>"#, with: "\n", options: .regularExpression)
                    for line in cell.components(separatedBy: .newlines) {
                        let name = plain(line)
                        guard !name.isEmpty, name.count < 75 else { continue }
                        let role = job == "Starring" ? "Actor" : job
                        let linked = line.firstMatch(of: #/href="/wiki/([^"#]+)"/#)
                        let page = linked.flatMap { String($0.1).removingPercentEncoding?.replacingOccurrences(of: "_", with: " ") }
                        merge([Self(id: "wiki-" + name, name: name, photo: nil, job: role, roles: [role], wikiTitle: page)])
                    }
                }
                break
            }
        } catch { failure = error }
        if credits.isEmpty, let failure { throw failure }
        return credits
    }

    private static func plain(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&quot;", with: "\"")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Page: Decodable {
        struct Properties: Decodable { let wikibase_item: String? }
        let text: String
        let properties: Properties
    }

    private static func article(_ title: String) async throws -> Page? {
        struct Response: Decodable {
            struct Issue: Decodable { let code: String }
            let parse: Page?
            let error: Issue?
        }
        var parts = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        parts.queryItems = [URLQueryItem(name: "action", value: "parse"), .init(name: "page", value: title),
            .init(name: "redirects", value: "1"), .init(name: "prop", value: "text|properties"),
            .init(name: "section", value: "0"), .init(name: "format", value: "json"), .init(name: "formatversion", value: "2")]
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
        request.setValue("GameSync/1.0 (iOS game credits reader)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let result = try JSONDecoder().decode(Response.self, from: data)
        if let issue = result.error, issue.code != "missingtitle" { throw URLError(.cannotParseResponse) }
        return result.parse
    }

    private static func lookup(title: String, steam: String?, entity: String? = nil) async throws -> [Self] {
        let match: String
        if let entity { match = "VALUES ?game { wd:\(entity) }" }
        else if let steam, let number = UInt64(steam), number > 0 {
            match = "?game wdt:P1733 \"\(number)\"."
        } else {
            let clean = title.replacingOccurrences(of: "[™®©]", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let literal = String(decoding: try JSONEncoder().encode(clean), as: UTF8.self)
            match = "?game rdfs:label \(literal)@en; wdt:P31 wd:Q7889."
        }
        let query = """
SELECT DISTINCT ?game ?person ?name ?job ?character ?role ?photo WHERE {
  \(match)
  VALUES (?property ?value ?job) {
    (p:P725 ps:P725 "Voice actor") (p:P161 ps:P161 "Actor")
    (p:P57 ps:P57 "Director") (p:P86 ps:P86 "Composer")
    (p:P170 ps:P170 "Creator") (p:P58 ps:P58 "Writer")
    (p:P287 ps:P287 "Designer") (p:P162 ps:P162 "Producer")
  }
  ?game ?property ?statement.
  ?statement ?value ?person.
  ?person rdfs:label ?name. FILTER(lang(?name)="en")
  OPTIONAL { ?person wdt:P18 ?photo }
  OPTIONAL { ?statement pq:P453/rdfs:label ?character. FILTER(lang(?character)="en") }
  OPTIONAL { ?statement pq:P4633 ?role }
} LIMIT 500
"""
        var parts = URLComponents(string: "https://query.wikidata.org/sparql")!
        parts.queryItems = [.init(name: "format", value: "json"), .init(name: "query", value: query)]
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
        request.setValue("GameSync/1.0 (iOS game credits reader)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let rows = try JSONDecoder().decode(ResultSet.self, from: data).results.bindings
        guard Set(rows.compactMap { $0["game"]?.value }).count == 1 else { return [] }
        var people = [String: Self]()
        for row in rows {
            guard let id = row["person"]?.value, let name = row["name"]?.value,
                  let job = row["job"]?.value else { continue }
            let role = row["character"]?.value ?? row["role"]?.value ?? job
            var photo: URL?
            if let raw = row["photo"]?.value, var image = URLComponents(string: raw),
               image.host == "commons.wikimedia.org" {
                image.scheme = "https"
                image.query = "width=330"
                photo = image.url
            }
            var person = people[id] ?? Self(id: id, name: name, photo: photo, job: job, roles: [])
            if !person.roles.contains(role) { person.roles.append(role) }
            people[id] = person
        }
        func priority(_ person: Self) -> Int {
            (["Voice actor","Actor"].contains(person.job) ? 0 : 2) + (person.photo == nil ? 1 : 0)
        }
        return people.values.sorted { (priority($0), $0.name) < (priority($1), $1.name) }
    }
}

@MainActor @Observable
final class GameCastLoader {
    private(set) var people = [GameCredit]()
    private(set) var loading = true
    private(set) var failed = false

    func load(_ game: UnifiedGame) async {
        loading = true
        failed = false
        do {
            let rows = try await GameCredit.fetch(title: game.title, steam: game.steam?.id)
            guard !Task.isCancelled else { return }
            people = rows
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }
}

struct GameCast: View {
    let loader: GameCastLoader
    let retry: () -> Void
    private var people: [GameCredit] { loader.people }
    @State private var selected: GameCredit?
    @State private var listed: GameCredit?
    @Namespace private var memberZoom
    @State private var showingAll = false
    @ScaledMetric private var diameter: CGFloat = 96

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if loader.loading {
                Text("Cast & Crew").font(.title2.bold()).padding(.horizontal, 20)
                    .accessibilityValue("Loading credits")
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(0..<12, id: \.self) { _ in
                            VStack(spacing: 8) {
                                LoadingSkeleton()
                                    .frame(width: diameter, height: diameter)
                                    .clipShape(Circle())
                                    .padding(.bottom, 3)
                                LoadingSkeleton(radius: 5)
                                    .frame(width: diameter * 0.9, height: diameter * 0.15)
                                LoadingSkeleton(radius: 5)
                                    .frame(width: diameter * 0.65, height: diameter * 0.13)
                            }
                            .frame(width: diameter + 6)
                        }
                    }
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .scrollIndicators(.hidden)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            } else if loader.failed {
                Button("Retry loading cast & crew", action: retry).padding(.horizontal, 20)
            } else if people.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Cast & Crew").font(.title2.bold())
                    Text("No public credits found for this game.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }.padding(.horizontal, 20)
            } else {
                Button { showingAll = true } label: {
                    HStack(spacing: 5) {
                        Text("Cast & Crew").font(.title2.bold())
                        Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain).padding(.horizontal, 20)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(people) { person in
                            Button { selected = person } label: {
                                VStack(spacing: 4) {
                                    portrait(person, size: diameter).padding(.bottom, 5)
                                    Text(person.name).font(.subheadline).lineLimit(2)
                                    Text(person.subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                }
                                .frame(width: diameter + 6).multilineTextAlignment(.center)
                                .accessibilityElement(children: .combine)
                            }
                            .buttonStyle(.plain)
                            .matchedTransitionSource(id: person.id, in: memberZoom)
                        }
                    }
                }
                .scrollIndicators(.hidden).contentMargins(.horizontal, 20, for: .scrollContent)
            }
        }
        .sheet(item: $selected) { person in
            CastMemberView(person: person)
                .navigationTransition(.zoom(sourceID: person.id, in: memberZoom))
        }
        .sheet(isPresented: $showingAll) {
            NavigationStack {
                List(people) { person in
                    Button { listed = person } label: {
                        HStack(spacing: 14) {
                            portrait(person, size: 58)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(person.name).font(.headline)
                                Text(person.subtitle).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .sheet(item: $listed) { CastMemberView(person: $0) }
                .navigationTitle("Cast & Crew")
                .toolbar { Button("Done") { showingAll = false } }
            }
        }
    }

    private func portrait(_ person: GameCredit, size: CGFloat) -> some View {
        Color.secondary.opacity(0.18).frame(width: size, height: size)
            .overlay {
                AsyncImage(url: person.photo) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if case .empty = phase, person.photo != nil {
                        LoadingSkeleton()
                    } else {
                        Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(.secondary)
                    }
                }
            }
            .clipShape(Circle()).accessibilityHidden(true)
    }
}
