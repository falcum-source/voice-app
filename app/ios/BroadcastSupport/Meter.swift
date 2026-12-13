// One RTMP stream per ReplayKit process. Callbacks arrive on different queues.
public final class BroadcastMeter {
    public static let shared = BroadcastMeter()
    private let lock = NSLock()
    private var pending = 0, peak = 0, encoded = 0, failures = 0, muxed = 0
    private var videoBytes = 0
    private var lastKey: Double?
    private var keyInterval = 0.0
    private var quality = "default"

    func preference(_ accepted: Bool) {
        lock.lock()
        quality = accepted ? "accepted" : "unsupported"
        lock.unlock()
    }

    func submit() {
        lock.lock()
        pending += 1
        peak = max(peak, pending)
        lock.unlock()
    }

    func finish(success: Bool) {
        lock.lock()
        pending = max(0, pending - 1)
        if success { encoded += 1 } else { failures += 1 }
        lock.unlock()
    }

    func mux(keyframe: Bool, time: Double, bytes: Int) {
        lock.lock()
        muxed += 1
        videoBytes += bytes
        if keyframe {
            if let previous = lastKey, time > previous { keyInterval = time - previous }
            lastKey = time
        }
        lock.unlock()
    }

    public func report(seconds: Double) -> String {
        lock.lock()
        defer {
            encoded = 0
            failures = 0
            muxed = 0
            videoBytes = 0
            peak = pending
            lock.unlock()
        }
        return String(format: "encoded %.1f fps, RTMP %.1f fps, video %.1f Mbit/s, failed %d, encoder pending %d peak %d, last key interval %.2f s, quality preference %@",
                      Double(encoded) / seconds, Double(muxed) / seconds, Double(videoBytes) * 8 / seconds / 1e6,
                      failures, pending, peak, keyInterval, quality)
    }
}
