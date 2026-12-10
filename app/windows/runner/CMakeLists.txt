cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "desktop.cpp"
  "flutter_window.cpp"
  "games.cpp"
  "links_windows.cpp"
  "main.cpp"
  "mic_chain_windows.cpp"
  "perf_graph.cpp"
  "tray.cpp"
  "usage.cpp"
  "utils.cpp"
  "webrtc_library.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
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
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
# usage.cpp: Windows' performance counters (GPU use) and the graphics cards' names.
target_link_libraries(${BINARY_NAME} PRIVATE "pdh.lib" "dxgi.lib")
# perf_graph.cpp: the performance graph window, drawn with GDI+.
target_link_libraries(${BINARY_NAME} PRIVATE "gdiplus.lib")
# mic_chain_windows.cpp reaches flutter_webrtc's voice engine: build its headers the way the plugin itself does.
target_compile_definitions(${BINARY_NAME} PRIVATE "LIB_WEBRTC_API_DLL" "RTC_DESKTOP_DEVICE")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
# RNNoise (native/rnnoise/, plain C) for mic_chain_windows.cpp: its own library, built without the app's
# warnings-as-errors settings, as it's someone else's code.
enable_language(C)
add_library(rnnoise STATIC "rnnoise.c")
target_compile_options(rnnoise PRIVATE /W0)
target_link_libraries(${BINARY_NAME} PRIVATE rnnoise)

# webrtc_library.cpp: the plugins that use the WebRTC library load when RegisterPlugins first calls them, not when the
# app starts, so a test app can load another libwebrtc.dll in their place first.
target_link_options(${BINARY_NAME} PRIVATE "/DELAYLOAD:flutter_webrtc_plugin.dll" "/DELAYLOAD:livekit_client_plugin.dll")
target_link_libraries(${BINARY_NAME} PRIVATE "delayimp.lib")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
