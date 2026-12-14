"""Local changes for the Broadcast target's pinned HaishinKit 1.9.9 pod."""
from pathlib import Path
import sys

sources = Path(sys.argv[1]) / "Sources"


def edit(file, before, after):
    path = sources / (file + ".swift")
    text = path.read_text()
    if after in text:
        return
    if text.count(before) != 1:
        raise RuntimeError(f"Review Destinova patch for {file} before upgrading HaishinKit")
    path.chmod(path.stat().st_mode | 0o200)
    path.write_text(text.replace(before, after))


# stream.frameRate only sets the capture rate and RTMP metadata in this release.
edit("Codec/VideoCodecSettings", "public var frameInterval: Double = 0.0",
     "public var frameInterval: Double = 0.0\n    public var broadcastFPS: Int?")
edit("Codec/VideoCodecSettings",
     "(codec.expectedFrameRate <= 30) ? codec.expectedFrameRate : 0",
     "broadcastFPS.map { Double($0) } ?? codec.expectedFrameRate")
edit("Codec/VideoCodecSettings", "return !(videoSize == rhs.videoSize &&",
     "return !(broadcastFPS == rhs.broadcastFPS && videoSize == rhs.videoSize &&")

# Optional preference, separate from required properties so unsupported devices can still stream.
edit("Codec/VTSessionMode", "status = session.prepareToEncodeFrames()", """if #available(iOS 14.0, *), videoCodec.settings.broadcastFPS == 60,
               videoCodec.settings.format == .hevc {
                let result = VTSessionSetProperty(session,
                    key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanFalse)
                BroadcastMeter.shared.preference(result == noErr)
            }
            status = session.prepareToEncodeFrames()""")

# Upgrade cached pods too. Do not add a second counter when running pod install again.
queue = "public var broadcastQueueBytes: Int64 { socket?.queueBytesOut.value ?? 0 }"
edit("RTMP/RTMPConnection", "public var totalBytesOut: Int64 {",
     queue + "\n    public var totalBytesOut: Int64 {")
edit("RTMP/RTMPConnection", queue,
     """public func disconnectStalledBroadcast(threshold: Int64) {
        (socket as? RTMPNWSocket)?.recoverBroadcast(threshold: threshold)
    }
    """ + queue)
edit("RTMP/RTMPNWSocket", "func close(isDisconnected: Bool) {",
     """func recoverBroadcast(threshold: Int64) {
        networkQueue.async { [weak self] in
            guard let self, self.connected, self.queueBytesOut.value >= threshold else { return }
            self.close(isDisconnected: true)
        }
    }

    func close(isDisconnected: Bool) {""")
mux = "BroadcastMeter.shared.mux(keyframe: keyframe, time: decodeTimeStamp.seconds"
previous = next((line.strip() for line in (sources / "RTMP/RTMPMuxer.swift").read_text().splitlines()
                 if line.strip().startswith(mux)), None)
hook = mux + ", bytes: data.count, pts: sampleBuffer.presentationTimeStamp.seconds)"
if previous:
    edit("RTMP/RTMPMuxer", previous, hook)
else:
    edit("RTMP/RTMPMuxer", "stream.frameCount += 1", "stream.frameCount += 1\n            " + hook)
edit("Codec/VideoCodec", "_ = session?.encodeFrame(",
     """guard let encoder = session else { return }
        let meter = BroadcastMeter.shared
        meter.submit()
        let result = encoder.encodeFrame(""")
edit("Codec/VideoCodec", "guard let sampleBuffer, status == noErr else {",
     """meter.finish(success: status == noErr && sampleBuffer != nil)
            guard let sampleBuffer, status == noErr else {""")
edit("Codec/VideoCodec", """delegate?.videoCodec(self, didOutput: sampleBuffer)
        }
    }

    func append(_ sampleBuffer""",
     """delegate?.videoCodec(self, didOutput: sampleBuffer)
        }
        if result != noErr { meter.finish(success: false) }
    }

    func append(_ sampleBuffer""")

# Include the meter in an existing compilation unit, including on repeated pod installs.
path = sources / "Codec/VideoCodec.swift"
marker = "\n// Destinova broadcast diagnostics\n"
updated = path.read_text().split(marker)[0] + marker + Path(__file__).with_name("Meter.swift").read_text()
if updated != path.read_text():
    path.chmod(path.stat().st_mode | 0o200)
    path.write_text(updated)

# Enhanced RTMP composition time is signed PTS minus DTS for the same frame.
# Using the previous frame's DTS leaks capture jitter into display timing and
# can overflow Int32 on the first frame when ReplayKit uses system uptime.
edit("RTMP/RTMPTimestamp", """let compositionTime = (sampleBuffer.presentationTimeStamp + kRTMPTimestamp_compositiionTimeOffset).seconds - updatedAt
        return Int32(compositionTime * 1000)""",
     """let delta = sampleBuffer.presentationTimeStamp.seconds - sampleBuffer.decodeTimeStamp.seconds
        guard delta.isFinite else { return 0 }
        return Int32(max(-8388608.0, min(8388607.0, (delta * 1000).rounded())))""")

# Compare the actual media clocks at the muxer, after audio resampling and encoding.
edit("RTMP/RTMPMuxer", "let timedelta = try audioTimestamp.update(when)",
     """let timedelta = try audioTimestamp.update(when)
            if when.isHostTimeValid { BroadcastMeter.shared.audio(when.seconds) }""")

# Feed the optional local comparison writer the compressed samples accepted by the muxer.
edit("RTMP/RTMPMuxer", "stream.frameCount += 1", """stream.frameCount += 1
            BroadcastMeter.shared.copyVideo(sampleBuffer, keyframe: keyframe)""")

# Force a clean random access point on the first frame after a capture interruption.
edit("Extension/VTCompressionSession+Extension", "frameProperties: nil,",
     """frameProperties: BroadcastMeter.shared.forceKeyframe(at: presentationTimeStamp.seconds)
                ? [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary : nil,""")

# One network submission per encoded sample, preserving RTMP continuation headers.
# Avoid holding a completion closure and atomic queue updates for each 8 KB chunk.
edit("RTMP/RTMPNWSocket", """for i in 0..<chunks.count - 1 {
            doOutput(data: chunks[i])
        }
        doOutput(data: chunks.last!)""", """if chunks.count == 1 {
            doOutput(data: chunks[0])
        } else {
            var packet = Data(capacity: chunks.reduce(0) { $0 + $1.count })
            for part in chunks { packet.append(part) }
            doOutput(data: packet)
        }""")

# Standalone capture uses the same VideoToolbox session and no network session.
# Only the video codec is needed. The recorder takes mixed PCM from ReplayKit.
edit("RTMP/RTMPStream", "private weak var connection: RTMPConnection?", """private weak var connection: RTMPConnection?
    public private(set) var localCapture = false
    public func startLocalCapture() {
        localCapture = true
        mixer.videoIO.startRunning()
    }
    public func stopLocalCapture() {
        mixer.videoIO.stopRunning()
    }""")
edit("RTMP/RTMPMuxer", "func append(_ sampleBuffer: CMSampleBuffer) {",
     """func append(_ sampleBuffer: CMSampleBuffer) {
        if stream?.localCapture == true {
            BroadcastMeter.shared.copyVideo(sampleBuffer, keyframe: !sampleBuffer.isNotSync)
            return
        }""")
