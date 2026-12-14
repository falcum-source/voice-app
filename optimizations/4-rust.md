# 4. Rust and image processing

The shared-palette GIF uploader now compresses palette indices with Rust LZW on native and browser builds. Dart still trains the palette and writes the GIF container. Existing native libraries, missing WebAssembly, small frames and frames larger than 8,388,608 pixels use the image package. A rejected operation restarts the encoding through that fallback. GIF palette comparison now reads the decoder’s colour tables directly, avoiding a second decompression pass.

## Local measurements

Linux Dart VM with an optimized native Rust library. Each animation has 12 frames of 320 × 180 pixels. These medians cover seven runs of palette mapping and GIF encoding. Both versions use the same Rust mapper. Timings exclude decode, palette training, network transfers and rendering.

| Synthetic animation | Previous encoder | Rust compression |
| --- | ---: | ---: |
| Repeating bands | 15.0 ms | 8.9 ms |
| Random grayscale with transparency | 49.1 ms | 23.3 ms |

Both outputs matched byte for byte. Additional random-index checks covered single pixels, 254–257 pixels around the first code width transition, and up to 500,000 pixels through dictionary resets. The shared core tests cover the native bridge and browser WebAssembly.

## Audio

Android call screen sharing already uses Rust for playback resampling. For live broadcasts the 48 kHz mono microphone tap now copies directly into the ring, splitting once on wrap. This removes redundant interpolation and avoids a new JNI crossing every 10 ms. Other input rates keep the Kotlin interpolator. Android device profiling, including microphone changes during calls, is still needed. The iPhone broadcast and server notification reviews are separate.

## iPhone broadcast video

Keep Swift in the extension for now. Regular call screen sharing uses ReplayKit and Core Image in [SampleUploader.swift](../app/ios/Broadcast/SampleUploader.swift). The I420 conversion under discussion is for software-decoded camera overlays in [SampleHandler.swift](../app/ios/Broadcast/SampleHandler.swift). WebRTC native pixel buffers already skip this conversion.

The Swift fallback now fetches each plane pointer once and copies contiguous luma in one call. It validates plane heights, strides and the buffer lock before writing. When conversion runs, the camera report logs its frequency and mean time under the Broadcast category. This includes WebRTC conversion and buffer allocation. It does not record frame content.

Run `bash native/test/camera.sh` from `app/` on a Mac with Swift and Rust installed. It extracts the production Swift copy loop, checks both implementations against reference pixels including untouched padding, and times identical frames. On Linux only the standalone Rust candidate runs. In one local x86-64 run the median Rust copy took 91 µs at 720p and 238 µs at padded 1080p. These numbers cannot predict iPhone performance. The benchmark excludes allocation, rotation and encoding.

Before linking Rust into the extension, measure the share of frames using this path and compare sustained frame time, peak extension memory, orientation and power on an iPhone. If most frames arrive as native buffers, prioritize the actual capture and encoding costs. The Rust candidate is test-only.
