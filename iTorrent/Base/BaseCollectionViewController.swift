//
//  BaseCollectionViewController.swift
//  iTorrent
//
//  Created by Даниил Виноградов on 08.04.2024.
//

import MvvmFoundation
import UIKit

class BaseCollectionViewController<VM: BaseCollectionViewModel>: BaseViewController<VM> {
    var collectionView: MvvmCollectionView! { view as? MvvmCollectionView }

    override func loadView() {
        view = MvvmCollectionView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.dragInteractionEnabled = true

#if os(visionOS)
        view.backgroundColor = .secondarySystemBackground
#else
        view.backgroundColor = .systemGroupedBackground
        collectionView.keyboardDismissMode = .interactive
#endif

        refresh.addAction(.init { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await refreshTask?()
                refresh.endRefreshing()
            }
        }, for: .valueChanged)

        disposeBag.bind {
            viewModel.$sections.uiSink { [weak collectionView] sections in
                collectionView?.sections.send(sections)
            }

            collectionView.$selectedIndexPaths.sink { [unowned self] indexPaths in
                viewModel.selectedIndexPaths = indexPaths
            }

            viewModel.$trailingSwipeActionsConfigurationProvider.uiSink { [weak collectionView] provider in
                collectionView?.diffDataSource.trailingSwipeActionsConfigurationProvider = provider
            }


            viewModel.$refreshTask.uiSink { [weak self] refreshTask in
                guard let self else { return }
                self.refreshTask = refreshTask

                guard refreshTask != nil else {
                    collectionView.refreshControl = nil
                    return
                }

                collectionView.refreshControl = refresh
            }

            viewModel.dismissSelection.uiSink { [weak collectionView] _ in
                collectionView?.diffDataSource.deselectItems()
            }
        }

        if #available(iOS 27.0, visionOS 27, *) {
            collectionView.topEdgeEffect.style = .photos
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        smoothlyDeselectRows(in: collectionView)
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        collectionView.isEditing = editing
    }

    private var refreshTask: (() async -> Void)?
    private let refresh = UIRefreshControl()
}
