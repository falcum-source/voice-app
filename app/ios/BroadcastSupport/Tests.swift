for fps in [30, 60] {
    var clock = BroadcastCadence()
    let period = 1.0 / Double(fps)
    var last: Double?
    for i in 0..<18_000 {
        let jitter = i.isMultiple(of: 2) ? -0.002 : 0.002
        let input = 3_000_000 + Double(i) * period * 1.001 + jitter
        let output = clock.accept(input, fps: fps)!
        precondition(abs(output - input) < 0.005)
        if let last = last { precondition(abs(output - last - period) < 0.0006) }
        last = output
        if i.isMultiple(of: 120) { _ = clock.report() }
    }
    precondition(clock.accept(.nan, fps: fps) == nil)
    precondition(clock.accept(42, fps: fps) == nil)
    let resume = last! + 1.5
    precondition(clock.accept(resume, fps: fps) == resume)
    precondition(clock.accept(resume, fps: fps) == nil)
    let report = clock.report()
    precondition(report.contains("input gaps 1") && report.contains("timestamps 3"))
    precondition(clock.report().contains("timestamps 0"))
    var faster = BroadcastCadence()
    let kept = (0..<1200).compactMap { faster.accept(Double($0) * period / 2, fps: fps) }
    precondition(kept.count == 600)
}

let meter = BroadcastMeter.shared
meter.submit()
meter.submit()
meter.finish(success: true)
meter.mux(keyframe: true, time: 100, bytes: 3_000_000)
meter.mux(keyframe: true, time: 102, bytes: 3_000_000)
let report = meter.report(seconds: 2).text
precondition(report.contains("encoded 0.5 fps, RTMP 1.0 fps, video 24.0 Mbit/s"))
precondition(report.contains("pending 1 peak 2, last key interval 2.00"))
meter.finish(success: false)
precondition(meter.report(seconds: 2).text.contains("failed 1, encoder pending 0 peak 1"))
for offset in [-33, 0, 17, 100] {
    let frame = CMSampleBuffer(presentationTimeStamp: Stamp(seconds: 3_000_000 + Double(offset) / 1000),
                               decodeTimeStamp: Stamp(seconds: 3_000_000))
    precondition(getCompositionTime(frame) == Int32(offset))
}
print("Broadcast cadence, counters and RTMP timestamps passed")

var queue = BroadcastBacklog()
precondition(!queue.stalled(bytes: 6_500_000, bitrate: 24_000_000))
precondition(!queue.stalled(bytes: 6_200_000, bitrate: 24_000_000))
precondition(!queue.stalled(bytes: 500, bitrate: 24_000_000))
precondition(!queue.stalled(bytes: 6_500_000, bitrate: 24_000_000))
precondition(queue.stalled(bytes: 7_000_000, bitrate: 24_000_000))

var motion = ScreenMotion()
motion.sample { _, _ in 12 }
motion.sample { _, _ in 12 }
motion.sample { _, _ in 112 }
let movement = motion.report()
precondition(movement.contains("1/2") && movement.contains("50.0/255"))
motion.sample { _, _ in 112 }
precondition(motion.report().contains("1/1"))

meter.audio(125)
meter.mux(keyframe: true, time: 125, bytes: 100, pts: 125.04)
meter.mux(keyframe: false, time: 125.02, bytes: 300, pts: 125.02)
let clocks = meter.report(seconds: 2).text
precondition(clocks.contains("+40 ms") && clocks.contains("keyframes 25%"))
precondition(meter.report(seconds: 2).text.contains("A/V unavailable"))

var readings = (0...1800).map(String.init)
readings[9] += " | incident"
let compacted = compactBroadcast(readings)
precondition(compacted.count < 1500 && compacted[0] == "0" && compacted[1] == "1")
precondition(compacted.contains(readings[9]) && compacted.suffix(900) == readings.suffix(900))
print("Upload recovery, screen motion, A/V timing, bitrate allocation and history passed")

meter.audio(30)
meter.mux(keyframe: false, time: 30.3, bytes: 42, pts: 30.3)
precondition(meter.report(seconds: 2).issue)
precondition(!meter.report(seconds: 2).issue)

