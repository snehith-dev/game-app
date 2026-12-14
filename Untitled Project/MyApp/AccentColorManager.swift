import SwiftUI
import Combine
import UIKit

@MainActor
final class AccentColorManager: ObservableObject {
    static let shared = AccentColorManager()
    @Published private(set) var currentAccentColor: Color = .blue
    private let key = "accentColor"

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? NSKeyedUnarchiver.unarchivedObject(ofClass: UIColor.self, from: data) {
            currentAccentColor = Color(uiColor: saved)
        }
    }

    func saveAccentColor(_ color: Color) {
        currentAccentColor = color
        if let data = try? NSKeyedArchiver.archivedData(
            withRootObject: UIColor(color), requiringSecureCoding: true
        ) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func reset() {
        UserDefaults.standard.removeObject(forKey: key)
        currentAccentColor = .blue
    }
}
