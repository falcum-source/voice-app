"""Adapt flutter_webrtc 1.7.0's iOS reader to ReplayKit's stream socket.

patch_frame_reader.py <flutter_webrtc's folder> [--light]
--light: decode without converting the colours, into the same picture each time (FrameImage.h). Only once
frame_image_test.m has found the same colours either way (.github/ios-webrtc-detach-fix.sh).
"""
from pathlib import Path
import sys

reader = Path(sys.argv[1]) / "ios/flutter_webrtc/Sources/flutter_webrtc/Broadcast/FlutterSocketConnectionFrameReader.m"
light = "YES" if "--light" in sys.argv[2:] else "NO"
source = reader.read_text()
helpers = "\n".join(Path(__file__).with_name(name).read_text() for name in ("FrameReader.h", "FrameImage.h"))


def replace_section(start, end, replacement):
    global source
    first = source.index(start)
    last = source.index(end, first)
    source = source[:first] + replacement + source[last:]


# Flutter's package cache can survive an iOS build. Reapply these sections
# from their stable boundaries so a second build picks up changes too.
replace_section('#import "FlutterSocketConnectionFrameReader.h"', "@interface FlutterSocketConnectionFrameReader ()", """#import "FlutterSocketConnectionFrameReader.h"

#include <string.h>
#import <CFNetwork/CFNetwork.h>
#import <CoreImage/CoreImage.h>
""" + helpers + f"""
static const BOOL kLightScreenFrames = {light};
""" + """
@interface Message : NSObject
@property(nonatomic, assign) int imageOrientation;
@property(nonatomic, assign) CFHTTPMessageRef framedMessage;
- (BOOL)drawInto:(CVPixelBufferRef*)picture;
@end

@implementation Message

- (instancetype)init {
  self = [super init];
  if (self) {
    _framedMessage = CFHTTPMessageCreateEmpty(kCFAllocatorDefault, false);
    if (!_framedMessage) return nil;
  }
  return self;
}

- (void)dealloc {
  if (_framedMessage) CFRelease(_framedMessage);
}

- (CIContext*)imageContext {
  // Initializing a CIContext object is costly, so we use a singleton instead
  static CIContext* imageContext = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    imageContext = screenFrameContext(kLightScreenFrames);
  });
  return imageContext;
}

- (NSInteger)header:(CFStringRef)name {
  return [CFBridgingRelease(CFHTTPMessageCopyHeaderFieldValue(_framedMessage, name)) integerValue];
}

- (BOOL)drawInto:(CVPixelBufferRef*)picture {
  _imageOrientation = (int)[self header:CFSTR("Buffer-Orientation")];
  NSData* jpeg = CFBridgingRelease(CFHTTPMessageCopyBody(_framedMessage));
  return drawScreenFrame(self.imageContext, kLightScreenFrames, jpeg, [self header:CFSTR("Buffer-Width")],
                         [self header:CFSTR("Buffer-Height")], picture);
}

@end

// MARK: -

""")
replace_section("@implementation FlutterSocketConnectionFrameReader {", "- (instancetype)initWithDelegate:", """@implementation FlutterSocketConnectionFrameReader {
  mach_timebase_info_data_t _timebaseInfo;
  ScreenFrameProgress _progress;
  // The last frame's picture. Only the stream's thread draws in it, so it stays until the reader goes.
  CVPixelBufferRef _picture;
  int64_t _startTimeStampNs;
}

- (void)dealloc {
  CVPixelBufferRelease(_picture);
}

""")
replace_section("- (void)readBytesFromStream:", "- (void)didCaptureVideoFrame:", """- (void)readBytesFromStream:(NSInputStream*)stream {
  if (!stream.hasBytesAvailable) return;
  UInt8 buffer[10 * 1024];
  NSInteger n = [stream read:buffer maxLength:sizeof(buffer)];
  if (n <= 0) return;

  size_t offset = 0;
  while (offset < (size_t)n) {
    @autoreleasepool {
      if (!self.message) {
        self.message = [[Message alloc] init];
        _progress = (ScreenFrameProgress){0};
      }
      Message* frame = self.message;
      size_t used = frame ? appendScreenFrame(&_progress, frame.framedMessage,
                                              buffer + offset, (size_t)n - offset) : 0;
      if (!used) {
        NSLog(@"Invalid ReplayKit frame header");
        self.message = nil;
        [self stopCapture];
        return;
      }
      offset += used;
      if (_progress.remaining || !CFHTTPMessageIsHeaderComplete(frame.framedMessage)) return;

      self.message = nil;
      // WebRTC gets a copy of the picture (toI420 below), so the next frame can use it again.
      if ([frame drawInto:&_picture]) {
        [self didCaptureVideoFrame:_picture withOrientation:frame.imageOrientation];
      }
    }
  }
}

""")
if any(source.count(text) != 1 for text in (
        "ScreenFrameProgress _progress;", "[frame drawInto:&_picture]", "initWithBuffer:[rtcPixelBuffer toI420]",
        "CVPixelBufferRelease(_picture);")) or "_readLength" in source or "didComplete" in source:
    raise RuntimeError("Review the iOS frame reader patch for this flutter_webrtc version")
if source != reader.read_text():
    reader.write_text(source)
