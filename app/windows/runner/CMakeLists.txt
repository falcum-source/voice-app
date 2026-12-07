cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES C CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "desktop.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "utils.cpp"
  "voice_clean_windows.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# The microphone clean-up (RNNoise and a noise gate, shared with the Android app), as a library of its own: it's
# someone else's C code, so it isn't held to the app's warnings-as-errors.
set(VOICE_CLEAN_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../native/voice_clean")
file(GLOB RNNOISE_SOURCES "${VOICE_CLEAN_DIR}/rnnoise/src/*.c")
add_library(voice_clean STATIC "${VOICE_CLEAN_DIR}/voice_clean.c" ${RNNOISE_SOURCES})
target_include_directories(voice_clean
  PUBLIC "${VOICE_CLEAN_DIR}"
  PRIVATE "${VOICE_CLEAN_DIR}/rnnoise/include" "${VOICE_CLEAN_DIR}/rnnoise/src")
target_compile_definitions(voice_clean PRIVATE _USE_MATH_DEFINES _CRT_SECURE_NO_WARNINGS)
target_compile_options(voice_clean PRIVATE /O2 /W1)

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
target_link_libraries(${BINARY_NAME} PRIVATE voice_clean)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
