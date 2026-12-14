import SwiftUI

struct SteamGameCard: View {
    let game: SteamGame
    let openInfo: () -> Void
    @State private var useFallback = false

    var body: some View {
        Button(action: openInfo) {
            VStack(alignment: .leading, spacing: 10) {
                Color.secondary.opacity(0.12)
                    .aspectRatio(460.0 / 215, contentMode: .fit)
                    .overlay {
                        AsyncImage(url: useFallback ? game.fallback : game.artwork ?? game.fallback) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            case .failure:
                                Label(game.name, systemImage: "gamecontroller.fill")
                                    .font(.headline)
                                    .foregroundStyle(.secondary)
                                    .onAppear { useFallback = true }
                            default:
                                LoadingSkeleton()
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(game.name)
        .accessibilityHint("Opens game details")
    }
}
