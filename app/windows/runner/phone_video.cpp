// Direct phone video in Windows test builds. Reuse the bundled GStreamer
// runtime without adding a startup dependency to the regular Windows app.
#include <windows.h>
#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include <cstdint>
#include <cstring>
#ifndef LINK_VIDEO_TEST
#include <flutter_plugin_registrar.h>
#endif

namespace phone_video {
using Ptr = void*;
struct Gst {
  // GStreamer 1.x public C ABI. Never access a GStreamer struct directly.
  int (*init)(int*, char***, Ptr*) = nullptr;
  Ptr (*parse)(const char*, Ptr*) = nullptr;
  Ptr (*get)(Ptr, const char*) = nullptr;
  int (*state)(Ptr, int) = nullptr;
  void (*unref)(Ptr) = nullptr;
  void (*mini_unref)(Ptr) = nullptr;
  Ptr (*allocate)(Ptr, size_t, Ptr) = nullptr;
  size_t (*fill)(Ptr, size_t, const void*, size_t) = nullptr;
  size_t (*extract)(Ptr, size_t, void*, size_t) = nullptr;
  Ptr (*buffer)(Ptr) = nullptr;
  Ptr (*caps)(Ptr) = nullptr;
  Ptr (*structure)(Ptr, unsigned) = nullptr;
  int (*integer)(Ptr, const char*, int*) = nullptr;
  int (*push)(Ptr, Ptr) = nullptr;
  Ptr (*pull)(Ptr, uint64_t) = nullptr;
  uint64_t (*level)(Ptr) = nullptr;
  void (*free_error)(Ptr) = nullptr;

  template <typename T>
  static bool Bind(HMODULE module, const char* name, T& dest) {
    auto address = GetProcAddress(module, name);
    static_assert(sizeof(address) == sizeof(dest));
    std::memcpy(&dest, &address, sizeof(dest));
    return address != nullptr;
  }

