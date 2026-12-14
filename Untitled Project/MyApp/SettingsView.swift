import SwiftUI
import UIKit

struct SettingsView: View {
    var body: some View {
        List {
            Section {
                NavigationLink {
                    AppearanceView()
                } label: {
                    Label("Appearance", systemImage: "paintpalette")
                }
            }
        }
        .navigationTitle("Settings")
        .background(AccentBackIndicator().frame(width: 0, height: 0))
    }
}

// Customize the native indicator while retaining the system back action and swipe gesture.
struct AccentBackIndicator: UIViewControllerRepresentable {
    @ObservedObject private var accent = AccentColorManager.shared

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.color = UIColor(accent.currentAccentColor)
        controller.applyColor()
    }

    final class Controller: UIViewController {
        var color: UIColor = .systemBlue

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyColor()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyColor()
        }

        func applyColor() {
            guard let navigationController,
                  let owner = navigationController.viewControllers.first(where: { screen in
                      var ancestor = parent
                      while let current = ancestor {
                          if current === screen { return true }
                          ancestor = current.parent
                      }
                      return false
                  }) else { return }

            let bar = navigationController.navigationBar
            let item = owner.navigationItem
            let mask = bar.standardAppearance.backIndicatorImage
            let arrow = mask.withTintColor(color, renderingMode: .alwaysOriginal)
            func tinted(_ source: UINavigationBarAppearance) -> UINavigationBarAppearance {
                let appearance = source.copy()
                appearance.setBackIndicatorImage(arrow, transitionMaskImage: bar.standardAppearance.backIndicatorTransitionMaskImage)
                return appearance
            }

            item.standardAppearance = tinted(item.standardAppearance ?? bar.standardAppearance)
            let edge = item.scrollEdgeAppearance ?? bar.scrollEdgeAppearance ?? {
                let appearance = UINavigationBarAppearance()
                appearance.configureWithTransparentBackground()
                return appearance
            }()
            item.scrollEdgeAppearance = tinted(edge)
            item.compactAppearance = tinted(item.compactAppearance ?? bar.compactAppearance ?? bar.standardAppearance)
            item.compactScrollEdgeAppearance = tinted(item.compactScrollEdgeAppearance ?? bar.compactScrollEdgeAppearance ?? edge)
        }
    }
}
