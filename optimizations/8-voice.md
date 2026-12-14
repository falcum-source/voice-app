# 8. Screen sharing and voice startup

## Changes

- [Voice passes](../app/lib/voice_pass_cache.dart) now share in-flight warm-up requests with a join. Each join consumes its cached pass. Changing account, server or device isolates credentials, and a failed warm-up allows a fresh request.
- [Screen sharing](../app/lib/voice.dart) starts Windows sender capability discovery alongside capture. Reuse an advertised H.264 fallback and retry failed capability queries on the next share. Continue to require server and viewer compatibility and verify that the hardware encoder actually starts.
- Skip full sender statistics when WebRTC suspends all outgoing video layers. This avoids inferring viewer count from clients that may never announce themselves.
- [Traffic adaptation](../app/lib/screen_adaptation.dart) examines counters the app already receives. Three sustained full-layer readings at 6% or higher loss, with at least 100 packets per reading, activate the temporary quality cap from [area 3](3-voice.md). Tiny samples, counter resets and missing loss reports do not count as high loss.
- After three low-motion readings (at most five frames per second, under 150 kbit/s, no reported CPU or bandwidth constraint), cap automatic desktop sharing at 30 fps. A motion reading releases the cap. This leaves camera feeds, manual bitrate choices and screen capture itself unchanged.
- Limit iPhone sender FPS to 24 under serious heat and 15 under critical heat. Cooling restores normal limits. This keeps the original frame dimensions and hardware codec.

## Validation and limitations

Dart analysis passed. Six [regression tests](../app/test/voice_efficiency_test.dart) passed, covering duplicate requests, invalidation, retry, account changes, static detection, thermal ceilings, packet loss and recovery. No real GPU selection, battery or thermal measurements were possible here. The static heuristic only runs on senders reporting frame rate and an explicit absence of constraints. It does not inspect pixels, and motion may take up to the next normal five-second check to restore the full frame rate. Real calls should be checked for screen quality while scrolling after a static desktop, hard drops and viewer joins.
