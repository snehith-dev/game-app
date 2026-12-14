import SwiftUI

struct NewsArticleView: View {
    let story: GamingStory
    let bookmarked: Bool
    let toggleSaved: () -> Void
    @AppStorage private var liked: Bool
    @ObservedObject private var accent = AccentColorManager.shared
    @State private var presented = false
    @State private var loading = true
    @State private var failed = false
    @State private var attempt = 0
    @State private var video: ArticleVideo?

    init(story: GamingStory, bookmarked: Bool, toggleSaved: @escaping () -> Void) {
        self.story = story
        self.bookmarked = bookmarked
        self.toggleSaved = toggleSaved
        _liked = AppStorage(wrappedValue: false, "explore.liked." + story.link.absoluteString)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                story.source.publisherLogo
                VStack(alignment: .leading, spacing: 3) {
                    Text(story.source.rawValue).font(.headline)
                    if let date = story.date {
                        Text(date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal).padding(.vertical, 10)
            Divider()
            ZStack(alignment: .topLeading) {
                Color(uiColor: .systemBackground)
                if presented {
                    ArticleReader(story: story, usePublisherPage: false, loading: $loading, failed: $failed, video: $video)
                        .id(attempt)
                        .opacity(loading || failed ? 0 : 1)
                        .allowsHitTesting(!loading && !failed)
                        .accessibilityHidden(loading || failed)
                }
                if loading {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(story.title).font(.title2.bold()).lineLimit(4)
                        if story.image != nil {
                            LoadingSkeleton(radius: 16).aspectRatio(16.0 / 9, contentMode: .fit)
                        }
                        ForEach(0..<3, id: \.self) { _ in
                            LoadingSkeleton(radius: 6).frame(height: 15)
                        }
                    }
                    .padding(18)
                }
                if failed {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(story.title).font(.title2.bold())
                            Text(story.summary)
                            Text("Couldn’t load the full article.").foregroundStyle(.secondary)
                            Button("Try again", action: reload).buttonStyle(.glass)
                            Link("Open in browser", destination: story.link)
                        }.padding()
                    }
                }
            }
        }
        .fullScreenCover(item: $video) { clip in
            NavigationStack {
                ArticleVideoPlayer(clip: clip)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { video = nil } label: {
                                Image(systemName: "chevron.backward")
                                    .foregroundStyle(accent.currentAccentColor)
                                    .accessibilityLabel("Back to article")
                            }
                        }
                    }
            }
            .preferredColorScheme(.dark)
        }
        .background {
            ArticlePresentationObserver { presented = true }
                .frame(width: 0, height: 0)
        }
        .tint(accent.currentAccentColor)
        .navigationTitle("Article")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Link("Open in browser", destination: story.link)
                    Button("Copy link") { UIPasteboard.general.url = story.link }
                } label: { Image(systemName: "ellipsis") }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                Button { liked.toggle() } label: {
                    Label(liked ? "Unlike" : "Like", systemImage: liked ? "heart.fill" : "heart")
                        .foregroundStyle(liked ? Color.pink : Color.primary)
                }
                Spacer()
                Button(action: toggleSaved) {
                    Label(bookmarked ? "Remove bookmark" : "Save", systemImage: bookmarked ? "bookmark.fill" : "bookmark")
                }
                Spacer()
                ShareLink(item: story.link)
            }
        }
    }

    private func reload() {
        failed = false
        loading = true
        attempt += 1
    }
}

// Wait for the native zoom to finish before creating WebKit, including with Reduce Motion.
private struct ArticlePresentationObserver: UIViewControllerRepresentable {
    let onPresented: () -> Void

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.callback = onPresented
        return observer
    }

    func updateUIViewController(_ controller: Observer, context: Context) {}

    final class Observer: UIViewController {
        var callback: (() -> Void)?
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            callback?()
            callback = nil
        }
    }
}
