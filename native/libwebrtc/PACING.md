# Encoder pacing trial

Only the Windows library workflow with tag `webrtc-win-encoder-pacing` applies
`pacing.patch` after the regular patches. Package it with the test app's
`webrtc_trial` input. Leave `webrtc` blank so Usual stays unchanged.

To reproduce the encoder tests on Linux use a fresh checkout of the SDK
commit pinned in the workflow and run from this directory:

    python apply.py /path/to/libwebrtc
    python pacing.py /path/to/libwebrtc
    python test_pacing.py /path/to/libwebrtc

The harness runs the generated event and rate logic with a simulated device.
It does not exercise Media Foundation, NVENC or the network.

## Trial checks

1. On the same sender and viewer, record five minutes of the same game at
   1080p60 with Usual, then select the trial in Settings → Performance and
   restart. Repeat with the same bitrate. Run H.265 and AV1 separately.
2. Record both endpoints. Compare capture FPS, outgoing FPS, samples under 50,
   keyframe and request counter deltas, viewer freezes and game frame times.
   Check the actual codec and hardware encoder in each report.
3. Join late, leave and rejoin, then test recovery from brief network loss.
   Reject the trial if the viewer stays black or cannot recover. Hardware may
   insert keyframes at startup, at rate changes, or if it rejects infinite GOP.
   A rejected infinite GOP request falls back to 3,600 frames where supported.
4. Test RTMP independently. Use a private test destination. Check Android
   bitrate on static content, during congestion and after recovery. On iOS
   compare input and composed frames on a high-refresh screen at 30 and 60 fps.
   Both RTMP senders retain two-second keyframes. The iOS streaming code
   requires the HaishinKit-enabled build.
