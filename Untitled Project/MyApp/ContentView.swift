import SwiftUI
#if os(iOS)
import UIKit
#endif

// Change this fraction to adjust the tab bar's width relative to the screen.
private let tabBarWidthFraction: CGFloat = 1.00

struct ContentView: View {
    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") {
                HomeView().compactPhoneTabBar()
            }

            Tab("Explore", systemImage: "safari") {
                ExploreView().compactPhoneTabBar()
            }

            Tab("Friends", systemImage: "person.2") {
                FriendsView().compactPhoneTabBar()
            }

            Tab("Profile", systemImage: "person.crop.circle") {
                ProfileView().compactPhoneTabBar()
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
    }
}

private extension View {
    @ViewBuilder
    func compactPhoneTabBar() -> some View {
        #if os(iOS)
        background(TabBarSizing().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct TabBarSizing: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> SizingController { SizingController() }
    func updateUIViewController(_ controller: SizingController, context: Context) {}

    final class SizingController: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            installGuide()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            if view.window != nil { installGuide() }
        }

        private func installGuide() {
            guard traitCollection.userInterfaceIdiom == .phone,
                  let bar = tabBarController?.tabBar else { return }
            if let guide = bar.subviews.compactMap({ $0 as? WidthGuide }).first {
                guide.fitBar()
                return
            }
            let guide = WidthGuide(frame: bar.bounds)
            guide.isUserInteractionEnabled = false
            guide.accessibilityElementsHidden = true
            guide.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            bar.insertSubview(guide, at: 0)
            guide.fitBar()
        }
    }

    private final class WidthGuide: UIView {
        override func layoutSubviews() {
            super.layoutSubviews()
            fitBar()
        }

        func fitBar() {
            guard let bar = superview as? UITabBar, let host = bar.superview,
                  bar.transform.isIdentity, !bar.isHidden else { return }
            let available = host.bounds.width
            let minimum = CGFloat(bar.items?.count ?? 4) * 56
            guard available > 0, bar.bounds.width >= min(minimum, available) - 1 else { return }
            let full = bar.traitCollection.preferredContentSizeCategory.isAccessibilityCategory
            let width = full ? available : min(available, max(minimum, available * tabBarWidthFraction))
            let x = host.bounds.midX - width / 2
            guard abs(bar.frame.width - width) > 0.5 || abs(bar.frame.minX - x) > 0.5 else { return }
            bar.frame = CGRect(x: x, y: bar.frame.minY, width: width, height: bar.frame.height)
        }
    }
}
#endif

#Preview {
    ContentView()
}
