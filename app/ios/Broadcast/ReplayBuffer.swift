#if canImport(HaishinKit)
import AVFoundation
import HaishinKit

// Files are independent movies starting at sync samples. Keep one partial
// segment at the leading edge, so a replay never begins on a predicted frame.
struct ReplayWindow {
    struct Part {
        let file: URL
        let start: Double
        let end: Double
    }
    let duration: Double
    private(set) var parts: [Part] = []

    mutating func add(_ part: Part) -> [URL] {
        parts.append(part)
        var expired: [URL] = []
        while let first = parts.first, first.end <= part.end - duration {
            expired.append(parts.removeFirst().file)
        }
        return expired
    }

    var seconds: Int {
        guard let first = parts.first, let last = parts.last else { return 0 }
        return Int(min(duration, max(0, last.end - first.start)))
    }
}

// Save requests and completed jobs survive the host app being suspended.
// One serial writer, bounded input, no uncompressed video in the buffer.
final class ReplayBuffer {
    let seconds: Int
    let full: Bool
    let photos: Bool
    let id: String
    private let root: URL
    private let ring: URL
    private let recording: URL
    private let request: URL
    private let queue = DispatchQueue(label: "com.destinovacall.replay.writer", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 48)
    private let fm = FileManager.default
    private var window: ReplayWindow
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var samples = [CMSampleBuffer]()
    private var start = CMTime.invalid
    private var latest = CMTime.invalid
    private var frameDuration = CMTime(value: 1, timescale: 60)
    private var serial = 0
    private var saving = false
    private var stopped = false
    private var timer: DispatchSourceTimer?
    private let lock = NSLock()
    private var note = "Preparing video"
    private var available = 0
    private var overloaded = false
    private var failed = false

    init?(container: URL, config: [String: Any]) {
        let session = UUID(uuidString: config["session"] as? String ?? "") ?? UUID()
        id = session.uuidString
        let duration = (config["replaySeconds"] as? NSNumber)?.intValue ?? 0
        seconds = [15, 30, 60, 120, 180, 300, 600].contains(duration) ? duration : 0
        let record = config["fullRecording"] as? Bool == true
        full = record
        guard seconds > 0 || record else { return nil }
        photos = config["savePhotos"] as? Bool == true
        root = container.appendingPathComponent("ReplayJobs", isDirectory: true)
        ring = container.appendingPathComponent("ReplayCache", isDirectory: true)
        recording = root.appendingPathComponent("Recording-" + session.uuidString)
        request = container.appendingPathComponent("save-" + session.uuidString)
        window = ReplayWindow(duration: Double(seconds))
    }

