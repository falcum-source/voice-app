// Decodes an H.265 file the way the app does (native/libwebrtc/src/wmf_h265_decoder.cc: the same functions, options and
// struct fields, loaded by name), and prints how many pictures came out, a hash of all of them and the time it took.
//
//   x86_64-w64-mingw32-gcc-posix -O2 -static -o decode_test.exe decode_test.c
//   decode_test.exe <folder with the DLLs> <clip.h265>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>

typedef struct {
  void* buf;
  int64_t pts, dts;
  uint8_t* data;
  int size;
} Packet;
typedef struct {
  uint8_t* data[8];
  int linesize[8];
  uint8_t** extended_data;
  int width, height, nb_samples, format;
} Frame;

static HMODULE avcodec, avutil;
#define LOAD(module, name, type) \
  __typeof__(type) name = (__typeof__(type))(void*)GetProcAddress(module, #name); \
  if (!name) return printf("missing %s\n", #name), 1

static uint64_t hash = 1469598103934665603ull;
static void add(const uint8_t* p, int stride, int width, int height) {
  for (int y = 0; y < height; y++, p += stride)
    for (int x = 0; x < width; x++) hash = (hash ^ p[x]) * 1099511628211ull;
}

// Where the next picture starts: at the first of the NAL units before its first slice.
static size_t next_picture(const uint8_t* d, size_t from, size_t size) {
  int seen = 0;
  for (size_t i = from; i + 5 < size; i++) {
    if (d[i] || d[i + 1] || d[i + 2] != 1) continue;
    int type = (d[i + 3] >> 1) & 63;
    int slice = type < 32, first = slice && (d[i + 5] & 0x80);
    if (seen && (first || (type >= 32 && type <= 39))) return i > from && !d[i - 1] ? i - 1 : i;
    if (slice) seen = 1;
    i += 3;
  }
  return size;
}

int main(int argc, char** argv) {
  if (argc != 3) return 2;
  char path[MAX_PATH];
  snprintf(path, sizeof path, "%s\\avutil-60.dll", argv[1]);
  avutil = LoadLibraryA(path);
  snprintf(path, sizeof path, "%s\\avcodec-62.dll", argv[1]);
  avcodec = LoadLibraryExA(path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
  if (!avcodec || !avutil) return printf("could not load the DLLs (%lu)\n", GetLastError()), 1;
  LOAD(avcodec, avcodec_find_decoder_by_name, const void* (*)(const char*));
  LOAD(avcodec, avcodec_alloc_context3, void* (*)(const void*));
  LOAD(avcodec, avcodec_open2, int (*)(void*, const void*, void**));
  LOAD(avcodec, avcodec_free_context, void (*)(void**));
  LOAD(avcodec, avcodec_send_packet, int (*)(void*, const void*));
  LOAD(avcodec, avcodec_receive_frame, int (*)(void*, void*));
  LOAD(avcodec, avcodec_flush_buffers, void (*)(void*));
  LOAD(avcodec, av_packet_alloc, void* (*)(void));
  LOAD(avcodec, av_packet_free, void (*)(void**));
  LOAD(avutil, av_frame_alloc, void* (*)(void));
  LOAD(avutil, av_frame_free, void (*)(void**));
  LOAD(avutil, av_frame_unref, void (*)(void*));
  LOAD(avutil, av_opt_set, int (*)(void*, const char*, const char*, int));

  FILE* f = fopen(argv[2], "rb");
  if (!f) return printf("no %s\n", argv[2]), 1;
  fseek(f, 0, SEEK_END);
  size_t size = ftell(f);
  rewind(f);
  uint8_t* clip = calloc(size + 64, 1);
  if (fread(clip, 1, size, f) != size) return 1;
  fclose(f);

  const void* codec = avcodec_find_decoder_by_name("hevc");
  if (!codec) return printf("no hevc decoder\n"), 1;
  void* context = avcodec_alloc_context3(codec);
  if (av_opt_set(context, "flags", "low_delay", 0) < 0 || av_opt_set(context, "threads", "4", 0) < 0 ||
      av_opt_set(context, "thread_type", "slice", 0) < 0)
    return printf("an option was refused\n"), 1;
  if (avcodec_open2(context, codec, NULL) < 0) return printf("could not open it\n"), 1;
  Packet* packet = av_packet_alloc();
  Frame* frame = av_frame_alloc();
  uint8_t* input = malloc(size + 64);
  int pictures = 0, sent = 0, width = 0, height = 0;
  LARGE_INTEGER start, now, per;
  QueryPerformanceFrequency(&per);
  double ms = 0;
  for (size_t at = 0; at < size;) {
    size_t end = next_picture(clip, at, size);
    memcpy(input, clip + at, end - at);
    memset(input + (end - at), 0, 64);
    packet->data = input;
    packet->size = (int)(end - at);
    packet->pts = packet->dts = sent;
    QueryPerformanceCounter(&start);
    if (avcodec_send_packet(context, packet) < 0) return printf("picture %d refused\n", sent), 1;
    packet->data = NULL;
    packet->size = 0;
    sent++;
    while (avcodec_receive_frame(context, frame) == 0) {
      QueryPerformanceCounter(&now);
      ms += (now.QuadPart - start.QuadPart) * 1000.0 / per.QuadPart;
      if (frame->format != 0 && frame->format != 12) return printf("format %d\n", frame->format), 1;
      width = frame->width;
      height = frame->height;
      add(frame->data[0], frame->linesize[0], width, height);
      add(frame->data[1], frame->linesize[1], (width + 1) / 2, (height + 1) / 2);
      add(frame->data[2], frame->linesize[2], (width + 1) / 2, (height + 1) / 2);
      pictures++;
      QueryPerformanceCounter(&start);
    }
    // Low delay: each picture has to come out as soon as it's in.
    if (pictures != sent) return printf("%d pictures after %d went in\n", pictures, sent), 1;
    at = end;
  }
  printf("%d pictures %dx%d hash %016llx\n", pictures, width, height, (unsigned long long)hash);
  fprintf(stderr, "%.2f ms a picture\n", pictures ? ms / pictures : 0.0);
  avcodec_flush_buffers(context);
  av_frame_unref(frame);
  av_frame_free((void**)&frame);
  av_packet_free((void**)&packet);
  avcodec_free_context(&context);
  return pictures ? 0 : 1;
}
