import Foundation

/// Match PhoneCallHeat and the sender's frame limits. Only sample the
/// OS once a second, even if ReplayKit supplies 120 frames per second.
struct ScreenShareThermals {
    private var nextCheck = -TimeInterval.infinity
    private var coolSince: TimeInterval?
    private var fps = 30

    mutating func limit(at now: TimeInterval, heat: () -> Int) -> Int {
        if now < nextCheck - 1 { self = ScreenShareThermals() }
        guard now >= nextCheck else { return fps }
        nextCheck = now + 1
        let level = heat()
        if level > 0 {
            coolSince = nil
            fps = level >= 3 ? 15 : level == 2 ? 20 : 24
        } else if fps < 30 {
            let since = coolSince ?? now
            coolSince = since
            fps = now - since < 60 ? 24 : 30
        }
        return fps
    }
}

/// Pace the call's ReplayKit frames against a steady deadline. Requiring a
/// whole frame interval from the last arrival would turn 24 fps into 15 on
/// a 30 Hz source. Allow a little jitter but don't catch up after a stall.
struct ScreenShareCadence {
    private var last: TimeInterval?
    private var next = 0.0
    private var rate = 0

    mutating func accept(_ now: TimeInterval, fps: Int) -> Bool {
        guard now.isFinite, fps > 0 else { return false }
        if let last, now < last { self = ScreenShareCadence() }
        let period = 1.0 / Double(fps)
        if fps != rate {
            rate = fps
            next = last.map { $0 + period } ?? now
        }
        guard now + 0.003 >= next else { return false }
        if let last, now - last < period / 2 { return false }
        next = (now - next >= period ? now : next) + period
        last = now
        return true
    }
}

/// FlutterSocketConnectionFrameReader accepts an HTTP response split into
/// 10 KiB socket writes. Pack only the first chunk and borrow the remaining
/// JPEG bytes directly from Core Image's Data.
struct ScreenPacket {
    static let chunkSize = 10 * 1024
    private let first: Data
    private let rest: Data

    // Fit both sides inside 1080p *before* encoding. Limiting only the
    // long side still produced 1920x1440 frames on a 4:3 iPad. Keep even
    // dimensions and a fixed scale through heat changes (native H.264).
    static func dimensions(_ width: Int, _ height: Int) -> (Int, Int) {
        let scale = min(1.0, 1920.0 / Double(max(width, height)), 1080.0 / Double(min(width, height)))
        return (max(2, Int(Double(width) * scale) & ~1), max(2, Int(Double(height) * scale) & ~1))
    }

    init(jpeg: Data, width: Int, height: Int, orientation: UInt) {
        let header = "HTTP/1.1 200 OK\r\nContent-Length: \(jpeg.count)\r\n" +
            "Buffer-Width: \(width)\r\nBuffer-Height: \(height)\r\nBuffer-Orientation: \(orientation)\r\n\r\n"
        let prefix = min(jpeg.count, Self.chunkSize - header.utf8.count)
        var chunk = Data(capacity: header.utf8.count + prefix)
        chunk.append(contentsOf: header.utf8)
        if prefix == jpeg.count {
            chunk.append(jpeg)
            rest = Data()
        } else {
            chunk.append(jpeg.prefix(prefix))
            rest = jpeg.dropFirst(prefix)
        }
        first = chunk
    }

    var count: Int { first.count + rest.count }

    /// The caller advances only by the actual write count, including short
    /// writes that leave the socket partway through the header.
    func write(from offset: Int, using send: (UnsafePointer<UInt8>, Int) -> Int) -> Int {
        guard offset >= 0, offset < count else { return 0 }
        let data = offset < first.count ? first : rest
        let start = offset < first.count ? offset : offset - first.count
        let length = min(data.count - start, Self.chunkSize)
        return data.withUnsafeBytes { bytes in
            send(bytes.bindMemory(to: UInt8.self).baseAddress! + start, length)
        }
    }
}
