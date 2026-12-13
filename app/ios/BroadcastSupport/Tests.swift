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
let report = meter.report(seconds: 2)
precondition(report.contains("encoded 0.5 fps, RTMP 1.0 fps, video 24.0 Mbit/s"))
precondition(report.contains("pending 1 peak 2, last key interval 2.00"))
meter.finish(success: false)
precondition(meter.report(seconds: 2).contains("failed 1, encoder pending 0 peak 1"))
for offset in [-33, 0, 17, 100] {
    let frame = CMSampleBuffer(presentationTimeStamp: Stamp(seconds: 3_000_000 + Double(offset) / 1000),
                               decodeTimeStamp: Stamp(seconds: 3_000_000))
    precondition(getCompositionTime(frame) == Int32(offset))
}
print("Broadcast cadence, counters and RTMP timestamps passed")