  bool Load(const std::wstring& base) {
    const auto load = [&](const wchar_t* name) {
      return LoadLibraryExW((base + name).c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    };
    auto core = load(L"bin\\libgstreamer-1.0-0.dll");
    auto app = load(L"bin\\libgstapp-1.0-0.dll");
    auto glib = load(L"bin\\libglib-2.0-0.dll");
    if (!core || !app || !glib ||
        !Bind(core, "gst_init_check", init) || !Bind(core, "gst_parse_launch", parse) ||
        !Bind(core, "gst_bin_get_by_name", get) || !Bind(core, "gst_element_set_state", state) ||
        !Bind(core, "gst_object_unref", unref) || !Bind(core, "gst_mini_object_unref", mini_unref) ||
        !Bind(core, "gst_buffer_new_allocate", allocate) || !Bind(core, "gst_buffer_fill", fill) ||
        !Bind(core, "gst_buffer_extract", extract) || !Bind(core, "gst_sample_get_buffer", buffer) ||
        !Bind(core, "gst_sample_get_caps", caps) || !Bind(core, "gst_caps_get_structure", structure) ||
        !Bind(core, "gst_structure_get_int", integer) || !Bind(app, "gst_app_src_push_buffer", push) ||
        !Bind(app, "gst_app_sink_try_pull_sample", pull) || !Bind(app, "gst_app_src_get_current_level_buffers", level) ||
        !Bind(glib, "g_error_free", free_error)) return false;
    // Resolve plugin dependencies from the pinned runtime without changing the app DLL search path.
    for (auto dll : {L"libgstpbutils-1.0-0.dll", L"libgstdxva-1.0-0.dll", L"libgstd3dshader-1.0-0.dll",
                     L"libgstvideo-1.0-0.dll", L"libgstcodecparsers-1.0-0.dll", L"libgstcodecs-1.0-0.dll",
                     L"libgstd3d11-1.0-0.dll", L"avcodec-63.dll", L"avfilter-12.dll", L"avformat-63.dll"}) {
      load((std::wstring(L"bin\\") + dll).c_str());
    }
    return init(nullptr, nullptr, nullptr) != 0;
  }
};
static Gst gst;

struct Frame {
  std::vector<uint8_t> pixels;
  int width = 0, height = 0;
#ifndef LINK_VIDEO_TEST
  FlutterDesktopPixelBuffer view{};
#endif
};

class Video {
 public:
  std::atomic<int> frames{0};
  std::atomic<int> dimensions{0};
  bool Start(bool hardware) {
    const std::string source =
        "appsrc name=input is-live=true format=time do-timestamp=true "
        "caps=video/x-h264,stream-format=byte-stream,alignment=au ! h264parse ! ";
    const std::string decoder = hardware ?
        "d3d11h264dec ! d3d11convert ! video/x-raw(memory:D3D11Memory),format=RGBA ! d3d11download" :
        "avdec_h264 max-threads=2 ! videoconvert";
    const std::string sink = " ! video/x-raw,format=RGBA ! appsink name=output sync=false max-buffers=1 drop=true";
    Ptr error = nullptr;
    pipeline_ = gst.parse((source + decoder + sink).c_str(), &error);
    if (error) { gst.free_error(error); return false; }
    if (!pipeline_) return false;
    input_ = gst.get(pipeline_, "input");
    output_ = gst.get(pipeline_, "output");
    if (!input_ || !output_ || !gst.state(pipeline_, 4)) return false;
    worker_ = std::thread([this] { Read(); });
    return true;
  }
  bool Push(const std::vector<uint8_t>& bytes) {
    if (bytes.empty() || !input_) return false;
    // Skip to the next SPS/IDR on overload. Never queue a long backlog of interframes.
    if (gst.level(input_) >= 6) { waiting_ = true; return true; }
    if (waiting_ && (bytes.size() < 5 || (bytes[4] & 31) != 7)) return true;
    waiting_ = false;
    auto buffer = gst.allocate(nullptr, bytes.size(), nullptr);
    if (!buffer) return false;
    if (gst.fill(buffer, 0, bytes.data(), bytes.size()) != bytes.size()) {
      gst.mini_unref(buffer);
      return false;
    }
    return gst.push(input_, buffer) == 0;
  }
  void Stop() {
    stop_ = true;
    if (worker_.joinable()) worker_.join();
    if (pipeline_) gst.state(pipeline_, 1);
    if (input_) gst.unref(input_);
    if (output_) gst.unref(output_);
    if (pipeline_) gst.unref(pipeline_);
    input_ = output_ = pipeline_ = nullptr;
  }
  ~Video() { Stop(); }
#ifndef LINK_VIDEO_TEST
  FlutterDesktopTextureRegistrarRef registrar = nullptr;
  int64_t texture = -1;
  static const FlutterDesktopPixelBuffer* Copy(size_t, size_t, void* context) {
    auto self = static_cast<Video*>(context);
    std::lock_guard<std::mutex> lock(self->mutex_);
    if (!self->latest_) return nullptr;
    auto holder = new std::shared_ptr<Frame>(self->latest_);
    auto& frame = **holder;
    frame.view.buffer = frame.pixels.data();
    frame.view.width = static_cast<size_t>(frame.width);
    frame.view.height = static_cast<size_t>(frame.height);
    frame.view.release_context = holder;
    frame.view.release_callback = [](void* p) { delete static_cast<std::shared_ptr<Frame>*>(p); };
    return &frame.view;
  }
#endif
 private:
  void Read() {
    while (!stop_) {
      auto sample = gst.pull(output_, 10000000);
      if (sample) {
        Display(sample);
        gst.mini_unref(sample);
      } else {
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
      }
    }
  }
  // A frame to fill whose memory is there already: a picture is 7 to 11 MB, and new memory for each is cleared by
  // Windows and again by the vector before it's written. Only this thread takes frames from here and only latest_
  // hands them out, so one that nobody else holds can't get another holder meanwhile. One Flutter still draws from is
  // never taken.
  std::shared_ptr<Frame> Spare() {
    for (const auto& frame : spare_) {
      if (frame.use_count() != 1) continue;
      std::atomic_thread_fence(std::memory_order_acquire);  // after all that its last holder did with it
      return frame;
    }
    auto made = std::make_shared<Frame>();
    if (spare_.size() < 4) spare_.push_back(made);
    return made;
  }
  void Display(Ptr sample) {
    auto caps = gst.caps(sample);
    auto info = caps ? gst.structure(caps, 0) : nullptr;
    auto buf = gst.buffer(sample);
    int w = 0, h = 0;
    if (!info || !buf || !gst.integer(info, "width", &w) || !gst.integer(info, "height", &h) ||
        w < 1 || h < 1 || w > 2560 || h > 2560 || w * h > 2560 * 1080) return;
    auto picture = Spare();
    picture->width = w;
    picture->height = h;
    const auto size = static_cast<size_t>(w) * h * 4;
    picture->pixels.resize(size);
    if (gst.extract(buf, 0, picture->pixels.data(), size) != size) return;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      latest_ = std::move(picture);
    }
    dimensions = (w << 16) | h;
    ++frames;
#ifndef LINK_VIDEO_TEST
    FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(registrar, texture);
#endif
  }
  std::mutex mutex_;
  std::shared_ptr<Frame> latest_;
  std::vector<std::shared_ptr<Frame>> spare_;  // Read's thread only (see Spare)
  std::atomic<bool> stop_{false};
  bool waiting_ = true;
  Ptr pipeline_ = nullptr, input_ = nullptr, output_ = nullptr;
  std::thread worker_;
};

#ifndef LINK_VIDEO_TEST
static Video* current = nullptr;

void Close() {
  auto old = current;
  current = nullptr;
  if (!old) return;
  old->Stop();
  FlutterDesktopTextureRegistrarUnregisterExternalTexture(
      old->registrar, old->texture, [](void* p) { delete static_cast<Video*>(p); }, old);
}

int64_t Open(FlutterDesktopPluginRegistrarRef plugin, bool hardware) {
  Close();
  static const bool available = [] {
    wchar_t file[32768]{};
    if (!GetModuleFileNameW(nullptr, file, 32768)) return false;
    const std::wstring path(file);
    return gst.Load(path.substr(0, path.find_last_of(L'\\') + 1) + L"airplay\\");
  }();
  if (!available || !plugin) return -1;
  auto video = std::make_unique<Video>();
  video->registrar = FlutterDesktopRegistrarGetTextureRegistrar(plugin);
  if (!video->registrar) return -1;
  FlutterDesktopTextureInfo info{};
  info.type = kFlutterDesktopPixelBufferTexture;
  info.pixel_buffer_config.callback = Video::Copy;
  info.pixel_buffer_config.user_data = video.get();
  video->texture = FlutterDesktopTextureRegistrarRegisterExternalTexture(video->registrar, &info);
  if (video->texture < 0) return -1;
  current = video.release();
  if (!current->Start(hardware)) {
    Close();
    return hardware ? Open(plugin, false) : -1;
  }
  return current->texture;
}

bool Push(const std::vector<uint8_t>& data) { return current && current->Push(data); }

int64_t Stats() {
  if (!current) return 0;
  return (static_cast<int64_t>(current->frames.load()) << 32) | current->dimensions.load();
}
#endif
}  // namespace phone_video