// The observed long gap should force a single keyframe. Ordinary 60 Hz
// jitter and the 83 ms gap in the badge animation should not create a burst.
precondition(!meter.forceKeyframe(at: 100))
precondition(!meter.forceKeyframe(at: 100.083))
precondition(meter.forceKeyframe(at: 100.966))
precondition(!meter.forceKeyframe(at: 100.983))
var upload = BroadcastBacklog()
for bytes: Int64 in [0, 1_502_208, 5_064_704, 7_750_656, 6_896_640, 0] {
    precondition(!upload.stalled(bytes: bytes, bitrate: 24_000_000))
    if upload.recovered { meter.recoverAfterUpload() }
}
precondition(upload.recovered)
precondition(!meter.forceKeyframe(at: 101.2))
precondition(!meter.forceKeyframe(at: 101.4))
precondition(!meter.forceKeyframe(at: 101.6))
precondition(!meter.forceKeyframe(at: 101.7))
meter.recoverAfterUpload()
precondition(meter.forceKeyframe(at: 101.75))
precondition(!meter.forceKeyframe(at: 101.767))
precondition(!upload.stalled(bytes: 0, bitrate: 24_000_000) && !upload.recovered)

var game = ScreenMotion()
game.sample { _, _ in 10 }
game.sample { _, _ in 240 }
precondition(!game.moving)
for _ in 0..<20 { game.sample { _, _ in 240 } }
for n in 0..<15 { game.sample { _, _ in n.isMultiple(of: 2) ? 228 : 240 } }
precondition(game.moving)
_ = game.report()
game.sample { _, _ in 228 }
precondition(game.moving)
for _ in 0..<12 { game.sample { _, _ in 228 } }
precondition(!game.moving)
print("Motion hysteresis and build 1839 capture and upload trace passed")


let sample = CMSampleBuffer(presentationTimeStamp: Stamp(seconds: 4), decodeTimeStamp: Stamp(seconds: 3.9))
var copies = 0
meter.setVideoTap { frame, key in
    precondition(key && frame.presentationTimeStamp == sample.presentationTimeStamp)
    copies += 1
}
meter.copyVideo(sample, keyframe: true)
meter.setVideoTap(nil)
meter.copyVideo(sample, keyframe: false)
precondition(copies == 1)
print("Video comparison tap passed")

// Exercise the actual on-disk retention primitive. A saved replay and a full
// recording must both outlive deletion of the rolling buffer.
func testReplay() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: dir) }
    for duration in [0, 15, 30, 60, 120, 180, 300, 600] {
        var window = ReplayWindow(duration: Double(duration))
        var previous = 0.0
        for n in 1...400 {
            let time = previous + (n.isMultiple(of: 3) ? 1.75 : 2)
            let file = dir.appendingPathComponent("part-\(duration)-\(n)")
            if duration == 15 { try Data([UInt8(n % 256)]).write(to: file) }
            if duration == 15 && n == 1 {
                try fm.linkItem(at: file, to: dir.appendingPathComponent("full"))
            }
            for expired in window.add(.init(file: file, start: previous, end: time)) {
                if duration == 15 { try fm.removeItem(at: expired) }
            }
            if duration == 15 && n == 6 {
                for part in window.parts {
                    try fm.linkItem(at: part.file, to: dir.appendingPathComponent("saved-" + part.file.lastPathComponent))
                }
            }
            precondition(window.seconds == min(duration, Int(time)))
            if duration == 0 { precondition(window.parts.isEmpty) }
            else {
                precondition(window.parts.first!.end > time - Double(duration))
                precondition(window.parts.first!.start <= max(0, time - Double(duration)))
            }
            previous = time
        }
    }
    let full = try Data(contentsOf: dir.appendingPathComponent("full"))
    let saved = try Data(contentsOf: dir.appendingPathComponent("saved-part-15-1"))
    precondition(full == saved && saved == Data([1]))
    precondition(!fm.fileExists(atPath: dir.appendingPathComponent("part-15-1").path))
}
try testReplay()
print("Replay durations, keyframe boundaries, disk eviction and simultaneous saves passed")
