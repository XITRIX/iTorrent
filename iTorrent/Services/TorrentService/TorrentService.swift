//
//  TorrentService.swift
//  iTorrent
//
//  Created by Daniil Vinogradov on 29/10/2023.
//

import Combine
@preconcurrency import LibTorrent
import MvvmFoundation
import UIKit
#if canImport(FirebaseCrashlytics)
import FirebaseCrashlytics
#endif

extension TorrentService {
    struct TorrentUpdateModel {
        let oldSnapshot: TorrentHandle.Snapshot
        let handle: TorrentHandle?
    }
}

class TorrentService: @unchecked Sendable, ObservableObject {
    @Published var torrents: [TorrentHashes: TorrentHandle] = [:]
    var updateNotifier = PassthroughSubject<TorrentUpdateModel, Never>()

    static let shared = TorrentService()
    static var version: String { Version.libtorrentVersion }

    init() { setup() }

    #if os(tvOS)
    static let downloadPath: URL = try! FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    #else
    static let downloadPath: URL = try! FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    #endif
    private static let configurationPath: URL = {
        try! FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "config")
    }()
    private static let preparedConfigurationPath = TorrentMigration.prepareConfiguration(
        legacyURL: downloadPath.appending(path: "config"),
        destinationURL: configurationPath
    )
    static let torrentPath: URL = preparedConfigurationPath
    static let fastResumePath: URL = preparedConfigurationPath
    static let metadataPath: URL = preparedConfigurationPath

    private lazy var session: Session = {
        configureOpenSSLCerts()
        var settings = Session.Settings()
        print("Working directory: \(Self.downloadPath.path())")
        return .init(Self.downloadPath, torrentsPath: Self.torrentPath, fastResumePath: Self.fastResumePath, settings: .fromPreferences(with: []), storages: PreferencesStorage.shared.storageScopes)
    }()

    private let disposeBag = DisposeBag()

    @Injected private var network: NetworkMonitoringService
    @Injected private var preferences: PreferencesStorage
    @Injected private var trackersListService: TrackersListService
}

extension TorrentService {
    var storages: [UUID: StorageModel] {
        get { session.storages }
        set { session.storages = newValue }
    }

    func checkTorrentExists(with hash: TorrentHashes) -> Bool {
        session.torrent(for: hash) != nil
    }

    @discardableResult
    func addTorrent(by file: Downloadable, at storage: UUID? = nil) -> Bool {
        guard session.torrent(for: file.infoHashes) == nil
        else { return false }

        session.addTorrent(file, to: storage ?? preferences.defaultStorage)
        return true
    }

    func removeTorrent(by infoHashes: TorrentHashes, deleteFiles: Bool) {
        guard let handle = session.torrent(for: infoHashes)
        else { return }

        let oldSnapshot = handle.snapshot
        handle.deleteMetadata()
        session.removeTorrent(handle, deleteFiles: deleteFiles)
        let updateModel = TorrentService.TorrentUpdateModel(oldSnapshot: oldSnapshot, handle: nil)
        updateNotifier.send(updateModel)
    }

    func updateSettings(_ settings: Session.Settings) {
        session.settings = settings
    }

    func refreshStorage(_ storage: StorageModel) -> Bool {
        guard storage.resolveSequrityScopes() else { return false }

        let handles = torrents.values.filter { $0.storageUUID == storage.uuid }
        handles.forEach { $0.reload() }
        return true
    }

    fileprivate func autoAddTrackers(to torrent: TorrentHandle) {
        if preferences.isTrackersAutoaddingEnabled {
            trackersListService.importTrackers(to: torrent)
        }
    }
}

// MARK: - SessionDelegate
extension TorrentService: SessionDelegate {
    func torrentManager(_ manager: Session, didAddTorrent torrent: TorrentHandle) {
        let snapshot = torrent.prepareToAdd(into: self)
        torrents[snapshot.infoHashes] = torrent

        if snapshot.hasMetadata {
            autoAddTrackers(to: torrent)
        }
    }

