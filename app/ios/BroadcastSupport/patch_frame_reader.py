"""Adapt flutter_webrtc 1.7.0's iOS reader to ReplayKit's stream socket."""
from pathlib import Path
import sys

reader = Path(sys.argv[1]) / "ios/flutter_webrtc/Sources/flutter_webrtc/Broadcast/FlutterSocketConnectionFrameReader.m"
source = reader.read_text()
helper = Path(__file__).with_name("FrameReader.h").read_text()


def replace_section(start, end, replacement):
    global source
    first = source.index(start)
    last = source.index(end, first)
    source = source[:first] + replacement + source[last:]


# Flutter's package cache can survive an iOS build. Reapply these sections
# from their stable boundaries so a second build picks up changes too.
replace_section('#import "FlutterSocketConnectionFrameReader.h"', "- (CIContext*)imageContext", """#import "FlutterSocketConnectionFrameReader.h"

#include <string.h>
#import <CFNetwork/CFNetwork.h>
""" + helper + """
@interface Message : NSObject
@property(nonatomic, assign) CVImageBufferRef imageBuffer;
@property(nonatomic, assign) int imageOrientation;
@property(nonatomic, assign) CFHTTPMessageRef framedMessage;
- (BOOL)unwrapMessage:(CFHTTPMessageRef)framedMessage;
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
  if (_imageBuffer) CVPixelBufferRelease(_imageBuffer);
  if (_framedMessage) CFRelease(_framedMessage);
}

""")
# The app receiving ReplayKit frames may be backgrounded (e.g. sharing a game).
# Do not depend on being able to schedule GPU commands there.
source = source.replace("[[CIContext alloc] initWithOptions:nil]",
                        "[[CIContext alloc] initWithOptions:@{kCIContextUseSoftwareRenderer: @YES}]")
source = source.replace("NSInteger _readLength;", "ScreenFrameProgress _progress;")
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
      if ([frame unwrapMessage:frame.framedMessage]) {
        [self didCaptureVideoFrame:frame.imageBuffer withOrientation:frame.imageOrientation];
      }
    }
  }
}

""")
if "ScreenFrameProgress _progress;" not in source or "kCIContextUseSoftwareRenderer" not in source:
    raise RuntimeError("Review the iOS frame reader patch for this flutter_webrtc version")
if source != reader.read_text():
    reader.write_text(source)
