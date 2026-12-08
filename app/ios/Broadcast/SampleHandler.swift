// Destinova's screen sharing on the iPhone: started from the system's "Start Broadcast" sheet (the app's share
// button opens it), this extension gets the whole screen from iOS and hands each frame to the app over a socket in
// the shared app group, where flutter_webrtc picks it up and LiveKit sends it into the call.
// From LiveKit's Flutter example (Apache 2.0).

import ReplayKit
import OSLog

let broadcastLogger = OSLog(subsystem: "com.destinovacall.app.broadcast", category: "Broadcast")

private enum Constants {
    // The app group the app and this extension share (also RTCAppGroupIdentifier in the app's Info.plist and both
    // .entitlements files).
    static let appGroupIdentifier = "group.com.destinovacall.app"
}

class SampleHandler: RPBroadcastSampleHandler {

    private var clientConnection: SocketConnection?
    private var uploader: SampleUploader?

    var socketFilePath: String {
        let sharedContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Constants.appGroupIdentifier)
        return sharedContainer?.appendingPathComponent("rtc_SSFD").path ?? ""
    }

    override init() {
        super.init()
        if let connection = SocketConnection(filePath: socketFilePath) {
            clientConnection = connection
            setupConnection()
            uploader = SampleUploader(connection: connection)
        }
        os_log(.debug, log: broadcastLogger, "%{public}s", socketFilePath)
    }

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        DarwinNotificationCenter.shared.postNotification(.broadcastStarted)
        listenForStop()
        openConnection()
    }

    override func broadcastFinished() {
        DarwinNotificationCenter.shared.postNotification(.broadcastStopped)
        clientConnection?.close()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        switch sampleBufferType {
        case RPSampleBufferType.video:
            uploader?.send(sample: sampleBuffer)
        default:
            break
        }
    }
}

private extension SampleHandler {

    func setupConnection() {
        clientConnection?.didClose = { [weak self] error in
            os_log(.debug, log: broadcastLogger, "client connection did close \(String(describing: error))")
            self?.stop(error)
        }
    }

    func stop(_ error: Error?) {
        if let error = error {
            finishBroadcastWithError(error)
        } else {
            // iOS shows this when sharing ends from the app (Stop, or leaving the call).
            let stopped = NSError(domain: RPRecordingErrorDomain, code: 10001, userInfo: [NSLocalizedDescriptionKey: "Screen sharing stopped"])
            finishBroadcastWithError(stopped)
        }
    }

    // The app's Stop button (LiveKit's BroadcastManager.requestStop).
    func listenForStop() {
        let observer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), observer,
            { _, observer, _, _, _ in
                guard let observer = observer else { return }
                Unmanaged<SampleHandler>.fromOpaque(observer).takeUnretainedValue().stop(nil)
            },
            DarwinNotification.broadcastRequestStop.rawValue as CFString, nil, .deliverImmediately)
    }

    func openConnection() {
        let queue = DispatchQueue(label: "broadcast.connectTimer")
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard self?.clientConnection?.open() == true else {
                return
            }
            timer.cancel()
        }
        timer.resume()
    }
}
