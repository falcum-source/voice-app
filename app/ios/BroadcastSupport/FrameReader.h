// The socket is a byte stream. One read may span multiple HTTP responses,
// including just part of the next header. Only feed CFNetwork one at a time.
// The caller owns the message and starts a fresh one after each complete body.
typedef struct {
  UInt8 header[1024];
  size_t headerBytes;
  size_t remaining;
} ScreenFrameProgress;

// Returns bytes consumed from this read, or zero for an invalid frame.
// Nonempty input is required. A zero remaining count with a complete header
// means the caller can decode this frame and continue with the unread bytes.
static size_t appendScreenFrame(ScreenFrameProgress *progress, CFHTTPMessageRef message,
                                const UInt8 *bytes, size_t count) {
  size_t used = 0;
  if (!CFHTTPMessageIsHeaderComplete(message)) {
    // ScreenPacket uses CRLF. Don't let a read ending between CR and LF
    // change where the HTTP parser thinks the JPEG starts.
    while (used < count) {
      if (progress->headerBytes == sizeof(progress->header)) return 0;
      progress->header[progress->headerBytes++] = bytes[used++];
      if (progress->headerBytes >= 4 &&
          !memcmp(progress->header + progress->headerBytes - 4, "\r\n\r\n", 4)) {
        if (!CFHTTPMessageAppendBytes(message, progress->header, (CFIndex)progress->headerBytes) ||
            !CFHTTPMessageIsHeaderComplete(message)) return 0;
        break;
      }
    }
    if (!CFHTTPMessageIsHeaderComplete(message)) return used;
    CFStringRef field = CFHTTPMessageCopyHeaderFieldValue(message, CFSTR("Content-Length"));
    if (!field) return 0;
    int length = CFStringGetIntValue(field);
    CFRelease(field);
    if (length <= 0 || length > 16 * 1024 * 1024) return 0;
    progress->remaining = (size_t)length;
  }

  size_t length = count - used;
  if (length > progress->remaining) length = progress->remaining;
  if (length && !CFHTTPMessageAppendBytes(message, bytes + used, (CFIndex)length)) return 0;
  progress->remaining -= length;
  return used + length;
}
