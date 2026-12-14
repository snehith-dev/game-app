import Foundation

// Official uploads that have already rotated out of the recent channel feed.
nonisolated enum IGNVideo {
    static let known: [String:String] = [
        "bioshock-remake-official-reveal-trailer-the-game-awards-2026": "z8f_vb_C72I",
        "gta-6-11-more-things-you-didnt-know-you-could-do": "PSkosCgMPTA",
        "injustice-3-official-reveal-trailer-the-game-awards-2026": "upEs-kMkWqA",
        "path-of-exile-2-official-10-launch-trailer": "k1BfQnATN5U",
        "power-rangers-battle-for-the-grid-super-edition-official-trailer": "Em453eibLuc",
        "the-lord-of-the-rings-legolas-official-reveal-trailer-the-game-awards-2026": "YyH8ehquUZM",
        "the-witcher-4-developers-reveal-secrets-behind-exciting-new-trailer": "a4ttoaMHZZ8",
        "the-witcher-4-official-story-trailer-the-game-awards-2026": "-98iY1V__Dk",
        "until-dawn-2-official-yoonas-nightmare-trailer-the-game-awards-2026": "9PJvCl-xmJ4",
    ]

    static func recent(_ data: Data) -> [String:String] {
        let parser = XMLParser(data: data)
        let delegate = Channel()
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { return [:] }
        return delegate.matches
    }

    private final class Channel: NSObject, XMLParserDelegate {
        var matches: [String:String] = [:]
        var field = ""
        var title = ""
        var id = ""
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String:String]) {
            if name == "entry" { title = ""; id = "" }
            field = name
        }
        func parser(_ parser: XMLParser, foundCharacters text: String) {
            if field == "title" { title += text }
            if field == "yt:videoId" { id += text }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            field = ""
            guard name == "entry", id.wholeMatch(of: /[a-zA-Z0-9_-]{11}/) != nil else { return }
            let key = title.lowercased().replacing(/['’.]/, with: "")
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
            matches[key] = id
        }
    }
}

actor IGNChannel {
    static let shared = IGNChannel()
    private var lastChecked = Date.distantPast
    // Remember matches after the channel's short recent-upload window rolls over.
    private let cacheKey = "news.ign.uploads"
    private var uploads: [String:String] = UserDefaults.standard.dictionary(forKey: "news.ign.uploads") as? [String:String] ?? [:]

    func videos() async -> [String:String] {
        if Date().timeIntervalSince(lastChecked) > 900 {
            let url = URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=UCKy1dAqELo0zrOtPkf0eTMw")!
            if let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 5)),
               (response as? HTTPURLResponse)?.statusCode == 200, !Task.isCancelled {
                uploads.merge(IGNVideo.recent(data)) { _, new in new }
                UserDefaults.standard.set(uploads, forKey: cacheKey)
                lastChecked = Date()
            }
        }
        return uploads
    }
}

extension IGNVideo {
    // Read only the publisher's declared video metadata. Never navigate the reader to this URL.
    static func publishedMedia(_ slug: String) async -> String? {
        guard slug.count <= 220, slug.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil,
              let url = URL(string: "https://www.ign.com/videos/" + slug) else { return nil }
        do {
            let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 8))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.host == "www.ign.com", http.url?.lastPathComponent == slug,
                  data.count <= 6_000_000 else { return nil }
            return media(in: String(decoding: data, as: UTF8.self))
        } catch { return nil }
    }

    static func media(in html: String) -> String? {
        func playable(_ string: String?) -> String? {
            guard let string, let url = URL(string: string.replacingOccurrences(of: "&amp;", with: "&")),
                  url.scheme == "https", let host = url.host, url.user == nil, url.password == nil else { return nil }
            if ["www.youtube.com","youtube.com","youtu.be","www.youtube-nocookie.com","player.vimeo.com"].contains(host) {
                return url.absoluteString
            }
            guard ["ign.com","ignimgs.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }),
                  ["mp4","m4v","m3u8","webm"].contains(url.pathExtension.lowercased()) else { return nil }
            return url.absoluteString
        }
        func find(_ value: Any) -> String? {
            if let array = value as? [Any] {
                for child in array { if let url = find(child) { return url } }
            }
            guard let dict = value as? [String:Any] else { return nil }
            if dict["@type"] as? String == "VideoObject" {
                return playable(dict["contentUrl"] as? String) ?? playable(dict["embedUrl"] as? String)
            }
            for key in ["@graph","mainEntity","video"] {
                if let child = dict[key], let url = find(child) { return url }
            }
            return nil
        }
        for match in html.matches(of: /(?is)<script[^>]*type=["']application\/ld\+json["'][^>]*>(.*?)<\/script>/) {
            if let json = try? JSONSerialization.jsonObject(with: Data(match.1.utf8)), let url = find(json) { return url }
        }
        for match in html.matches(of: /(?i)<meta\s[^>]*>/) {
            let tag = String(match.0)
            guard tag.contains(/(?i)property=["']og:video(?::secure_url|:url)?["']/),
                  let value = tag.firstMatch(of: /(?i)content=["']([^"']+)["']/) else { continue }
            if let url = playable(String(value.1)) { return url }
        }
        return nil
    }
}
