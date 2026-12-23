import Foundation

@main
struct CheckScreenPacket {
    static func main() {
        for hz in [30, 60, 120] {
            var cadence = ScreenShareCadence()
            var tick = 0
            for fps in [30, 24, 20, 15, 24, 30] {
                var accepted = 0
                for _ in 0..<(hz * 60) {
                    let jitter = tick.isMultiple(of: 2) ? 0.001 : -0.001
                    if cadence.accept(50 + Double(tick) / Double(hz) + jitter, fps: fps) {
                        accepted += 1
                    }
                    tick += 1
                }
                precondition(abs(accepted - fps * 60) <= 1, "\(hz) Hz to \(fps) fps sent \(accepted) frames")
            }
            // A paused or blocked writer mustn't send a burst on resume.
            precondition(cadence.accept(500, fps: 30))
            precondition(!cadence.accept(500.008, fps: 30))
            precondition(cadence.accept(500.033, fps: 30))
        }
        // No pictures while nobody watches, and the next sample as soon as somebody does.
        for hz in [20, 30, 60, 120] {
            var cadence = ScreenShareCadence()
            var viewers = ScreenShareViewers()
            var now = 50.0
            func sent(_ seconds: Double, _ limit: Int) -> Int {
                (0..<Int(seconds * Double(hz))).filter { _ in
                    now += 1 / Double(hz)
                    return cadence.accept(now, fps: viewers.limit(limit, at: now))
                }.count
            }
            let full = min(hz, 30)
            precondition(abs(sent(10, 30) - full * 10) <= 1)
            for _ in 0..<4 {
                viewers.nobody(at: now)
                precondition(sent(5, 30) == 0)
            }
            viewers.somebody(at: now)
            precondition(sent(1 / Double(hz), 30) == 1, "\(hz) Hz: the first sample waited")
            precondition(abs(sent(10, 30) - full * 10) <= 1)
            // Said once and then nothing more, as after a lost connection.
            viewers.nobody(at: now)
            precondition(sent(11.5, 30) == 0)
            _ = sent(1, 30)
            precondition(abs(sent(5, 30) - full * 5) <= 1)
            precondition(viewers.limit(15, at: now) == 15) // a hot phone's own limit stays
        }
        // The newest picture is only kept while nobody watches and two seconds after, and goes out again when
        // somebody comes unless the screen just sent one.
        var viewers = ScreenShareViewers()
        viewers.somebody(at: 10)
        precondition(!viewers.keepsNewest(at: 10) && !viewers.wantsNewest(at: 10))
        viewers.nobody(at: 20)
        precondition(viewers.keepsNewest(at: 20) && !viewers.wantsNewest(at: 20))
        viewers.sent(at: 24)
        viewers.somebody(at: 24.05)
        precondition(!viewers.wantsNewest(at: 24.05) && viewers.wantsNewest(at: 24.2))
        viewers.sent(at: 24.2)
        viewers.somebody(at: 24.5) // said again once the server has asked for the picture
        precondition(viewers.keepsNewest(at: 24.5) && viewers.wantsNewest(at: 24.5))
        viewers.somebody(at: 26)
        precondition(!viewers.keepsNewest(at: 26.05) && !viewers.wantsNewest(at: 26.05))
        // Also when "nobody" had already stopped counting, on a screen that hasn't moved since.
        viewers.nobody(at: 30)
        precondition(!viewers.keepsNewest(at: 42))
        viewers.somebody(at: 50)
        precondition(viewers.wantsNewest(at: 50))

        var limits = ScreenShareThermals()
        for (heat, fps) in [30, 24, 20, 15].enumerated() {
            var checks = 0
            for i in 0..<1200 {
                let t = Double(heat * 10) + Double(i) / 120
                let rate = limits.limit(at: t) { checks += 1; return heat }
                precondition(rate == fps)
            }
            precondition(checks == 10)
        }
        // An uninterrupted minute of normal readings before 30 fps.
        precondition(limits.limit(at: 40) { 0 } == 24)
        precondition(limits.limit(at: 99) { 1 } == 24)
        precondition(limits.limit(at: 100) { 0 } == 24)
        precondition(limits.limit(at: 159) { 0 } == 24)
        precondition(limits.limit(at: 160) { 0 } == 30)
        precondition(limits.limit(at: 1) { 2 } == 20)
        precondition(ScreenPacket.dimensions(2048, 1536) == (1440, 1080))
        precondition(ScreenPacket.dimensions(1536, 2048) == (1080, 1440))
        precondition(ScreenPacket.dimensions(2796, 1290) == (1920, 884))
        precondition(ScreenPacket.dimensions(721, 1279) == (720, 1278))
        precondition(ScreenPacket.dimensions(1920, 1080) == (1920, 1080))
        for size in [1, 200, 10130, 10140, 10240, 10241, 20480, 512000, 1048576] {
            var bytes = Data((0..<(size + 7)).map { UInt8(truncatingIfNeeded: $0) })
            bytes.removeFirst(7) // nonzero Data.startIndex
            let packet = ScreenPacket(jpeg: bytes, width: 1920, height: 1080, orientation: 6)
            let header = "HTTP/1.1 200 OK\r\nContent-Length: \(size)\r\nBuffer-Width: 1920\r\n" +
                         "Buffer-Height: 1080\r\nBuffer-Orientation: 6\r\n\r\n"
            for partial in [true, false] {
                var sent = Data()
                var calls = 0
                while sent.count < packet.count {
                    let before = sent.count
                    let wrote = packet.write(from: before) { p, n in
                        precondition(n > 0 && n <= 10240)
                        let actual = partial ? min(n, [1, 0, 3, 4095, 8000][calls % 5]) : n
                        sent.append(p, count: actual)
                        return actual
                    }
                    precondition(sent.count == before + wrote)
                    calls += 1
                }
                if !partial { precondition(calls == (packet.count + 10239) / 10240) }
                precondition(sent == Data(header.utf8) + bytes)
                precondition(packet.write(from: packet.count) { _, _ in fatalError() } == 0)
            }
        }
        print("Screen packet: headers, JPEG contents, short writes and the rate without viewers match")
    }
}
