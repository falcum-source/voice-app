# Apply after lighter-video-drawing.ps1. The Windows pub cache may already
# have either patch. Always refresh the helper headers and shader bytecode.
$ErrorActionPreference = 'Stop'
$config = Get-Content .dart_tool/package_config.json -Raw | ConvertFrom-Json
$package = $config.packages | Where-Object { $_.name -eq 'flutter_webrtc' }
$root = ([Uri]$package.rootUri).LocalPath
$src = Join-Path $root 'common/cpp/src/flutter_video_renderer.cc'
$header = Join-Path $root 'common/cpp/include/flutter_video_renderer.h'
$plugin = Join-Path $root 'windows/flutter_webrtc_plugin.cc'
$out = Join-Path $root 'common/cpp/include'
$gpu = Join-Path $PSScriptRoot '../native/flutter_webrtc/gpu'
Copy-Item "$gpu/video_device.h","$gpu/video_texture.h" -Destination $out -Force

# Compile at build time. There is no shader compiler in the playback loop.
$fxc = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\fxc.exe" |
  Sort-Object FullName -Descending | Select-Object -First 1
if (!$fxc) { throw 'Windows SDK shader compiler missing' }
& $fxc.FullName /nologo /O3 /T vs_5_0 /E Vertex /Vn kScreenVS /Fh "$out/screen_vs.h" "$gpu/screen.hlsl"
if ($LASTEXITCODE) { throw 'Video vertex shader failed' }
& $fxc.FullName /nologo /O3 /T ps_5_0 /E Pixel /Vn kScreenPS /Fh "$out/screen_ps.h" "$gpu/screen.hlsl"
if ($LASTEXITCODE) { throw 'Video pixel shader failed' }

# Exercise the compiled shaders on Windows' reference rasterizer, including
# non-visible padding. This works even on CI machines without a graphics card.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'MSVC not found' }
$test = Join-Path $env:RUNNER_TEMP 'destinova_video_test.exe'
$build = "call `"$vs\VC\Auxiliary\Build\vcvars64.bat`" && cl /nologo /std:c++17 /EHsc /I`"$out`" `"$gpu/video_test.cpp`" /Fe:`"$test`" /Fo:`"$test.obj`""
cmd.exe /c $build
if ($LASTEXITCODE) { throw 'GPU test build failed' }
& $test
if ($LASTEXITCODE) { throw 'Video texture color test failed' }

function Replace-Once([string]$text, [string]$before, [string]$after) {
  if ($text.IndexOf($before) -lt 0 -or $text.IndexOf($before) -ne $text.LastIndexOf($before)) {
    throw "Unexpected flutter_webrtc source at $before"
  }
  return $text.Replace($before, $after)
}

$h = (Get-Content $header -Raw).Replace("`r`n", "`n")
$code = (Get-Content $src -Raw).Replace("`r`n", "`n")
$entry = (Get-Content $plugin -Raw).Replace("`r`n", "`n")
if (!$h.Contains('gpu_frames_')) {
  $fields = @'
  std::unique_ptr<destinova_video::Texture> gpu_texture_;
  std::atomic<int64_t> gpu_frames_{0};
  const FlutterDesktopGpuSurfaceDescriptor* GpuFrame();
  mutable std::atomic<int64_t> copied_{0};
'@
  $h = Replace-Once $h '  mutable std::atomic<int64_t> copied_{0};' $fields
  $h = Replace-Once $h '#include "rtc_video_renderer.h"' "#include `"rtc_video_renderer.h`"`n#include `"video_texture.h`""
  $h = Replace-Once $h 'EncodableValue(renderer->copied_.load())' 'EncodableValue(renderer->copied_.load()), EncodableValue(renderer->gpu_frames_.load())'
}
if (!$code.Contains('FlutterVideoRenderer::GpuFrame()')) {
  $draw = @'
const FlutterDesktopGpuSurfaceDescriptor* FlutterVideoRenderer::GpuFrame() {
  scoped_refptr<RTCVideoFrame> frame;
  {
    std::lock_guard<std::mutex> hold(mutex_);
    frame = frame_;
    unread_frames_ = 0;
  }
  if (!frame.get()) return nullptr;
  if (frame.get() == converted_.get()) return gpu_texture_->current();
  bool native = false;
  auto* result = gpu_texture_->Draw(frame.get(), native);
  if (result) {
    converted_ = frame;
    ++copied_;
    if (native) ++gpu_frames_;
  }
  return result;
}

void FlutterVideoRenderer::OnFrame(
'@
  $code = Replace-Once $code 'void FlutterVideoRenderer::OnFrame(' $draw
  $begin = $code.IndexOf('  auto textureVariant =')
  $end = $code.IndexOf('  texture->initialize(')
  if ($begin -lt 0 -or $end -le $begin) { throw 'Unknown texture registration' }
  $register = @'
  std::unique_ptr<flutter::TextureVariant> textureVariant;
  int64_t texture_id = -1;
  if (auto* device = destinova_video::ActiveDevice()) {
    texture->gpu_texture_ = std::make_unique<destinova_video::Texture>(device);
    textureVariant = std::make_unique<flutter::TextureVariant>(flutter::GpuSurfaceTexture(
        kFlutterDesktopGpuSurfaceTypeDxgiSharedHandle,
        [texture](size_t, size_t) { return texture->GpuFrame(); }));
    texture_id = base_->textures_->RegisterTexture(textureVariant.get());
  }
  if (texture_id == -1) {
    texture->gpu_texture_.reset();
    textureVariant = std::make_unique<flutter::TextureVariant>(flutter::PixelBufferTexture(
        [texture](size_t width, size_t height) { return texture->CopyPixelBuffer(width, height); }));
    texture_id = base_->textures_->RegisterTexture(textureVariant.get());
  }

'@
  $code = $code.Substring(0,$begin) + $register + $code.Substring($end)
}
if (!$entry.Contains('destinova_render_device_v1')) {
  $bridge = @'
#include "video_texture.h"
extern "C" __declspec(dllexport) ID3D11Device* destinova_render_device_v1() {
  auto* shared = destinova_video::ActiveDevice();
  if (!shared) return nullptr;
  shared->device->AddRef();
  return shared->device.Get();
}

const char* kChannelName
'@
  $entry = Replace-Once $entry 'const char* kChannelName' $bridge
  $entry = Replace-Once $entry '  // Capture the host messenger' @'
  IDXGIAdapter* adapter = nullptr;
  if (FlutterDesktopPluginRegistrarGetGraphicsAdapter(registrar, &adapter)) {
    destinova_video::SetAdapter(adapter);
  }
  // Capture the host messenger
'@
}
Set-Content $header $h -NoNewline
Set-Content $src $code -NoNewline
Set-Content $plugin $entry -NoNewline
Write-Host 'GPU video: D3D11 DXGI textures and pixel buffer fallback installed.'
