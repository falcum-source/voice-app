// macOS: cc frame_reader_test.c -framework CoreFoundation -framework CFNetwork -o /tmp/frame-test && /tmp/frame-test
#include <CoreFoundation/CoreFoundation.h>
#include <CFNetwork/CFNetwork.h>
#include <assert.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include "FrameReader.h"

static const size_t lengths[] = {830, 725, 29761, 10240, 2113};
static UInt8 wire[50000];
static size_t ends[5];

static void check(size_t count, size_t first, size_t chunk) {
  size_t offset = 0, index = 0;
  ScreenFrameProgress p = {0};
  CFHTTPMessageRef msg = CFHTTPMessageCreateEmpty(NULL, false);
  while (offset < count) {
    size_t stop = offset + (offset == 0 ? first : chunk);
    if (stop > count) stop = count;
    while (offset < stop) {
      size_t used = appendScreenFrame(&p, msg, wire + offset, stop - offset);
      assert(used > 0 && used <= stop - offset);
      offset += used;
      if (!CFHTTPMessageIsHeaderComplete(msg) || p.remaining) {
        assert(offset == stop);
        break;
      }
      assert(index < 5 && offset == ends[index]);
      CFDataRef body = CFHTTPMessageCopyBody(msg);
      assert(body && (size_t)CFDataGetLength(body) == lengths[index]);
      assert(!memcmp(CFDataGetBytePtr(body), wire + offset - lengths[index], lengths[index]));
      CFRelease(body);
      CFRelease(msg);
      index++;
      msg = CFHTTPMessageCreateEmpty(NULL, false);
      p = (ScreenFrameProgress){0};
    }
  }
  CFRelease(msg);
  assert(index == 5);
}

int main(void) {
  size_t count = 0;
  for (size_t i = 0; i < 5; i++) {
    count += snprintf((char *)wire + count, sizeof(wire) - count,
                      "HTTP/1.1 200 OK\r\nContent-Length: %zu\r\nBuffer-Width: 886\r\n"
                      "Buffer-Height: 1920\r\nBuffer-Orientation: 1\r\n\r\n", lengths[i]);
    assert(count + lengths[i] <= sizeof(wire));
    for (size_t j = 0; j < lengths[i]; j++) wire[count++] = (UInt8)(i + j);
    ends[i] = count;
  }
  check(count, 1, 1);
  check(count, 10240, 10240);
  check(count, count, count);
  for (size_t i = 1; i <= 10240; ++i) check(count, i, 10240);

  const char *bad[] = {"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n",
                       "HTTP/1.1 200 OK\r\nContent-Length: 99999999\r\n\r\n",
                       "HTTP/1.1 200 OK\r\nBuffer-Width: 123\r\n\r\n"};
  for (size_t i = 0; i < 3; i++) {
    CFHTTPMessageRef msg = CFHTTPMessageCreateEmpty(NULL, false);
    ScreenFrameProgress p = {0};
    assert(!appendScreenFrame(&p, msg, (const UInt8 *)bad[i], strlen(bad[i])));
    CFRelease(msg);
  }
  UInt8 oversized[1025] = {0};
  CFHTTPMessageRef msg = CFHTTPMessageCreateEmpty(NULL, false);
  ScreenFrameProgress p = {0};
  assert(!appendScreenFrame(&p, msg, oversized, sizeof(oversized)));
  CFRelease(msg);
  puts("Screen frame boundaries and payloads passed");
}
