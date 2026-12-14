import SwiftUI

struct ExploreView: View {
    var body: some View {
        NavigationStack {
            GamingNewsView(query: "")
                .navigationTitle("Explore")
        }
    }
}

struct TabSearchView: View {
    let searchNews: Bool
    @State private var query = ""
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Group {
                if searchNews {
                    GamingNewsView(query: term)
                } else if term.isEmpty {
                    ContentUnavailableView("Search games", systemImage: "gamecontroller",
                        description: Text("Find a title on Steam or the Epic Games Store."))
                } else {
                    GameMatches(query: term).id(term)
                }
            }
            .navigationTitle(searchNews ? "Explore" : "Search")
            .searchable(text: $query, prompt: searchNews ? "Search news" : "Search games")
            .onChange(of: searchNews) { query = "" }
            .autocorrectionDisabled()
        }
    }
}

private struct GameMatches: View {
    let query: String
    @State private var listings: [GameResult] = []
    @State private var pending = 2
    @State private var errors: [String] = []
    @State private var retry = 0
    @Namespace private var gameZoom
    @State private var selected: UnifiedGame?

    var body: some View {
        List {
            if listings.isEmpty && pending > 0 {
                ForEach(0..<5, id: \.self) { _ in
                    HStack {
                        LoadingSkeleton(radius: 9).frame(width: 96, height: 50)
                        LoadingSkeleton(radius: 6).frame(height: 16)
                    }
                }
            }
            ForEach(UnifiedGame.merge(listings, query: query)) { game in
                Button { selected = game } label: { row(game) }
                    .buttonStyle(.plain)
                    .matchedTransitionSource(id: game.id, in: gameZoom)
            }
            if !errors.isEmpty {
                Button("Retry " + errors.joined(separator: " and ")) { retry += 1 }
            }
        }
        .overlay {
            if pending == 0 && listings.isEmpty && errors.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .task(id: retry) {
            errors = []
            pending = 2
            guard (try? await Task.sleep(for: .milliseconds(350))) != nil else { return }
            await withTaskGroup(of: (Bool, [GameResult]?).self) { group in
                for epic in [false, true] {
                    group.addTask { (epic, try? await GameSearch.results(query, epic: epic)) }
                }
                for await (epic, hits) in group {
                    guard !Task.isCancelled else { return }
                    if let hits {
                        listings.removeAll { $0.epic == epic }
                        listings.append(contentsOf: hits)
                    } else {
                        errors.append(epic ? "Epic Games" : "Steam")
                    }
                    pending -= 1
                }
            }
        }
        .fullScreenCover(item: $selected) { game in
            GameInfoView(game: game)
                .navigationTransition(.zoom(sourceID: game.id, in: gameZoom))
        }
    }

    private func row(_ game: UnifiedGame) -> some View {
        HStack(spacing: 12) {
            Color.secondary.opacity(0.1)
                .frame(width: 96, height: 50)
                .overlay {
                    AsyncImage(url: game.image) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil || game.image == nil {
                            Image(systemName: "gamecontroller")
                        } else { LoadingSkeleton() }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title).font(.headline).foregroundStyle(.primary)
                Text(game.epic == nil ? "Steam" : game.steam == nil ? "Epic Games" : "Steam · Epic Games")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
