//
//  ZoomTransition.swift
//  SideStore
//

#if os(iOS)
import UIKit

extension UIViewController {
    func zoom(from collectionView: UICollectionView, at indexPath: IndexPath) -> Self {
        if #available(iOS 18.0, *) {
            preferredTransition = .zoom { [weak collectionView] _ in
                collectionView?.cellForItem(at: indexPath)
            }
        }
        return self
    }
}
#endif