    func torrentManager(_ manager: Session, didRemoveTorrentWithHash hashesData: TorrentHashes) {
        // The key can predate the v2 hash of a hybrid torrent added from a magnet link
        guard let (key, torrent) = torrents.first(where: { $0.key.matches(hashesData) })
        else { return }

        torrent.removePublisher.send(torrent)
        torrents[key] = nil
    }

    func torrentManager(_ manager: Session, didReceiveUpdateForTorrent torrent: TorrentHandle) {
        torrent.__unthrottledUpdatePublisher.send()
    }

    func torrentManager(_ manager: Session, didErrorOccur error: Error) {
        #if canImport(FirebaseCrashlytics)
        Crashlytics.crashlytics().record(error: error)
        #else
        print("LibTorrent error: \(error)")
        #endif
    }
}

private extension TorrentService {
    func setup() {
        // Resolve storage scopes, so Core will be able to restore states
        resolveStorageScopes()

        // Pause the core, so it will not deadlock app on making first snapshots
        session.pause()
        torrents = session.torrentsMap.mapValues { torrent in
            _ = torrent.prepareToAdd(into: self)
            return torrent
        }
        // After initialization is done we could resume core
        session.resume()
        session.add(self)

        disposeBag.bind {
            Publishers.combineLatest(
                preferences.settingsUpdatePublisher,
                network.$availableInterfaces
            ) { _, interfaces in
                interfaces
            }
            .sink { [unowned self] interfaces in
                DispatchQueue.main.async { [self] in // Need delay to complete settings apply
                    session.settings = Session.Settings.fromPreferences(with: interfaces)
                }
            }

            preferences.$storageScopes.sink { [unowned self] storages in
                session.storages = storages
            }
        }
    }

    func resolveStorageScopes() {
        preferences.storageScopes.values.forEach { scope in
            scope.resolveSequrityScopes()

            // If storage is not allowed and it used as default, reset default
            if !scope.allowed, preferences.defaultStorage == scope.uuid {
                preferences.defaultStorage = nil
            }
        }
    }
}

private extension TorrentHandle {
    func prepareToAdd(into torrentService: TorrentService) -> TorrentHandle.Snapshot {
        updateSnapshot()
        let initialSnapshot = snapshot
        observableSnapshot.update()

        let snapshotQueue = DispatchQueue(label: "com.xitrix.iTorrent.snapshot-update", qos: .userInitiated)
        disposeBag.bind {
            __unthrottledUpdatePublisher
                .throttle(for: .seconds(0.1), scheduler: .main, latest: true)
                .receive(on: snapshotQueue)
                .sink { [weak self, weak torrentService] in
                    guard let self, let torrentService else { return }

                    _ = metadata // trigger to generate
                    let oldSnapshot = snapshot
                    updateSnapshot()
                    // Apply automatic pause before publishing completion, so
                    // background shutdown and Live Activities see the final state.
                    if PreferencesStorage.shared.stopSeedingOnFinish,
                       snapshot.didFinishDownloading(from: oldSnapshot)
                    {
                        pause()
                        updateSnapshot()
                    }
                    let preparedSnapshot = snapshot
                    let updateModel = TorrentService.TorrentUpdateModel(oldSnapshot: oldSnapshot, handle: self)

                    Task { @MainActor in
                        // Observation reads and writes must share the UI executor.
                        // In particular, URL/String values cannot be replaced while
                        // a details view is reading them on the main thread.
                        self.observableSnapshot.update(with: preparedSnapshot)
                        if !oldSnapshot.hasMetadata, preparedSnapshot.hasMetadata {
                            torrentService.autoAddTrackers(to: self)
                        }
                        torrentService.updateNotifier.send(updateModel)
                        self.__updatePublisher.send(updateModel)
                    }
                }
        }
        return initialSnapshot
    }
}

private extension TorrentService {
    func configureOpenSSLCerts() {
        guard let caPath = Bundle.main.path(forResource: "cacert", ofType: "pem") else {
            assertionFailure("cacert.pem not found in bundle")
            return
        }

        // This is the important line:
        setenv("SSL_CERT_FILE", caPath, 1)
    }
}
