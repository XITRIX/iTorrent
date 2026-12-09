//
//  TorrentFilesViewController.swift
//  iTorrent
//
//  Created by Daniil Vinogradov on 03/11/2023.
//

import AVKit
import Combine
import MvvmFoundation
import QuickLook
import UIKit
import UniformTypeIdentifiers

class TorrentFilesViewController<VM: TorrentFilesViewModel>: BaseViewController<VM> {
    @IBOutlet private var collectionView: UICollectionView!

    private lazy var collectionDelegates = CollectionDeletates(parent: self)
    private lazy var previewDelegates = PreviewDeletates(parent: self)
    private let moreMenuButton = UIBarButtonItem()

    override var useMarqueeLabel: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = viewModel.title

        collectionView.register(TorrentFilesDictionaryItemViewCell<TorrentFilesDictionaryItemViewModel>.self, forCellWithReuseIdentifier: TorrentFilesDictionaryItemViewCell<TorrentFilesDictionaryItemViewModel>.reusableId)
        collectionView.register(type: TorrentFilesFileListCell<TorrentFilesFileItemViewModel>.self, hasXib: false)

        collectionView.dataSource = collectionDelegates
        collectionView.delegate = collectionDelegates
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: .init(appearance: .plain))

        collectionView.allowsMultipleSelectionDuringEditing = true
        navigationItem.trailingItemGroups = [.fixedGroup(items: [editButtonItem])]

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

        reloadMoreMenuButton()
        toolbarItems = editing ?
            [moreMenuButton] :
            []
        navigationController?.setToolbarHidden(isToolbarItemsHidden, animated: true)
    }
}

private extension TorrentFilesViewController {
    func reloadMoreMenuButton() {
        moreMenuButton.isEnabled = true // !collectionView.indexPathsForSelectedItems.isNilOrEmpty

        let selectAllAction = UIAction(title: %"list.selectAll") { [unowned self] _ in
            for section in 0..<collectionView.numberOfSections {
                for item in 0..<collectionView.numberOfItems(inSection: section) {
                    let indexPath = IndexPath(item: item, section: section)
                    collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
                }
            }
            reloadMoreMenuButton()
        }

        guard !collectionView.indexPathsForSelectedItems.isNilOrEmpty else {
            moreMenuButton.menu = nil
            moreMenuButton.primaryAction = selectAllAction
            moreMenuButton.image = nil
            return
        }

        let priorityMenu = UIMenu.makeForChangePriority(options: [.displayInline]) { [unowned self] priority in
            viewModel.setPriority(priority, at: collectionView.indexPathsForSelectedItems ?? [])
        }

        let shareAction = UIAction(title: %"common.share", image: .init(systemName: "square.and.arrow.up")) { [unowned self] _ in
            shareSelectedItems()
        }

        var menuElements: [UIMenuElement] = []

        if viewModel.canChangePriorityForSelected(collectionView.indexPathsForSelectedItems ?? []) {
            menuElements.append(priorityMenu)
        }

        if viewModel.canShareSelected(collectionView.indexPathsForSelectedItems ?? []) {
            guard !menuElements.isEmpty else {
                moreMenuButton.menu = nil
                moreMenuButton.primaryAction = shareAction
                return
            }
            menuElements.append(shareAction)
        }

        let menu = UIMenu(children: menuElements)

        moreMenuButton.menu = menu
        moreMenuButton.primaryAction = nil
        moreMenuButton.image = .systemEllipsis
    }

    func shareSelectedItems() {
        let urls = viewModel.shareURLs(for: collectionView.indexPathsForSelectedItems ?? [])
        guard !urls.isEmpty else { return }

        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.popoverPresentationController?.barButtonItem = moreMenuButton
        controller.popoverPresentationController?.permittedArrowDirections = .any
        present(controller, animated: true)
    }
}

private extension TorrentFilesViewController {
    class CollectionDeletates: DelegateObject<TorrentFilesViewController>, UICollectionViewDataSource, UICollectionViewDelegate {
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.viewModel.filesCount
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let node = parent.viewModel.node(at: indexPath.item)
            switch node {
            case let node as FileNode:
                let cell = collectionView.dequeue(for: indexPath) as TorrentFilesFileListCell<TorrentFilesFileItemViewModel>
                let vm = parent.viewModel.fileModel(for: node.index)
                vm.previewAction = { [unowned self] in
                    parent.openPreview(from: indexPath, start: node.index)
                }
                cell.setup(with: vm)
                return cell
            case let node as PathNode:
                let cell = collectionView.dequeue(for: indexPath) as TorrentFilesDictionaryItemViewCell<TorrentFilesDictionaryItemViewModel>
                cell.prepare(with: parent.viewModel.pathModel(for: node))
                return cell
            default:
                return UICollectionViewCell()
            }
        }

        func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
            guard indexPaths.count == 1 else { return nil }
            let node = parent.viewModel.node(at: indexPaths[0].item)
            guard let node = node as? FileNode,
                  let startIndex = parent.viewModel.filesForPreviewUnfiltered.firstIndex(where: { $0.index == node.index })
            else { return nil }

            let path = parent.viewModel.filesForPreviewUnfiltered[startIndex].path
            let url = parent.viewModel.downloadPath.appending(path: path)

            guard VLCPlayerViewModel.canOpenInVLCSync(url) != nil else { return nil }

