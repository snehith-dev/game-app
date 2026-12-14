import SwiftUI

nonisolated struct MemberDetails: Codable, Sendable {
    struct Work: Codable, Sendable, Identifiable {
        let id: String
        let title: String
        let role: String
        let page: String?
        var image: URL?
        let steamID: String?
        let isGame: Bool
    }
    var incomplete = false
    var birthday: String?
    var age: Int?
    var gender: String?
    var birthplace: String?
    var biography: String?
    var source: URL?
    var portrait: URL?
    var works = [Work]()

    private typealias Row = [String: Field]
    private struct Field: Decodable { let value: String }
    private struct Response: Decodable {
        struct Results: Decodable { let bindings: [Row] }
        let results: Results
    }
    private struct Wiki: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                struct Image: Decodable { let source: URL }
                struct Properties: Decodable { let wikibase_item: String? }
                let title: String
                let thumbnail: Image?
                let extract: String?
                let pageprops: Properties?
            }
            let pages: [Page]
        }
        let query: Query
    }

    private static func request<T: Decodable>(_ base: String, _ params: [String:String]) async throws -> T {
        guard var parts = URLComponents(string: base) else { throw URLError(.badURL) }
        parts.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 18)
        request.setValue("GameSync/1.0 (iOS game credits reader)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func rows(_ query: String) async throws -> [Row] {
        let data: Response = try await request("https://query.wikidata.org/sparql", ["format":"json", "query":query])
        return data.results.bindings
    }

    private static func pages(_ titles: [String], bio: Bool) async throws -> [Wiki.Query.Page] {
        var params = ["format":"json","formatversion":"2","action":"query","titles":titles.joined(separator:"|"),
                      "prop":"pageimages|pageprops","piprop":"thumbnail","pithumbsize":bio ? "960":"360","pilimit":"30","pilicense":"any"]
        if bio {
            params["prop"] = "extracts|pageimages|pageprops"
            params["exintro"] = "1"
            params["explaintext"] = "1"
            params["redirects"] = "1"
        }
        let data: Wiki = try await request("https://en.wikipedia.org/w/api.php", params)
        return data.query.pages
    }

    private static func title(_ link: String?) -> String? {
        guard let link, link.hasPrefix("https://en.wikipedia.org/wiki/") else { return nil }
        return String(link.dropFirst("https://en.wikipedia.org/wiki/".count)).removingPercentEncoding?.replacingOccurrences(of: "_", with: " ")
    }

    static func load(_ person: GameCredit) async throws -> MemberDetails {
        var id = person.id.components(separatedBy: "/").last ?? ""
        if person.id.hasPrefix("wiki-"), let page = person.wikiTitle {
            id = try await pages([page], bio: true).first?.pageprops?.wikibase_item ?? ""
        }
        guard id.wholeMatch(of: /Q[0-9]+/) != nil else { return Self() }
        let key = "person-v2-" + id
        if let cached = await HomeCache.shared.read(key, as: Self.self) { return cached }
        let personID = id
        async let other = credits(personID)
        let facts = try await rows("""
        SELECT ?birth ?precision ?death ?gender ?place ?article WHERE {
          wd:\(id) wdt:P31 wd:Q5.
          OPTIONAL { wd:\(id) p:P569/psv:P569 ?time. ?time wikibase:timeValue ?birth; wikibase:timePrecision ?precision }
          OPTIONAL { wd:\(id) wdt:P570 ?death }
          OPTIONAL { wd:\(id) wdt:P21/rdfs:label ?gender. FILTER(lang(?gender)="en") }
          OPTIONAL { wd:\(id) wdt:P19/rdfs:label ?place. FILTER(lang(?place)="en") }
          OPTIONAL { ?article schema:about wd:\(id); schema:isPartOf <https://en.wikipedia.org/> }
        } LIMIT 1
        """)
        guard let row = facts.first else { return Self() }
        var result = Self()
        result.gender = row["gender"]?.value.capitalized
        result.birthplace = row["place"]?.value
        if let raw = row["birth"]?.value {
            let formatter = ISO8601DateFormatter()
            if row["precision"]?.value == "11", let date = formatter.date(from: raw) {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(secondsFromGMT: 0)!
                var style = Date.FormatStyle(date: .long, time: .omitted)
                style.timeZone = calendar.timeZone
                result.birthday = date.formatted(style)
                if row["death"] == nil { result.age = calendar.dateComponents([.year], from: date, to: Date()).year }
            } else if (Int(row["precision"]?.value ?? "") ?? 0) >= 9 {
                result.birthday = String(raw.prefix(4))
            }
        }
        if let article = row["article"]?.value, let page = title(article) {
            let wiki = try? await pages([page], bio: true).first
            if wiki == nil { result.incomplete = true }
            if wiki?.pageprops?.wikibase_item == id {
                result.biography = wiki?.extract
                result.portrait = wiki?.thumbnail?.source
                result.source = URL(string: article)
            }
        }
        do { result.works = try await other }
        catch { result.incomplete = true }
        try Task.checkCancellation()
        if !result.incomplete { await HomeCache.shared.save(result, key: key) }
        return result
    }

    private static func credits(_ id: String) async throws -> [Work] {
        let matches = try await rows("""
        SELECT DISTINCT ?work ?name ?job ?role ?character ?article ?steam ?rank ?isGame WHERE {
          VALUES (?prop ?val ?job) {
            (p:P725 ps:P725 "Voice actor") (p:P161 ps:P161 "Actor")
            (p:P57 ps:P57 "Director") (p:P86 ps:P86 "Composer")
            (p:P58 ps:P58 "Writer") (p:P287 ps:P287 "Designer")
            (p:P162 ps:P162 "Producer") (p:P170 ps:P170 "Creator")
          }
          ?statement ?val wd:\(id). ?work ?prop ?statement; rdfs:label ?name; wikibase:sitelinks ?rank.
          FILTER(lang(?name)="en")
          OPTIONAL { ?statement pq:P453/rdfs:label ?character. FILTER(lang(?character)="en") }
          OPTIONAL { ?statement pq:P4633 ?role }
          OPTIONAL { ?work wdt:P1733 ?steam }
          BIND(EXISTS { ?work wdt:P31/wdt:P279? wd:Q7889 } AS ?isGame)
          OPTIONAL { ?article schema:about ?work; schema:isPartOf <https://en.wikipedia.org/> }
        } ORDER BY DESC(BOUND(?steam)) DESC(?rank) LIMIT 50
        """)
        var seen = Set<String>()
        var works = [Work]()
        for row in matches {
            guard let key = row["work"]?.value, let name = row["name"]?.value, seen.insert(key).inserted else { continue }
            let role = row["character"]?.value ?? row["role"]?.value ?? row["job"]?.value ?? ""
            let steam = row["steam"].flatMap { UInt64($0.value) }
            let cover = steam.flatMap {
                URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\($0)/library_600x900.jpg")
            }
            works.append(Work(id: key, title: name, role: role, page: title(row["article"]?.value), image: cover,
                              steamID: steam.map { String($0) }, isGame: steam != nil || row["isGame"]?.value == "true"))
            if works.count == 24 { break }
        }
        let titles = works.filter { $0.image == nil }.compactMap(\.page)
        if !titles.isEmpty, let covers = try? await pages(titles, bio: false) {
            for i in works.indices where works[i].image == nil {
                works[i].image = covers.first { $0.title == works[i].page }?.thumbnail?.source
            }
        }
        return works
    }
}

