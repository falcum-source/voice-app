// macOS: clang -fobjc-arc frame_image_test.m -framework Foundation -framework CoreGraphics -framework CoreImage \
//   -framework CoreVideo -framework ImageIO -o /tmp/image-test && /tmp/image-test
#import <CoreImage/CoreImage.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <stdio.h>
#include <stdlib.h>
#include "FrameImage.h"

static void check(BOOL passed, const char *what) {
  if (passed) return;
  printf("Screen frame pictures: %s\n", what);
  exit(1);
}

// Greys, each saturated colour and mixes of them, all from dark to light, as the extension sends them.
static NSData *frame(CGColorSpaceRef sRGB, size_t width, size_t height) {
  NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
  UInt8 *at = pixels.mutableBytes;
  for (size_t y = 0; y < height; y++) {
    size_t band = y * 8 / height;
    UInt8 mix = (UInt8)(y * 8 * 255 / height % 256);
    for (size_t x = 0; x < width; x++, at += 4) {
      UInt8 level = (UInt8)(x * 255 / (width - 1));
      at[0] = band & 1 ? level : band ? mix : level;
      at[1] = band & 2 ? level : band ? 0 : level;
      at[2] = band & 4 ? level : band ? 255 - mix : level;
      at[3] = 255;
    }
  }
  CIImage *image = [CIImage imageWithBitmapData:pixels
                                    bytesPerRow:width * 4
                                           size:CGSizeMake(width, height)
                                         format:kCIFormatBGRA8
                                     colorSpace:sRGB];
  CIContext *context = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @YES}];
  NSData *jpeg = [context
      JPEGRepresentationOfImage:image
                     colorSpace:sRGB
                        options:@{(__bridge CIImageRepresentationOption)kCGImageDestinationLossyCompressionQuality: @0.7}];
  check(jpeg.length > 0, "no JPEG to test with");
  return jpeg;
}

// The largest difference of any colour of any pixel. `range` is how far the first picture's colours lie apart.
static int difference(CVPixelBufferRef a, CVPixelBufferRef b, int *range) {
  CVPixelBufferLockBaseAddress(a, kCVPixelBufferLock_ReadOnly);
  CVPixelBufferLockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  int most = 0, low = 255, high = 0;
  for (size_t y = 0; y < CVPixelBufferGetHeight(a); y++) {
    const UInt8 *one = (const UInt8 *)CVPixelBufferGetBaseAddress(a) + y * CVPixelBufferGetBytesPerRow(a);
    const UInt8 *two = (const UInt8 *)CVPixelBufferGetBaseAddress(b) + y * CVPixelBufferGetBytesPerRow(b);
    for (size_t x = 0; x < CVPixelBufferGetWidth(a) * 4; x++) {
      int apart = abs(one[x] - two[x]);
      if (apart > most) most = apart;
      if (x % 4 == 3) continue;
      if (one[x] < low) low = one[x];
      if (one[x] > high) high = one[x];
    }
  }
  CVPixelBufferUnlockBaseAddress(b, kCVPixelBufferLock_ReadOnly);
  CVPixelBufferUnlockBaseAddress(a, kCVPixelBufferLock_ReadOnly);
  *range = high - low;
  return most;
}

int main(void) {
  @autoreleasepool {
    CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CIContext *usual = screenFrameContext(NO), *light = screenFrameContext(YES);
    // Upright, turned, and frames a little smaller than they say after a full one.
    const size_t sizes[][4] = {{886, 1920, 886, 1920}, {1920, 886, 1920, 886}, {1920, 886, 1901, 870}};
    CVPixelBufferRef kept = NULL, fresh = NULL;
    for (size_t i = 0; i < 3; i++) {
      size_t width = sizes[i][0], height = sizes[i][1];
      NSData *jpeg = frame(sRGB, sizes[i][2], sizes[i][3]);
      check(drawScreenFrame(usual, NO, jpeg, width, height, &fresh), "a frame was skipped");
      check(drawScreenFrame(light, YES, jpeg, width, height, &kept), "a frame was skipped without conversion");
      int range = 0, apart = difference(fresh, kept, &range);
      printf("Screen frame %zux%zu: colours at most %d of 255 apart without conversion\n", width, height, apart);
      check(range > 200, "nothing was drawn");
      check(apart <= 2, "the colours differ too much");
      CVPixelBufferRef before = kept;
      check(drawScreenFrame(light, YES, jpeg, width, height, &kept) && kept == before, "the picture wasn't used again");
      if (i) continue;
      for (int lighter = 0; lighter < 2; lighter++) {
        NSDate *start = [NSDate date];
        for (int n = 0; n < 60; n++) {
          @autoreleasepool {
            drawScreenFrame(lighter ? light : usual, lighter, jpeg, width, height, lighter ? &kept : &fresh);
          }
        }
        printf("  %.2f ms a frame %s\n", -start.timeIntervalSinceNow * 1000 / 60,
               lighter ? "without conversion, into the same picture" : "with it, each into a new picture");
      }
    }
    NSData *damaged = [@"not a picture" dataUsingEncoding:NSUTF8StringEncoding];
    check(!drawScreenFrame(light, YES, damaged, 1920, 886, &kept), "a damaged frame was shown");
    CVPixelBufferRelease(kept);
    CVPixelBufferRelease(fresh);
    CGColorSpaceRelease(sRGB);
    puts("Screen frame pictures passed");
  }
  return 0;
}
