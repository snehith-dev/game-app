import SwiftUI
import AuthenticationServices

struct ProfileView: View {
    @Environment(ProfileSession.self) private var session
    @Environment(\.webAuthenticationSession) private var browser
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let player = session.account {
                        PlayerProfileView(player: player, signOut: session.signOut)
                            .id(player.provider + "." + player.id)
                            .disabled(session.busy)
                    } else if !session.busy {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 86))
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        Text("Sign in").font(.largeTitle.bold()).padding(.bottom, 12)
                        #if SIGN_IN_WITH_APPLE
                        SignInWithAppleButton(.continue) { request in
                            session.message = nil
                            request.requestedScopes = [.email, .fullName]
                        } onCompletion: { session.apple($0) }
                        .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                        .frame(height: 52)
                        .clipShape(Capsule())
                        #endif
                        Button {
                            Task { await session.google(browser) }
                        } label: {
                            Text("Continue with Google").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.glass)
                        .disabled(!session.googleConfigured)
                        if !session.googleConfigured {
                            Text("Google sign-in isn’t configured yet.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if session.busy { ProgressView("Checking account…") }
                    if let message = session.message {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: session.account == nil ? 360 : 540)
                .padding(.horizontal, 20)
                .padding(.top, session.account == nil ? 72 : 12)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsView() } label: {
                        Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
                    }
                }
            }
            .onChange(of: phase) { _, next in
                if next == .active, session.account?.provider == "Apple" {
                    Task { await session.restore() }
                }
            }
        }
    }
}
