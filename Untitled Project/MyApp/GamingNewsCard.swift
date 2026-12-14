import SwiftUI
import UIKit

extension NewsSource {
    var publisherLogo: some View {
        ZStack {
            switch self {
            case .ign:
                Color.white
                // The square symbol is at the leading edge of IGN’s RSS wordmark.
                Image("NewsIGN").resizable().scaledToFill()
                    .frame(width: 32, height: 32, alignment: .leading).clipped()
                    .environment(\.layoutDirection, .leftToRight)
            case .gamespot:
                Image("NewsGameSpot").resizable().scaledToFit()
            case .pc:
                Color.red
                Image("NewsPCGamer").resizable().scaledToFit().padding(4)
            case .steam, .community:
                Image("NewsSteam").resizable().scaledToFit()
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct GamingNewsCard: View {
    let story: GamingStory
    let openArticle: () -> Void
    let bookmarked: Bool
    let toggleSaved: () -> Void
    @State private var expanded = false
    @State private var copied = false
    @AppStorage private var liked: Bool

    init(story: GamingStory, openArticle: @escaping () -> Void, bookmarked: Bool, toggleSaved: @escaping () -> Void) {
        self.story = story
        self.openArticle = openArticle
        self.bookmarked = bookmarked
        self.toggleSaved = toggleSaved
        _liked = AppStorage(wrappedValue: false, "explore.liked." + story.link.absoluteString)
    }

    private var timestamp: String {
        guard let date = story.date else { return "" }
        let seconds = max(0, Int(-date.timeIntervalSinceNow))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86400: return "\(seconds / 3600)h"
        case ..<604800: return "\(seconds / 86400)d"
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: openArticle) { story.source.publisherLogo }
                .buttonStyle(.plain).accessibilityLabel("Read article")
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    HStack(spacing: 5) {
                        Text(story.source.rawValue).font(.subheadline.bold()).layoutPriority(1)
                        Text(story.link.host()?.replacingOccurrences(of: "www.", with: "") ?? "")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if story.date != nil {
                            Text("· " + timestamp).font(.caption).foregroundStyle(.secondary).fixedSize()
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle()).onTapGesture(perform: openArticle)
                    Menu {
                        Button("Read article", action: openArticle)
                        Link("Open in browser", destination: story.link)
                        Button(bookmarked ? "Remove bookmark" : "Bookmark", action: toggleSaved)
                        Button("Copy link") { copyLink() }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 30, height: 24)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Article options")
                }
                Button(action: openArticle) {
                    Text(story.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                if !story.summary.isEmpty {
                    let long = story.summary.count > 155
                    Text(long && !expanded ? String(story.summary.prefix(155)) + "…" : story.summary)
                        .font(.subheadline).lineSpacing(2).foregroundStyle(.primary.opacity(0.86))
                        .padding(.top, 3)
                        .contentShape(Rectangle()).onTapGesture(perform: openArticle)
                    if long {
                        Button(expanded ? "Show less" : "Show more") { expanded.toggle() }
                            .font(.subheadline)
                    }
                }
                if let url = story.image {
                    Button(action: openArticle) {
                        AsyncImage(url: url) { phase in
                            if phase.error == nil {
                                Color.secondary.opacity(0.09).aspectRatio(1.65, contentMode: .fit)
                                    .overlay {
                                        if let image = phase.image { image.resizable().scaledToFill() }
                                        else { LoadingSkeleton(radius: 16) }
                                    }
                                    .clipShape(.rect(cornerRadius: 16))
                                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.22)) }
                            }
                        }
                    }
                    .accessibilityLabel("Read article")
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
                actions
            }
        }
    }

    private func copyLink() {
        UIPasteboard.general.url = story.link
        copied = true
    }

    private var actions: some View {
        HStack(spacing: 0) {
            Button(action: openArticle) { Label("Open article", systemImage: "doc.text") }
            Spacer()
            Button { liked.toggle() } label: {
                Label(liked ? "Unlike" : "Like", systemImage: liked ? "heart.fill" : "heart")
                    .foregroundStyle(liked ? Color.pink : Color.secondary)
            }
            Spacer()
            Button { copyLink() } label: { Label("Copy link", systemImage: copied ? "checkmark" : "link") }
            Spacer()
            Button(action: toggleSaved) {
                Label(bookmarked ? "Remove bookmark" : "Save", systemImage: bookmarked ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(bookmarked ? Color.accentColor : Color.secondary)
            }
            Spacer()
            ShareLink(item: story.link)
        }
        .task(id: copied) {
            if copied {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
        .labelStyle(.iconOnly)
        .font(.body)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .frame(minHeight: 34)
    }
}
