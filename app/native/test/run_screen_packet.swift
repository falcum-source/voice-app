import Foundation

@main
struct CheckScreenPacket {
    static func main() {
        for hz in [30, 60, 120] {
            var cadence = ScreenShareCadence()
            var tick = 0
            for fps in [30, 24, 15, 24, 30] {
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
            precondition(cadence.accept(400, fps: 30))
            precondition(!cadence.accept(400.008, fps: 30))
            precondition(cadence.accept(400.033, fps: 30))
        }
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
        print("Screen packet: headers, JPEG contents and short writes match")
    }
}
