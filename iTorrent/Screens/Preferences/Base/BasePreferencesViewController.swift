//
//  BasePreferencesViewController.swift
//  iTorrent
//
//  Created by Daniil Vinogradov on 02/04/2024.
//

import MvvmFoundation
import UIKit

class BasePreferencesViewController<VM: BasePreferencesViewModel>: BaseViewController<VM> {
    @IBOutlet private(set) var collectionView: MvvmCollectionView!

    override var nibName: String? {
        "\(BasePreferencesViewController.self)".replacingOccurrences(of: "<\(VM.self)>", with: "")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.largeTitleDisplayMode = .never

        disposeBag.bind {
            viewModel.title.uiSink { [weak self] title in
                self?.title = title
            }

            viewModel.sections.uiSink { [weak collectionView] sections in
                collectionView?.sections.send(sections)
            }

            viewModel.dismissSelection.uiSink { [weak collectionView] _ in
                collectionView?.diffDataSource.deselectItems()
            }
        }

        if #available(iOS 27.0, visionOS 27, *) {
            collectionView.topEdgeEffect.style = .photos
        }

#if os(visionOS)
        view.backgroundColor = .secondarySystemBackground
#endif
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        smoothlyDeselectRows(in: collectionView)
    }
}
