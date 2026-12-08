// Destinova's screen sharing on the iPhone: started from the system's "Start Broadcast" sheet (the app's share
// button opens it), this extension gets the whole screen from iOS and hands each frame to the app over a socket in
// the shared app group, where flutter_webrtc picks it up and LiveKit sends it into the call.
// From LiveKit's Flutter example (Apache 2.0).

import CoreMedia
import Darwin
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
    private var appSound: AppSound?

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
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Constants.appGroupIdentifier) {
            appSound = AppSound(path: container.appendingPathComponent("screen_sound").path)
        }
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
        case RPSampleBufferType.audioApp:
            appSound?.write(sampleBuffer)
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

/// The sound of the apps on screen (games, videos, music), handed to the app to go out with the shared screen: in a
/// file both map in the shared app group (read by ScreenSoundMixer in app/ios/Runner/MicCleanup.m). Its layout: the
/// count of samples written so far (a 64-bit number, set after the samples), then a ring of `ring` samples: mono,
/// 48 kHz, 16-bit values held as floats (as the voice engine's).
final class AppSound {
    private static let rate = 48000.0
    private static let ring = 48000
    private static let size = MemoryLayout<UInt64>.size + ring * MemoryLayout<Float>.size

    private let map: UnsafeMutableRawPointer
    private var written: UInt64
    private var last: Float = 0
    private var phase = 0.0
    private var mono: [Float] = []

    init?(path: String) {
        let fd = open(path, O_RDWR | O_CREAT, 0o644)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard ftruncate(fd, off_t(AppSound.size)) == 0 else { return nil }
        guard let m = mmap(nil, AppSound.size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0),
              m != UnsafeMutableRawPointer(bitPattern: -1) else { return nil }
        map = m
        written = m.load(as: UInt64.self)
    }

    deinit {
        munmap(map, AppSound.size)
    }

    func write(_ sampleBuffer: CMSampleBuffer) {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate > 0 else { return }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return }
        let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bigEndian = format.mFormatFlags & kAudioFormatFlagIsBigEndian != 0
        let separate = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let channels = max(1, Int(format.mChannelsPerFrame))
        let bits = Int(format.mBitsPerChannel)
        guard (isFloat && bits == 32) || (!isFloat && bits == 16) else { return }

        // Mono, as 16-bit values held as floats.
        mono.removeAll(keepingCapacity: true)
        mono.reserveCapacity(frames)
        do {
            try sampleBuffer.withAudioBufferList { list, _ in
                func sample(_ buffer: AudioBuffer, _ index: Int) -> Float {
                    guard let data = buffer.mData else { return 0 }
                    if isFloat {
                        var raw = data.load(fromByteOffset: index * 4, as: UInt32.self)
                        if bigEndian { raw = raw.byteSwapped }
                        return Float(bitPattern: raw) * 32768
                    }
                    var raw = data.load(fromByteOffset: index * 2, as: UInt16.self)
                    if bigEndian { raw = raw.byteSwapped }
                    return Float(Int16(bitPattern: raw))
                }
                for i in 0..<frames {
                    var sum: Float = 0
                    for c in 0..<channels {
                        if separate {
                            guard c < list.count else { break }
                            sum += sample(list[c], i)
                        } else {
                            guard let first = list.first else { break }
                            sum += sample(first, i * channels + c)
                        }
                    }
                    mono.append(sum / Float(channels))
                }
            }
        } catch {
            return
        }

        // To 48 kHz (straight lines between samples), into the ring.
        let ring = (map + MemoryLayout<UInt64>.size).assumingMemoryBound(to: Float.self)
        let step = format.mSampleRate / AppSound.rate
        let count = Double(mono.count)
        var t = phase
        while t < count {
            let i = Int(t)
            let f = Float(t - Double(i))
            let a = i == 0 ? last : mono[i - 1]
            let b = mono[i]
            ring[Int(written % UInt64(AppSound.ring))] = a + (b - a) * f
            written += 1
            t += step
        }
        phase = t - count
        last = mono.last ?? last
        // The samples first, then the count that says they're there.
        OSMemoryBarrier()
        map.storeBytes(of: written, as: UInt64.self)
    }
}
