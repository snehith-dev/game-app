import SwiftUI
import UIKit

@MainActor
struct GameShelf<Card: View>: UIViewRepresentable {
    let games: [SteamGame]
    let size: CGSize
    @ViewBuilder let card: (SteamGame) -> Card

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 14
        layout.sectionInset = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
        layout.estimatedItemSize = .zero
        layout.itemSize = size
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "Game")
        view.backgroundColor = .clear
        view.contentInsetAdjustmentBehavior = .never
        view.showsHorizontalScrollIndicator = false
        view.decelerationRate = .fast
        view.selfSizingInvalidation = .disabled
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        let previous = context.coordinator.shelf
        context.coordinator.shelf = self
        if previous.size != size, let layout = view.collectionViewLayout as? UICollectionViewFlowLayout {
            layout.itemSize = size
            layout.invalidateLayout()
        }
        // Hero gradient changes must not restart the cells' image requests.
        if !previous.games.elementsEqual(games, by: {
            $0.id == $1.id && $0.artwork == $1.artwork && $0.name == $1.name &&
            $0.store == $1.store && $0.fallback == $1.fallback
        }) {
            view.reloadData()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var shelf: GameShelf
        init(_ shelf: GameShelf) { self.shelf = shelf }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            shelf.games.count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "Game", for: indexPath)
            let game = shelf.games[indexPath.item]
            let content = shelf.card(game)
            cell.contentConfiguration = UIHostingConfiguration {
                content.id(game.id).environment(\.colorScheme, .dark)
            }.margins(.all, 0)
            return cell
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            let step = shelf.size.width + 14
            let limit = max(0, scrollView.contentSize.width - scrollView.bounds.width)
            let x = targetContentOffset.pointee.x
            let snapped = (x / step).rounded() * step
            targetContentOffset.pointee.x = x >= limit - 1 ? limit : min(limit, max(0, snapped))
        }
    }
}
