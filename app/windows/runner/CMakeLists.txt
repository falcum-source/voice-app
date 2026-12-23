cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "admin.cpp"
  "crash_windows.cpp"
  "banner.cpp"
  "capture_guard.cpp"
  "chat_window.cpp"
  "desktop.cpp"
  "flutter_window.cpp"
  "fonts.cpp"
  "games.cpp"
  "links_windows.cpp"
  "main.cpp"
  "mic_chain_windows.cpp"
  "overlay.cpp"
  "perf_graph.cpp"
  "phone_video.cpp"
  "quiet.cpp"
  "tray.cpp"
  "usage.cpp"
  "utils.cpp"
  "webrtc_library.cpp"
  "win32_window.cpp"
  "worker.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "voice_plugins.cpp"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
# Restore the glass after unlocking or reconnecting to the Windows session.
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "wtsapi32.lib")
# SetWindowSubclass (dropped files while running as administrator) and DragAcceptFiles.
target_link_libraries(${BINARY_NAME} PRIVATE "comctl32.lib" "shell32.lib")
# glass_pane.cpp: the see-through window's custom blur, with Windows' compositor. Its own library, as the C++/WinRT
# headers it needs want C++20 and the rest of the app is C++17.
add_library(glass_pane STATIC "glass_pane.cpp")
apply_standard_settings(glass_pane)
target_compile_features(glass_pane PRIVATE cxx_std_20)
target_compile_definitions(glass_pane PRIVATE "NOMINMAX")
target_link_libraries(${BINARY_NAME} PRIVATE glass_pane "runtimeobject.lib" "ole32.lib" "oleaut32.lib")
# usage.cpp: Windows' performance counters (GPU use) and the graphics cards' names.
target_link_libraries(${BINARY_NAME} PRIVATE "pdh.lib" "dxgi.lib")
# perf_graph.cpp, overlay.cpp and banner.cpp: the performance graph, the in-game overlay and the notifications,
# drawn with GDI+.
target_link_libraries(${BINARY_NAME} PRIVATE "gdiplus.lib")
# banner.cpp: the notifications' words (emojis in colour), with Direct2D and DirectWrite.
target_link_libraries(${BINARY_NAME} PRIVATE "d2d1.lib")
# crash_windows.cpp: a crash's call stack, with the DLLs' exported names.
target_link_libraries(${BINARY_NAME} PRIVATE "dbghelp.lib")
# games.cpp: programs' own names (their version info).
target_link_libraries(${BINARY_NAME} PRIVATE "version.lib")
# fonts.cpp: the installed fonts' names, from DirectWrite.
target_link_libraries(${BINARY_NAME} PRIVATE "dwrite.lib")
# mic_chain_windows.cpp reaches flutter_webrtc's voice engine: build its headers the way the plugin itself does.
target_compile_definitions(${BINARY_NAME} PRIVATE "LIB_WEBRTC_API_DLL" "RTC_DESKTOP_DEVICE")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
# RNNoise (native/rnnoise2/, plain C) for mic_chain_windows.cpp: its own library, built without the app's
# warnings-as-errors settings, as it's someone else's code.
enable_language(C)
add_library(rnnoise STATIC "rnnoise.c")
target_compile_options(rnnoise PRIVATE /W0 /std:c11)
target_link_libraries(${BINARY_NAME} PRIVATE rnnoise)
# DeepFilterNet 3 (native/dfn, a Rust library) for the noise removal's Standard and Test (native/mic_cleanup.h), when
# native/dfn/build-apps.sh has built it (the build workflow does, and sets DESTINOVA_REQUIRE_DFN so it can't be left
# out by mistake). Without it, RNNoise does the noise removal. The Windows libraries Rust's own code needs come after it.
# Its models aren't in the app: it fetches them from the site when they're first needed (lib/noise_models_io.dart).
set(DFN_LIB "${CMAKE_CURRENT_SOURCE_DIR}/../../native/dfn/out/windows/destinova_dfn.lib")
if(EXISTS "${DFN_LIB}")
  target_compile_definitions(${BINARY_NAME} PRIVATE "DESTINOVA_DFN")
  target_link_libraries(${BINARY_NAME} PRIVATE "${DFN_LIB}" "ws2_32.lib" "userenv.lib" "ntdll.lib" "bcrypt.lib"
    "advapi32.lib" "kernel32.lib" "synchronization.lib" "ole32.lib")
elseif(DEFINED ENV{DESTINOVA_REQUIRE_DFN})
  message(FATAL_ERROR "DeepFilterNet isn't built: run native/dfn/build-apps.sh windows first")
endif()

# webrtc_library.cpp: the plugins that use the WebRTC library load when RegisterPlugins first calls them, not when the
# app starts, so a test app can load another libwebrtc.dll in their place first.
target_link_options(${BINARY_NAME} PRIVATE "/DELAYLOAD:flutter_webrtc_plugin.dll" "/DELAYLOAD:livekit_client_plugin.dll")
target_link_libraries(${BINARY_NAME} PRIVATE "delayimp.lib")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