    func status() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return ["session": id, "seconds": seconds, "buffered": available,
                "full": full, "photos": photos, "message": note, "failed": failed]
    }

    private func update(_ text: String? = nil, failure: Bool = false) {
        lock.lock()
        available = window.seconds
        if let text { note = text }
        failed = failed || failure
        lock.unlock()
    }

    func begin() {
        queue.async {
            do {
                try? self.fm.removeItem(at: self.ring)
                try self.fm.createDirectory(at: self.ring, withIntermediateDirectories: true)
                try self.fm.createDirectory(at: self.root, withIntermediateDirectories: true)
                // Only one ReplayKit broadcast runs at a time. Recover completed
                // segments if iOS killed a previous process before it could stop.
                let jobs = try self.fm.contentsOfDirectory(at: self.root, includingPropertiesForKeys: nil)
                for dir in jobs where dir.lastPathComponent.hasPrefix("Recording-") {
                    let marker = dir.appendingPathComponent("ready")
                    guard !self.fm.fileExists(atPath: marker.path),
                          let files = try? self.fm.contentsOfDirectory(atPath: dir.path) else { continue }
                    if files.contains(where: { $0.hasSuffix(".mov") }) {
                        try? Data().write(to: marker, options: .atomic)
                    } else { try? self.fm.removeItem(at: dir) }
                }
                if self.full {
                    try self.fm.createDirectory(at: self.recording, withIntermediateDirectories: true)
                    try self.destination(self.recording)
                }
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                for var dir in [self.root, self.ring] { try? dir.setResourceValues(values) }
            } catch { self.fail("Storage unavailable"); return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(250))
            timer.setEventHandler { [weak self] in self?.poll() }
            self.timer = timer
            timer.resume()
        }
    }

    private func poll() {
        guard !stopped else { return }
        lock.lock()
        let slow = overloaded
        lock.unlock()
        if slow { fail("Storage couldn’t keep up. Recording stopped."); return }
        guard seconds > 0, fm.fileExists(atPath: request.path) else { return }
        try? fm.removeItem(at: request)
        saving = true
        update("Saving replay…")
        BroadcastMeter.shared.recoverAfterUpload()
    }

    func append(_ sample: CMSampleBuffer, video isVideo: Bool, key: Bool = false) {
        guard slots.wait(timeout: .now()) == .success else {
            lock.lock()
            overloaded = true
            lock.unlock()
            return
        }
        queue.async {
            defer { self.slots.signal() }
            guard !self.stopped else { return }
            autoreleasepool {
                if isVideo { self.writeVideo(sample, key) }
                else {
                    self.samples.append(sample)
                    // Audio can be ahead of reordered video. Bound the queue during capture gaps.
                    if self.samples.count > 64 { self.samples.removeFirst() }
                }
            }
        }
    }

    private func writeVideo(_ sample: CMSampleBuffer, _ key: Bool) {
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        guard pts.seconds.isFinite else { return }
        if key, writer != nil, saving || pts.seconds - start.seconds >= 1.5 {
            guard finishPart(end: pts) else { return }
            if saving { save() }
        }
        if writer == nil {
            guard key, let format = CMSampleBufferGetFormatDescription(sample) else { return }
            do {
                let free = try ring.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
                // Leave room to assemble a full movie without removing an earlier save.
                if let free, free < 200_000_000 + reserved {
                    fail("Low storage. Recording stopped."); return
                }
                serial += 1
                let url = ring.appendingPathComponent(String(format: "%09d.mov", serial))
                let out = try AVAssetWriter(outputURL: url, fileType: .mov)
                let v = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128000
                ])
                v.expectsMediaDataInRealTime = true
                a.expectsMediaDataInRealTime = true
                guard out.canAdd(v) else { fail("Video format unavailable"); return }
                out.add(v)
                guard out.canAdd(a) else { fail("Audio format unavailable"); return }
                out.add(a)
                guard out.startWriting() else { fail("Couldn’t open recording"); return }
                out.startSession(atSourceTime: pts)
                writer = out
                video = v
                audio = a
                start = pts
                latest = pts
                if serial == 1 { update(full ? "Recording" : "Buffering") }
            } catch { fail("Couldn’t open recording"); return }
        }
        guard let video, video.isReadyForMoreMediaData, video.append(sample) else {
            fail("Video writer stalled"); return
        }
        if pts > latest { latest = pts }
        let duration = CMSampleBufferGetDuration(sample)
        if duration.seconds.isFinite && duration.seconds > 0 { frameDuration = duration }
        // Keep the last few mixed audio buffers until the next keyframe is known.
        drainAudio(until: latest.seconds - 0.12)
    }

    private func drainAudio(until time: Double) {
        guard let audio else { return }
        while let sample = samples.first {
            let at = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if at >= time { break }
            if at >= start.seconds {
                guard audio.isReadyForMoreMediaData else { break }
                if !audio.append(sample) { fail("Couldn’t record audio"); return }
            }
            samples.removeFirst()
        }
    }

    private var reserved = 0
    private func finishPart(end: CMTime) -> Bool {
        guard let out = writer, end > start else { return false }
        drainAudio(until: end.seconds)
        guard !stopped else { return false }
        out.endSession(atSourceTime: end)
        video?.markAsFinished()
        audio?.markAsFinished()
        writer = nil
        video = nil
        audio = nil
        let finalized = DispatchSemaphore(value: 0)
        out.finishWriting { finalized.signal() }
        guard finalized.wait(timeout: .now() + 1) == .success, out.status == .completed else {
            fail("Couldn’t finalize recording"); return false
        }
        let file = out.outputURL
        do {
            if full {
                try fm.linkItem(at: file, to: recording.appendingPathComponent(file.lastPathComponent))
                reserved += (try file.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            }
            for expired in window.add(.init(file: file, start: start.seconds, end: end.seconds)) {
                try fm.removeItem(at: expired)
            }
            update()
            return true
        } catch { fail("Couldn’t store recording"); return false }
    }

    private func destination(_ dir: URL) throws {
        if photos { try Data().write(to: dir.appendingPathComponent("photos")) }
    }

    private func save() {
        saving = false
        guard !window.parts.isEmpty else { update("No video buffered yet"); return }
        let dir = root.appendingPathComponent("Replay-" + UUID().uuidString)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try destination(dir)
            for part in window.parts {
                try fm.linkItem(at: part.file, to: dir.appendingPathComponent(part.file.lastPathComponent))
            }
            try Data().write(to: dir.appendingPathComponent("ready"), options: .atomic)
            update("Replay captured · open Destinova to finish saving")
        } catch {
            try? fm.removeItem(at: dir)
            update("Replay save failed. Check free space.")
        }
    }

    private func fail(_ message: String) {
        writer?.cancelWriting()
        writer = nil
        if saving { save() }
        complete()
        update(message, failure: true)
    }

    private func complete() {
        stopped = true
        timer?.cancel()
        timer = nil
        samples.removeAll()
        if full, reserved > 0 {
            try? Data().write(to: recording.appendingPathComponent("ready"), options: .atomic)
            update("Recording complete · return to Destinova to save")
        } else if full { try? fm.removeItem(at: recording) }
        else if !failed && note == "Buffering" { update("Replay buffer stopped") }
        try? fm.removeItem(at: request)
        try? fm.removeItem(at: ring)
    }

    func stop() {
        let done = DispatchSemaphore(value: 0)
        queue.async {
            defer { done.signal() }
            guard !self.stopped else { return }
            self.poll()
            guard !self.stopped else { return }
            if self.writer != nil {
                let end = CMTimeAdd(self.latest, self.frameDuration)
                guard self.finishPart(end: end) else { return }
            }
            if self.saving { self.save() }
            self.complete()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}
#endif
