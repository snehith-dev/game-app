import SwiftUI

struct PlayerProfileView: View {
    let player: PlayerAccount
    let signOut: () -> Void
    @ObservedObject private var accent = AccentColorManager.shared
    @AppStorage private var nickname: String
    @AppStorage private var bio: String
    @AppStorage private var favorite: String
    @State private var editing = false
    @State private var confirming = false

    init(player: PlayerAccount, signOut: @escaping () -> Void) {
        self.player = player
        self.signOut = signOut
        let key = "player.\(player.provider).\(player.id)."
        _nickname = AppStorage(wrappedValue: "", key + "nickname")
        _bio = AppStorage(wrappedValue: "", key + "bio")
        _favorite = AppStorage(wrappedValue: "", key + "favorite")
    }

    private var displayName: String {
        if !nickname.isEmpty { return nickname }
        let name = player.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "Player" : name
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(.background)
            Text(String(displayName.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap(\.first)).uppercased())
                .font(.largeTitle.bold()).foregroundStyle(.tint)
            if let picture = player.picture, let url = URL(string: picture), url.scheme == "https" {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
        }
        .frame(width: 108, height: 108)
        .clipShape(Circle())
        .overlay(Circle().stroke(.background, lineWidth: 4))
        .accessibilityHidden(true)
    }

    var body: some View {
        VStack(spacing: 16) {
            let color = accent.currentAccentColor
            RoundedRectangle(cornerRadius: 30)
                .fill(LinearGradient(colors: [color.opacity(0.28), color, color.opacity(0.52)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(height: 136)
                .overlay(alignment: .trailing) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 120)).rotationEffect(.degrees(-18))
                        .foregroundStyle(.white.opacity(0.22)).offset(x: 24, y: -14)
                        .accessibilityHidden(true)
                }
                .clipShape(RoundedRectangle(cornerRadius: 30))
                .overlay(alignment: .bottom) { avatar.offset(y: 38) }
                .padding(.bottom, 38)
            Text(displayName).font(.largeTitle.bold())
            if !bio.isEmpty { Text(bio).foregroundStyle(.secondary) }
            Button { editing = true } label: {
                Label("Edit Profile", systemImage: "pencil")
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            VStack(alignment: .leading, spacing: 16) {
                detail("Favorite game", favorite.isEmpty ? "Not set" : favorite, icon: "star.fill")
                Divider()
                detail("Signed in with " + player.provider, player.email ?? displayName, icon: "person.crop.circle")
                    .privacySensitive()
            }
            .multilineTextAlignment(.leading)
            .padding(20)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))
            Button("Sign Out", role: .destructive) { confirming = true }
                .padding(.vertical, 12)
                .confirmationDialog("Sign out on this device?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Sign Out", role: .destructive, action: signOut)
                }
        }
        .sheet(isPresented: $editing) {
            ProfileEditor(name: displayName, bio: bio, favorite: favorite) { name, about, game in
                nickname = name
                bio = about
                favorite = game
            }
        }
    }

    private func detail(_ title: String, _ value: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline).foregroundStyle(.secondary)
                Text(value).font(.headline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProfileEditor: View {
    @State var name: String
    @State var bio: String
    @State var favorite: String
    let save: (String, String, String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Display name") {
                    TextField("Player name", text: $name)
                }
                Section("Bio") {
                    TextField("Tell us about yourself", text: $bio, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section {
                    TextField("Game title", text: $favorite)
                } header: {
                    Text("Favorite game")
                } footer: {
                    Text("Changes are saved for this account on this device.")
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(trimmed, bio.trimmingCharacters(in: .whitespacesAndNewlines),
                             favorite.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
        }
    }
}
