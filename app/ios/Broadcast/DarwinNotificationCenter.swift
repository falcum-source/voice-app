// Messages between the app and this extension (the names LiveKit's plugin listens for and sends).
// From LiveKit's Flutter example (Apache 2.0), with the app's "stop" request and whether anybody watches (Runner/
// AppDelegate.swift, "screenWatched") added.

import Foundation

enum DarwinNotification: String {
    case broadcastStarted = "iOS_BroadcastStarted"
    case broadcastStopped = "iOS_BroadcastStopped"
    case broadcastRequestStop = "iOS_BroadcastRequestStop"
    case screenWatched = "com.destinovacall.app.screenWatched"
    case screenUnwatched = "com.destinovacall.app.screenUnwatched"
}

class DarwinNotificationCenter {

    static let shared = DarwinNotificationCenter()

    private let notificationCenter: CFNotificationCenter

    init() {
        notificationCenter = CFNotificationCenterGetDarwinNotifyCenter()
    }

    func postNotification(_ name: DarwinNotification) {
        CFNotificationCenterPostNotification(notificationCenter, CFNotificationName(rawValue: name.rawValue as CFString), nil, nil, true)
    }
}
