//
//  TorrentMonitoringService.swift
//  iTorrent
//
//  Created by Daniil Vinogradov on 03/04/2024.
//

import MvvmFoundation
import UIKit
import UserNotifications

class TorrentMonitoringService {
    private let disposeBag = DisposeBag()
    @Injected private var torrentService: TorrentService

    init() {
        disposeBag.bind {
            torrentService.updateNotifier.sink { [weak self] updateModel in
                guard let self else { return }
                checkDoneNotification(with: updateModel)
                checkStorageAvailability(with: updateModel)
            }
        }
    }
}

private extension TorrentMonitoringService {
    func checkStorageAvailability(with model: TorrentService.TorrentUpdateModel) {
        guard let handle = model.handle,
              let storage = handle.storage,
              !storage.allowed,
              !handle.snapshot.isPaused
        else { return }

        handle.pause()
    }

    func checkDoneNotification(with model: TorrentService.TorrentUpdateModel) {
        guard let handle = model.handle,
              PreferencesStorage.shared.isDownloadNotificationsEnabled,
              handle.snapshot.didFinishDownloading(from: model.oldSnapshot)
        else { return }

        let content = UNMutableNotificationContent()

        let hash = handle.snapshot.infoHashes.best.hex
        content.title = %"notification.done.title"
        content.body = %"notification.done.message_\(handle.snapshot.name)"
        content.sound = UNNotificationSound.default
        content.userInfo = ["hash": hash]

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let identifier = hash
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)

        UNUserNotificationCenter.current().add(request)
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber += 1
        }
    }
}