            return .init(actionProvider: { elements in
                UIMenu(children: [
                    UIAction(title: %"details.files.openVlcMediaPlayer") { [unowned self] _ in
                        parent.vlcPlayerAction(url: url, index: node.index)
                    }
                ])
            })
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            guard !collectionView.isEditing else {
                return parent.reloadMoreMenuButton()
            }

            if let cell = collectionView.cellForItem(at: indexPath) as? TorrentFilesFileListCell<TorrentFilesFileItemViewModel> {
                cell.viewModel.selectAction?()
            }

            if parent.viewModel.select(at: indexPath.item) {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
        }

        func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
            parent.reloadMoreMenuButton()
        }
    }

    class PreviewDeletates: DelegateObject<TorrentFilesViewController>, QLPreviewControllerDataSource {
//        @MainActor
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            parent.viewModel.filesForPreview.count
        }

//        @MainActor
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            let path = parent.viewModel.filesForPreview[index].path
            let res = parent.viewModel.downloadPath.appending(path: path).standardized as NSURL
            return res
        }
    }

    func openPreview(from indexPath: IndexPath, start fileIndex: Int) {
        guard let startIndex = viewModel.filesForPreview.firstIndex(where: { $0.index == fileIndex }),
              let cell = collectionView.cellForItem(at: indexPath)
        else { return }

        let path = viewModel.filesForPreview[startIndex].path
        let url = viewModel.downloadPath.appending(path: path)

        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            previewAction(start: startIndex)
            return
        }

        Task { [weak self, weak cell] in
            let filePlayable = await Self.checkFilePlayable(url: url)
            let fileVLCPlayable = await VLCPlayerViewModel.canOpenInVLC(url, timeoutMilliseconds: 300) != nil
            guard let self, viewIfLoaded?.window != nil else { return }

            // Allow to choose be
            guard filePlayable && fileVLCPlayable else {
                if filePlayable {
                    playerAction(url: url)
                    return
                }

                if fileVLCPlayable {
                    vlcPlayerAction(url: url, index: fileIndex)
                    return
                }

                previewAction(fileIndex: fileIndex)
                return
            }

            let alert = UIAlertController(title: %"details.files.previewMode", message: nil, preferredStyle: .actionSheet)
            alert.addAction(.init(title: %"details.files.quickLookPreview", style: .default) { [weak self] _ in
                self?.previewAction(fileIndex: fileIndex)
            })
            if filePlayable {
                alert.addAction(.init(title: %"details.files.mediaPlayerPreview", style: .default) { [weak self] _ in
                    self?.playerAction(url: url)
                })
            }
            if fileVLCPlayable {
                alert.addAction(.init(title: %"details.files.vlcMediaPlayerPreview", style: .default) { [weak self] _ in
                    self?.vlcPlayerAction(url: url, index: fileIndex)
                })
            }
            alert.addAction(.init(title: %"common.cancel", style: .cancel))

            let anchor: UIView = if let cell, cell.window != nil { cell } else { view }
            alert.popoverPresentationController?.sourceView = anchor
            alert.popoverPresentationController?.sourceRect = anchor.bounds

            present(alert, animated: true)
        }
    }

    func previewAction(fileIndex: Int) {
        guard let index = viewModel.filesForPreview.firstIndex(where: { $0.index == fileIndex }) else { return }
        previewAction(start: index)
    }

    func previewAction(start startIndex: Int) {
        let vc = QLPreviewController()
        vc.dataSource = previewDelegates
        vc.currentPreviewItemIndex = startIndex
        present(vc, animated: true)
    }

    func playerAction(url: URL) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}

        let player = AVPlayer(url: url)
        let playerController = AVPlayerViewController.resolve()
        playerController.canStartPictureInPictureAutomaticallyFromInline = true
        playerController.allowsPictureInPicturePlayback = true
        playerController.player = player

        let title = AVMutableMetadataItem()
        title.identifier = .commonIdentifierTitle
        title.value = (url.deletingPathExtension().lastPathComponent) as NSString
        title.extendedLanguageTag = "und"

        let artwork = AVMutableMetadataItem()
        if let imageData = UIImage.icon(forFileURL: url).jpegData(compressionQuality: 1.0) {
            artwork.identifier = .commonIdentifierArtwork
            artwork.value = imageData as NSData
            artwork.dataType = kCMMetadataBaseDataType_JPEG as String
            artwork.extendedLanguageTag = "und"
        }

        // Set external metadata for the current AVPlayerItem
        player.currentItem?.externalMetadata = [title, artwork]

        present(playerController, animated: true)
    }

    func vlcPlayerAction(url: URL, index: Int) {
        viewModel.navigate(to: VLCPlayerViewModel.self, with: .init(url: url, torrentPair: (viewModel.torrentHandle, index)), by: .present(wrapInNavigation: true, from: nil, style: .fullScreen))
    }

    static func checkFilePlayable(url: URL) async -> Bool {
        let player = AVPlayer(url: url)
        guard let item = player.currentItem else { return false }
        defer { withExtendedLifetime(player) {} }
        let resolvedStatuses = item.publisher(for: \.status, options: [.initial, .new])
            .filter { $0 != .unknown }
        for await status in resolvedStatuses.values {
            return status == .readyToPlay
        }
        return false
    }
}
