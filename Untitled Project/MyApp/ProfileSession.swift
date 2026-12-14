import SwiftUI
import AuthenticationServices
import CryptoKit
import Observation
import Foundation

// Public iOS client ID for the gamesync bundle. Never put a client secret here.
private let googleClientID = "997356994434-slrcngp2tjopmu01fedatufovtgj78ni.apps.googleusercontent.com"

struct PlayerAccount: Codable {
    let provider: String
    let id: String
    let name: String?
    let email: String?
    var refreshToken: String? = nil
    var picture: String? = nil
}

@Observable final class ProfileSession {
    private(set) var account: PlayerAccount?
    var busy = false
    var message: String?
    var googleConfigured: Bool { googleClientID.hasSuffix(".apps.googleusercontent.com") }

    private func save(_ player: PlayerAccount) throws {
        try ProfileStore().save(JSONEncoder().encode(player))
        account = player
    }

    func signOut() {
        do {
            try ProfileStore().clear()
            account = nil
            message = nil
        } catch { message = error.localizedDescription }
    }

    func restore() async {
        ProfileStore().removeLegacyConnections()
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            guard let data = try ProfileStore().load() else { return }
            let saved = try JSONDecoder().decode(PlayerAccount.self, from: data)
            if saved.provider == "Apple" {
                let state = try await ASAuthorizationAppleIDProvider().credentialState(forUserID: saved.id)
                guard state == .authorized else { signOut(); return }
                account = saved
            } else if googleConfigured, let refresh = saved.refreshToken {
                let tokens = try await token(["grant_type":"refresh_token", "refresh_token":refresh])
                let player = try await googlePlayer(tokens, fallback: refresh)
                guard player.id == saved.id else { signOut(); return }
                try save(player)
            } else { signOut() }
        } catch LoginError.expired { signOut() }
        catch {
            account = nil
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    func apple(_ result: Result<ASAuthorization, Error>) {
        busy = false
        do {
            guard let credential = try result.get().credential as? ASAuthorizationAppleIDCredential
            else { throw LoginError.invalid }
            let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) }
            try save(PlayerAccount(provider: "Apple", id: credential.user,
                                   name: name, email: credential.email))
            message = nil
        } catch let error as ASAuthorizationError where error.code == .canceled { }
        catch { message = error.localizedDescription }
    }

    func google(_ browser: WebAuthenticationSession) async {
        guard googleConfigured, !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        let scheme = googleClientID.split(separator: ".").reversed().joined(separator: ".")
        let redirect = scheme + ":/oauthredirect"
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = ["client_id":googleClientID, "redirect_uri":redirect,
                          "response_type":"code", "scope":"openid email profile",
                          "state":state, "code_challenge":challenge, "code_challenge_method":"S256",
                          "prompt":"select_account consent"].map { URLQueryItem(name: $0.key, value: $0.value) }
        do {
            let callback = try await browser.authenticate(using: url.url!, callbackURLScheme: scheme)
            guard callback.scheme == scheme, callback.host == nil, callback.path == "/oauthredirect",
                  let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
                  items.first(where: { $0.name == "state" })?.value == state,
                  let code = items.first(where: { $0.name == "code" })?.value else { throw LoginError.invalid }
            let tokens = try await token(["grant_type":"authorization_code", "code":code,
                                          "redirect_uri":redirect, "code_verifier":verifier])
            try save(try await googlePlayer(tokens, fallback: nil))
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { }
        catch { message = error.localizedDescription }
    }

    private struct Tokens: Decodable {
        let access_token: String
        let refresh_token: String?
    }

    private func token(_ fields: [String:String]) async throws -> Tokens {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = (fields.merging(["client_id":googleClientID]) { _, new in new })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            if fields["refresh_token"] != nil,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
               json["error"] as? String == "invalid_grant" { throw LoginError.expired }
            throw LoginError.invalid
        }
        return try JSONDecoder().decode(Tokens.self, from: data)
    }

    private func googlePlayer(_ tokens: Tokens, fallback: String?) async throws -> PlayerAccount {
        struct Info: Decodable { let sub: String; let name: String?; let email: String?; let picture: String? }
        var request = URLRequest(url: URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!)
        request.setValue("Bearer " + tokens.access_token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LoginError.invalid }
        let info = try JSONDecoder().decode(Info.self, from: data)
        return PlayerAccount(provider: "Google", id: info.sub, name: info.name, email: info.email,
                             refreshToken: tokens.refresh_token ?? fallback, picture: info.picture)
    }

    private enum LoginError: LocalizedError {
        case invalid, expired
        var errorDescription: String? { "Sign-in failed. Please try again." }
    }
}

import Security

private struct ProfileStore {
    let key: String
    init(_ key: String = "session") { self.key = key }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "gamesync") + ".profile",
         kSecAttrAccount as String: key]
    }

    // Remove retired feed credentials without touching the main profile session.
    func removeLegacyConnections() {
        let defaults = UserDefaults.standard
        let migration = "removedLegacyConnections.v1"
        guard !defaults.bool(forKey: migration) else { return }
        var request = query
        request.removeValue(forKey: kSecAttrAccount as String)
        request[kSecReturnAttributes as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        guard status == errSecSuccess || status == errSecItemNotFound else { return }
        for item in result as? [[String: Any]] ?? [] {
            guard let account = item[kSecAttrAccount as String] as? String,
                  account.hasPrefix("social.") else { continue }
            do { try ProfileStore(account).clear() } catch { return }
        }
        for name in defaults.dictionaryRepresentation().keys where name.hasPrefix("social.") {
            defaults.removeObject(forKey: name)
        }
        defaults.set(true, forKey: migration)
    }

    func load() throws -> Data? {
        var request = query
        request[kSecReturnData as String] = true
        var data: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &data)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let value = data as? Data else { throw failure }
        return value
    }

    func save(_ data: Data) throws {
        let values: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw failure }
    }

    private var failure: NSError {
        NSError(domain: "ProfileStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Couldn’t access your session in Keychain. Unlock your device and try again."])
    }
}
