// Decodes one ReplayKit frame, an sRGB JPEG (SampleUploader.swift), into a BGRA picture. The CPU does it: the app may be
// in the background (e.g. sharing a game), where it can't count on being able to give the GPU work.
//
// Core Image by default takes every pixel to its own linear colours and back, though they're sRGB at both ends, and
// each frame got a new picture of about 7 MB. `light` leaves out both: no conversion, and one picture used again until
// the screen changes size. ios-webrtc-detach-fix.sh turns it on only if frame_image_test.m, run on the Mac that
// builds the app, finds the same picture either way.
static CIContext *screenFrameContext(BOOL light) {
  if (!light) return [[CIContext alloc] initWithOptions:@{kCIContextUseSoftwareRenderer: @YES}];
  return [[CIContext alloc] initWithOptions:@{
    kCIContextUseSoftwareRenderer: @YES,
    kCIContextWorkingColorSpace: NSNull.null,
    kCIContextOutputColorSpace: NSNull.null,
  }];
}

// Returns NO for a frame to skip. The caller owns *picture (NULL at first), and is done with it before the next frame.
static BOOL drawScreenFrame(CIContext *context, BOOL light, NSData *jpeg, size_t width, size_t height,
                            CVPixelBufferRef *picture) {
  CIImage *image = [CIImage imageWithData:jpeg options:light ? @{kCIImageColorSpace: NSNull.null} : @{}];
  if (!image) return NO;
  if (!light || !*picture || CVPixelBufferGetWidth(*picture) != width || CVPixelBufferGetHeight(*picture) != height) {
    CVPixelBufferRelease(*picture);
    *picture = NULL;
    if (CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, NULL, picture) !=
        kCVReturnSuccess) {
      NSLog(@"CVPixelBufferCreate failed");
      *picture = NULL;
      return NO;
    }
  }
  CVPixelBufferLockBaseAddress(*picture, 0);
  if (light) {
    // All of it, so nothing of the last frame stays where this one is smaller.
    [context render:image toCVPixelBuffer:*picture bounds:CGRectMake(0, 0, width, height) colorSpace:NULL];
  } else {
    [context render:image toCVPixelBuffer:*picture];
  }
  CVPixelBufferUnlockBaseAddress(*picture, 0);
  return YES;
}
