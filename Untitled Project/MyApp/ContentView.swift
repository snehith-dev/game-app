import SwiftUI
import UIKit

struct ContentView: View {
    @State private var session = ProfileSession()

    private struct AvatarSource: Equatable {
        let accountID: String
        let url: URL
    }
    @ObservedObject private var accent = AccentColorManager.shared
    @State private var profileHovered = false
    @State private var avatar: (source: AvatarSource, photo: UIImage, normal: UIImage, highlighted: UIImage)?
    private var avatarSource: AvatarSource? {
        guard let account = session.account, let picture = account.picture,
              let url = URL(string: picture), url.scheme == "https" else { return nil }
        return AvatarSource(accountID: account.id, url: url)
    }

    private enum Destination: Hashable { case home, explore, friends, profile, search }
    @State private var selected = Destination.home
    @State private var news = ExploreNews()
    @State private var searchNews = false

    private var selection: Binding<Destination> {
        Binding(get: { selected }, set: { tab in
            if tab != .search { searchNews = tab == .explore }
            selected = tab
        })
    }

    var body: some View {
        TabView(selection: selection) {
            Tab("Home", systemImage: "house", value: Destination.home) {
                HomeView()
            }

            Tab("Explore", systemImage: "safari", value: Destination.explore) {
                ExploreView()
            }

            Tab("Friends", systemImage: "person.2", value: Destination.friends) {
                FriendsView()
            }

            Tab(value: Destination.profile) {
                ProfileView()
            } label: {
                Label {
                    Text("Profile")
                } icon: {
                    if let avatar, avatar.source == avatarSource {
                        Image(uiImage: (profileHovered || selected == .profile) ? avatar.highlighted : avatar.normal)
                            .renderingMode(.original)
                    } else {
                        Image(systemName: "person.crop.circle")
                    }
                }
                .onHover { profileHovered = $0 }
            }

            Tab(value: Destination.search, role: .search) {
                TabSearchView(searchNews: searchNews)
            }
        }
        .tabViewSearchActivation(.searchTabSelection)
        .tabBarMinimizeBehavior(.onScrollDown)
        .environment(news)
        .environment(session)
        .onChange(of: accent.currentAccentColor) {
            if let current = avatar {
                avatar = (current.source, current.photo, current.normal, profileIcon(current.photo, ringColor: UIColor(accent.currentAccentColor)))
            }
        }
        .task(id: avatarSource) { await loadAvatar(avatarSource) }
        .task { if session.account == nil { await session.restore() } }
    }

    private func loadAvatar(_ source: AvatarSource?) async {
        avatar = nil
        guard let source,
              let (data, response) = try? await URLSession.shared.data(from: source.url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              !Task.isCancelled, source == avatarSource,
              let photo = UIImage(data: data), min(photo.size.width, photo.size.height) > 0 else { return }

        avatar = (source, photo, profileIcon(photo, ringColor: .white),
                  profileIcon(photo, ringColor: UIColor(accent.currentAccentColor)))
    }

    private func profileIcon(_ photo: UIImage, ringColor: UIColor) -> UIImage {
        // Tab bars use the image's intrinsic dimensions, so crop before supplying the label.
        let side: CGFloat = 25
        let scale = side / min(photo.size.width, photo.size.height)
        let size = CGSize(width: photo.size.width * scale, height: photo.size.height * scale)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let icon = UIGraphicsImageRenderer(size: bounds.size).image { _ in
            UIBezierPath(ovalIn: bounds).addClip()
            photo.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2,
                                  width: size.width, height: size.height))
            let width: CGFloat = 1.5
            let ring = UIBezierPath(ovalIn: bounds.insetBy(dx: width / 2, dy: width / 2))
            ring.lineWidth = width
            ringColor.setStroke()
            ring.stroke()
        }
        return icon.withRenderingMode(.alwaysOriginal)
    }
}

#Preview {
    ContentView()
}