struct CastMemberView: View {
    let person: GameCredit
    @Environment(\.dismiss) private var dismiss
    @State private var details: MemberDetails?
    @State private var failed = false
    @State private var attempt = 0
    @State private var selectedGame: MemberDetails.Work?
    @Namespace private var gameZoom

    var body: some View {
        GeometryReader { screen in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    GeometryReader { header in
                        let pull = max(0, header.frame(in: .named("castScroll")).minY)
                        hero
                            .frame(width: header.size.width, height: header.size.height)
                            .scaleEffect(1 + pull / max(header.size.height, 1), anchor: .bottom)
                            .frame(width: header.size.width, height: header.size.height + pull, alignment: .bottom)
                            .clipped()
                            .offset(y: -pull)
                    }
                    .frame(height: min(screen.size.width, screen.size.height * 0.52))
                    VStack(alignment: .leading, spacing: 12) {
                        Text(person.name).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        Text("Personal Info").font(.title2.bold()).padding(.top, 10)
                        fact("Known For", ["Actor", "Voice actor"].contains(person.job) ? "Acting" : person.job)
                        fact("Role", person.subtitle == person.job ? nil : person.subtitle)
                        if let details {
                            fact("Gender", details.gender)
                            fact("Birthday", details.birthday)
                            if let age = details.age { fact("Age", "\(age) years") }
                            fact("Place of Birth", details.birthplace)
                            if let bio = details.biography, !bio.isEmpty {
                                Text("Biography").font(.title2.bold()).padding(.top, 10)
                                Text(bio).lineSpacing(4).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                                if let source = details.source {
                                    Link("Wikipedia contributors · CC BY-SA", destination: source).font(.footnote)
                                }
                            }
                            if details.incomplete {
                                Button("Retry missing details") { attempt += 1 }.buttonStyle(.glass)
                            } else if details.biography == nil && details.works.isEmpty && details.birthday == nil {
                                Text("No further profile details available.").foregroundStyle(.secondary)
                            }
                        } else if failed {
                            Button("Retry loading profile") { attempt += 1 }.buttonStyle(.glass)
                        } else {
                            ForEach(0..<4, id: \.self) { _ in LoadingSkeleton(radius: 5).frame(height: 16) }
                        }
                        if let file = person.photo?.lastPathComponent, !file.isEmpty {
                            Link("Photo credits", destination: URL(string: "https://commons.wikimedia.org/wiki/")!
                                .appendingPathComponent("File:" + file)).font(.footnote)
                        }
                    }.padding(.horizontal, 18)
                    if let works = details?.works, !works.isEmpty {
                        Text("Known For").font(.title2.bold()).padding(.horizontal, 18)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(works) { work in
                                    if work.isGame {
                                        Button { selectedGame = work } label: { workCard(work) }
                                            .buttonStyle(.plain)
                                            .accessibilityHint("Opens game details")
                                            .matchedTransitionSource(id: work.id, in: gameZoom) {
                                                $0.clipShape(RoundedRectangle(cornerRadius: 12))
                                            }
                                    } else {
                                        workCard(work)
                                    }
                                }
                            }
                        }.contentMargins(.horizontal, 18, for: .scrollContent).scrollIndicators(.hidden)
                    }
                }.padding(.bottom, 32)
            }
            .coordinateSpace(name: "castScroll")
            .scrollBounceBehavior(.always, axes: .vertical)
        }
        .ignoresSafeArea(edges: .top)
        .presentationDragIndicator(.hidden)
        .presentationContentInteraction(.scrolls)
        .fullScreenCover(item: $selectedGame) { work in
            let steam = work.steamID.map { GameResult(id: $0, title: work.title, image: work.image, epic: false) }
            let game = UnifiedGame(id: UnifiedGame.key(work.title), title: work.title, steam: steam, epic: nil)
            GameInfoView(game: game)
                .navigationTransition(.zoom(sourceID: work.id, in: gameZoom))
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topLeading) { GlassBackButton { dismiss() }.padding(16) }
        .preferredColorScheme(.dark)
        .swipeBack { dismiss() }
        .task(id: attempt) {
            failed = false
            do {
                let profile = try await MemberDetails.load(person)
                if !Task.isCancelled { details = profile }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }

    private func workCard(_ work: MemberDetails.Work) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.secondary.opacity(0.14).frame(width: 125, height: 184)
                .overlay {
                    AsyncImage(url: work.image) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if case .empty = phase, work.image != nil {
                            LoadingSkeleton()
                        } else {
                            Text(work.title).font(.headline).multilineTextAlignment(.center).padding(8)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(work.title).font(.subheadline.weight(.medium)).lineLimit(2)
            Text(work.role).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }.frame(width: 125, alignment: .leading)
    }

    private var hero: some View {
        let large = person.photo.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "width=330", with: "width=960")) }
        return Color.secondary.opacity(0.15)
            .overlay {
                AsyncImage(url: large ?? details?.portrait) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else if let small = person.photo {
                        AsyncImage(url: small) { preview in
                            if let image = preview.image { image.resizable().scaledToFill() }
                            else if case .failure = preview { Image(systemName: "person.fill").font(.largeTitle) }
                            else { LoadingSkeleton() }
                        }
                    } else if details == nil && !failed {
                        LoadingSkeleton()
                    } else {
                        Image(systemName: "person.fill").font(.system(size: 92)).foregroundStyle(.secondary)
                    }
                }
            }.clipped()
            .overlay(LinearGradient(colors: [.clear, .clear, .black], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }

    @ViewBuilder private func fact(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                Text(title).foregroundStyle(.secondary).frame(width: 110, alignment: .leading)
                Text(value)
            }.font(.subheadline)
        }
    }
}
