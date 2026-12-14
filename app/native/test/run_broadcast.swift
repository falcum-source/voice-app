// Host-side parity for ReplayKit PCM conversion, frame boundaries and gain.
import DestinovaBroadcastAudio

let rates = [8000.0, 16000, 22050, 32000, 44100, 48000, 96000]
var ring = [Float](repeating: 0, count: 48000)
var expected = ring
var written: UInt64 = 47990
var phase = 0.0, cursor = -1.0
var last: Float = 0
var seed: UInt32 = 31
var total = 0
func clip(_ v: Float) -> Int16 {
    v.isFinite ? Int16(max(-32768, min(32767, v))) : 0
}
func hermite(_ y0: Float, _ y1: Float, _ y2: Float, _ y3: Float, _ f: Float) -> Float {
    let c1 = 0.5 * (y2 - y0)
    let c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3
    let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
    return ((c3 * f + c2) * f + c1) * f + y1
}
// The microphone is one stream across packets: the fraction and the last three samples carried over.
var micPhase = 0.0
var micHistory = [Float](repeating: 0, count: 3)
var resumed = 0, dry = 0, skipped = 0

for packet in 0..<420 {
    let count = 1 + Int(seed % 991)
    let step = rates[packet % rates.count] / 48000
    let floating = packet & 1 != 0, big = packet & 2 != 0
    let stereo = packet & 4 != 0, planar = packet & 8 != 0
    let width = floating ? 4 : 2
    let stride = stereo && !planar ? width * 2 : width
    let rightOffset = planar ? count * width : width
    // Include unaligned channels, as the Swift fallback uses loadUnaligned.
    var bytes = [UInt8](repeating: 0, count: count * width * 2 + 1)
    var left = [Float](), right = [Float]()
    bytes.withUnsafeMutableBytes { raw in
        func put(_ at: Int) -> Float {
            seed = seed &* 1664525 &+ 1013904223
            if floating {
                let v = Float(Int32(bitPattern: seed)) / 1073741824
                raw.storeBytes(of: big ? v.bitPattern.bigEndian : v.bitPattern, toByteOffset: at, as: UInt32.self)
                return v * 32768
            }
            let v = Int16(truncatingIfNeeded: seed)
            raw.storeBytes(of: big ? v.bigEndian : v, toByteOffset: at, as: Int16.self)
            return Float(v)
        }
        for i in 0..<count {
            let at = 1 + i * stride
            left.append(put(at))
            right.append(stereo ? put(at + rightOffset) : left[i])
        }
    }
    let mono = zip(left, right).map { ($0 + $1) * 0.5 }
    bytes.withUnsafeBufferPointer { raw in
        let first = raw.baseAddress! + 1
        var pcm = BroadcastPCM(left: first, right: stereo ? first + rightOffset : nil,
                               stride: stride, frames: count, floating: floating ? 1 : 0, bigEndian: big ? 1 : 0)
        let rate = UInt32(rates[packet % rates.count])
        let channels = stereo ? 2 : 1
        let size = 10 + count * channels * 2
        var message = [UInt8](repeating: 0, count: size)
        precondition(broadcast_link(&pcm, rate, &message, size - 1) == 0)
        precondition(broadcast_link(&pcm, rate, &message, size) == size)
        message.withUnsafeBytes { wire in
            precondition(wire[0] == 2 && wire[9] == channels)
            precondition(wire.loadUnaligned(fromByteOffset: 1, as: UInt32.self).bigEndian == size - 5)
            precondition(wire.loadUnaligned(fromByteOffset: 5, as: UInt32.self).bigEndian == rate)
            for i in 0..<count {
                for c in 0..<channels {
                    let v = c == 0 ? left[i] : right[i]
                    let at = 10 + (i * channels + c) * 2
                    let sample = wire.loadUnaligned(fromByteOffset: at, as: Int16.self).littleEndian
                    precondition(sample == clip(floating ? v / 32768 * 32767 : v))
                }
            }
        }
        var t = phase, end = written
        while t < Double(count) {
            let i = Int(t), f = Float(t - Double(i))
            let a = i == 0 ? last : mono[i - 1]
            expected[Int(end % 48000)] = a + (mono[i] - a) * f
            end += 1
            t += step
        }
        written = broadcast_write(&pcm, &ring, written, step, &phase, &last)
        precondition(written == end && last == mono.last! && phase == t - Double(count))
        precondition(expected == ring)

        // Split a packet across multiple RNNoise frames or a ring wrap.
        var position = micPhase
        t = micPhase
        func stream(_ k: Int) -> Float { k < 0 ? micHistory[3 + k] : mono[k] }
        var block = [Float](repeating: 0, count: 480)
        repeat {
            let n = broadcast_mic(&pcm, &block, 480, &position, step, micHistory)
            for k in 0..<n {
                let i = Int(t), f = Float(t - Double(i))
                precondition(block[k] == hermite(stream(i - 3), stream(i - 2), stream(i - 1), stream(i), f))
                t += step
            }
            precondition(t == position && (n == 480 || t >= Double(count)))
        } while t < Double(count)
        micPhase = max(0, t - Double(count))
        var kept = micHistory
        for i in max(0, count - 3)..<count { kept = [kept[1], kept[2], mono[i]] }
        broadcast_mic_done(&pcm, &micHistory)
        precondition(micHistory == kept)

        // The voice is read `cushion` behind the ring's end; a negative cursor is waiting for that to fill.
        var output = [Int16](repeating: 0, count: count * 2)
        let sound = Float(packet % 9) / 4, voice = Float(packet % 7) / 3
        let active = packet % 5 != 0
        let cushion = Double(960 * (packet % 4))
        let was = cursor
        var waiting = cursor < 0
        t = waiting ? -cursor - 1 : cursor
        if active {
            if t > Double(end) || Double(end) - t > cushion + 9600 {
                t = max(0, Double(end) - cushion)
                waiting = true
                skipped += 1
            }
            if waiting && Double(end) - t >= cushion {
                waiting = false
                resumed += 1
            }
        }
        cursor = ring.withUnsafeBufferPointer { r in
            broadcast_mix(&pcm, &output, active ? r.baseAddress : nil, written, cursor, 1 / step, sound, voice, cushion)
        }
        for i in 0..<count {
            var v: Float = 0
            if active && !waiting {
                if t + 2 < Double(end) {
                    let k = Int(t), f = Float(t - Double(k))
                    v = hermite(expected[(k + 47999) % 48000], expected[k % 48000], expected[(k + 1) % 48000],
                                expected[(k + 2) % 48000], f) * voice
                    t += 1 / step
                } else {
                    waiting = true
                    dry += 1
                }
            }
            precondition(output[2 * i] == clip(left[i] * sound + v))
            precondition(output[2 * i + 1] == clip(right[i] * sound + v))
        }
        precondition(cursor == (active ? (waiting ? -t - 1 : t) : was))
    }
    total += count
}
precondition(resumed > 0 && dry > 0 && skipped > 0)
print("Broadcast: \(total) input frames match across \(rates.count) sample rates (the voice ran dry \(dry) times, skipped ahead \(skipped))")
