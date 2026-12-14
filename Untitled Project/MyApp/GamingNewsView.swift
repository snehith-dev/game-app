import SwiftUI

struct GamingNewsView: View {
    let query: String
    @Namespace private var articleZoom
    @State private var article: GamingStory?
    @Environment(ExploreNews.self) private var news
    @AppStorage("explore.savedStories") private var savedData = Data()
    private var saved: [GamingStory] {
        (try? JSONDecoder().decode([GamingStory].self, from: savedData)) ?? []
    }

    private func toggleSaved(_ story: GamingStory) {
        var items = saved
        if items.contains(where: { $0.id == story.id }) { items.removeAll { $0.id == story.id } }
        else {
            var preview = story
            preview.articleHTML = nil
            items.insert(preview, at: 0)
        }
        if let data = try? JSONEncoder().encode(items) { savedData = data }
    }

    private var stories: [GamingStory] {
        var seen = Set<URL>()
        let live = (news.selected.map { [$0] } ?? NewsSource.allCases)
            .flatMap { news.feeds[$0]?.stories ?? [] }
        return (news.savedOnly ? saved.filter { news.selected == nil || news.selected == $0.source } : live)
            .filter { story in
                seen.insert(story.link).inserted && (query.isEmpty ||
                    story.summary.localizedCaseInsensitiveContains(query) ||
                    story.title.localizedCaseInsensitiveContains(query) ||
                    story.source.rawValue.localizedCaseInsensitiveContains(query))
            }
            .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    var body: some View {
        @Bindable var news = news
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(news.savedOnly ? "Saved" : "Gaming news").font(.title3.bold())
                    Spacer()
                    Button { news.savedOnly.toggle() } label: {
                        Image(systemName: news.savedOnly ? "bookmark.fill" : "bookmark")
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(news.savedOnly ? "Show all news" : "Show saved articles")
                    Menu {
                        Picker("Source", selection: $news.selected) {
                            Text("All sources").tag(nil as NewsSource?)
                            ForEach(NewsSource.allCases, id: \.self) { source in
                                Text(source.rawValue).tag(Optional(source))
                            }
                        }
                    } label: {
                        Label(news.selected?.rawValue ?? "All sources", systemImage: "line.3.horizontal.decrease")
                            .font(.subheadline)
                    }
                    .buttonStyle(.glass)
                }
                if news.selected == .community {
                    Text("Game announcements and updates from Steam").font(.subheadline).foregroundStyle(.secondary)
                }
                if !news.savedOnly && !news.archives.isEmpty {
                    Button("Load older articles") { Task { await news.refresh(older: true) } }
                        .font(.subheadline).disabled(news.loading)
                }
                let failures = news.failed.filter { news.selected == nil || news.selected == $0 }
                if !news.savedOnly && !news.loading && !failures.isEmpty {
                    VStack(alignment: .leading) {
                        Text("Couldn’t refresh " + failures.map(\.rawValue).joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary)
                        Button("Retry") { Task { await news.refresh() } }
                    }
                }
                if news.saveError { Text("Unable to save news history on this device.").font(.footnote) }
                let results = stories
                if results.isEmpty {
                    if news.savedOnly {
                        ContentUnavailableView("No saved articles here", systemImage: "bookmark",
                            description: Text("Bookmark a story or change your filters."))
                    } else if news.loading || (news.failed.isEmpty && news.feeds.isEmpty) {
                        ForEach(0..<5, id: \.self) { _ in
                            HStack(alignment: .top, spacing: 10) {
                                LoadingSkeleton(radius: 22).frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 10) {
                                    LoadingSkeleton(radius: 6).frame(width: 150, height: 15)
                                    LoadingSkeleton(radius: 6).frame(height: 38)
                                    LoadingSkeleton(radius: 16).aspectRatio(1.65, contentMode: .fit)
                                }
                            }
                        }
                    } else if !news.feeds.isEmpty && failures.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                }
                let bookmarks = Set(saved.map(\.id))
                ForEach(results) { story in
                    GamingNewsCard(story: story, openArticle: {
                        article = news.feeds[story.source]?.stories.first { $0.id == story.id } ?? story
                    }, bookmarked: bookmarks.contains(story.id)) {
                        toggleSaved(story)
                    }
                    .matchedTransitionSource(id: story.id, in: articleZoom) { source in
                        source.clipShape(RoundedRectangle(cornerRadius: 22))
                    }
                    Divider().padding(.horizontal, -16)
                }
                if !news.savedOnly && !news.archives.isEmpty {
                    if !news.historyFailures.isEmpty {
                        Text("Couldn’t load older stories from " + news.historyFailures.map(\.rawValue).joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Load older articles") { Task { await news.refresh(older: true) } }
                        .buttonStyle(.glass).disabled(news.loading).frame(maxWidth: .infinity)
                }
                if news.loading && !results.isEmpty { ProgressView().frame(maxWidth: .infinity) }
            }
            .padding(.horizontal)
            .padding(.vertical, 12)
        }
        .fullScreenCover(item: $article) { story in
            NavigationStack {
                NewsArticleView(story: story, bookmarked: saved.contains { $0.id == story.id }) {
                    toggleSaved(story)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { article = nil } label: {
                            Image(systemName: "chevron.backward")
                                .foregroundStyle(.tint)
                                .accessibilityLabel("Back to Explore")
                        }
                    }
                }
            }
            .navigationTransition(.zoom(sourceID: story.id, in: articleZoom))
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await news.refresh() }
        .task { await Task { await news.refreshIfNeeded() }.value }
    }

}

@MainActor @Observable final class ExploreNews {
    var feeds: [NewsSource:NewsArchive] = [:]
    var restored = false
    var saveError = false
    var historyFailures: [NewsSource] = []
    var archives: [NewsSource] {
        [NewsSource.steam, .community, .pc].filter {
            (selected == nil || selected == $0) && ($0 == .community ? feeds[$0]?.canLoadCommunity != false : feeds[$0]?.exhausted != true)
        }
    }
    var selected: NewsSource?
    var loading = false
    var failed: [NewsSource] = []

    var savedOnly = false
    private var lastRefresh: Date?

    func refreshIfNeeded() async {
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 300 { return }
        await refresh()
    }

    func refresh(older: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        if !restored {
            for source in NewsSource.allCases {
                feeds[source] = await NewsArchive.load(source)
            }
            restored = true
        }
        failed = []
        historyFailures = []
        saveError = false
        let sources = older ? archives : NewsSource.allCases
        await load(sources, older: older)
        if !older && !Task.isCancelled {
            let initial = [NewsSource.steam, .community, .pc].filter {
                feeds[$0]?.before == nil && feeds[$0]?.exhausted != true
            }
            await load(initial, older: true)
            if failed.isEmpty { lastRefresh = Date() }
        }
    }

    private func load(_ sources: [NewsSource], older: Bool) async {
        await withTaskGroup(of: (NewsSource,NewsArchive?).self) { group in
            for source in sources {
                let archive = feeds[source] ?? NewsArchive()
                group.addTask { (source, try? await archive.update(source, older: older)) }
            }
            for await (source, archive) in group {
                guard !Task.isCancelled else { return }
                guard let archive else {
                    if older { historyFailures.append(source) } else { failed.append(source) }
                    continue
                }
                feeds[source] = archive
                do { try await archive.save(source) } catch { saveError = true }
            }
        }
    }
}
