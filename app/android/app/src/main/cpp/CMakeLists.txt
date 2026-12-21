# The Android app's own microphone clean-up (native/mic_cleanup.h, as the Windows and iPhone apps'), called from
# MicCleanupNative.java: libdestinova_mic.so, with RNNoise (native/rnnoise2_all.c) and, for 64-bit phones (arm64-v8a)
# when native/dfn/build-apps.sh has built it, DeepFilterNet 3 (the build workflow does, and sets DESTINOVA_REQUIRE_DFN
# so it can't be left out by mistake); its models are fetched from the site when first needed
# (lib/noise_models_io.dart). Without it, RNNoise does the noise removal.
cmake_minimum_required(VERSION 3.18)
project(destinova_mic C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(NATIVE "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../native")

add_library(destinova_mic SHARED mic_cleanup_jni.cpp screen_sound_jni.cpp "${NATIVE}/rnnoise2_all.c")
target_include_directories(destinova_mic PRIVATE "${NATIVE}")
# RNNoise is someone else's code: no warnings. Everything optimised, also in debug builds (it runs on every 10 ms of
# sound).
# Use RNNoise's compact int8 matrices instead of loading their debug float
# copies on every frame, as on iOS. Float-only layers are unaffected.
set_source_files_properties("${NATIVE}/rnnoise2_all.c" PROPERTIES COMPILE_OPTIONS "-w" COMPILE_DEFINITIONS DISABLE_DEBUG_FLOAT)
target_compile_options(destinova_mic PRIVATE -O2)

set(DFN_LIB "${NATIVE}/dfn/out/android/${ANDROID_ABI}/libdestinova_dfn.a")
set(CHAIN_LIB "${NATIVE}/dfn/out/android/${ANDROID_ABI}/libmic_chain.a")
if(EXISTS "${DFN_LIB}")
  target_compile_definitions(destinova_mic PRIVATE DESTINOVA_DFN DESTINOVA_RUST_CHAIN)
  target_link_libraries(destinova_mic PRIVATE "${DFN_LIB}")
elseif(EXISTS "${CHAIN_LIB}" AND ANDROID_ABI STREQUAL "armeabi-v7a")
  target_compile_definitions(destinova_mic PRIVATE DESTINOVA_RUST_CHAIN)
  target_link_libraries(destinova_mic PRIVATE "${CHAIN_LIB}")
elseif(DEFINED ENV{DESTINOVA_REQUIRE_DFN} AND ANDROID_ABI STREQUAL "arm64-v8a")
  message(FATAL_ERROR "DeepFilterNet isn't built for ${ANDROID_ABI}: run native/dfn/build-apps.sh android first")
endif()
target_link_libraries(destinova_mic PRIVATE log dl m)
# Only JNI and the attachment and GIF workers are exported, so the linker drops whatever of the (large) Rust library they don't use; and
# 16 KB pages, which newer Android phones need.
set_target_properties(destinova_mic PROPERTIES C_VISIBILITY_PRESET hidden CXX_VISIBILITY_PRESET hidden)
target_compile_options(destinova_mic PRIVATE -ffunction-sections -fdata-sections)
target_link_options(destinova_mic PRIVATE "-Wl,--exclude-libs,ALL" "-Wl,--gc-sections" "-Wl,-z,max-page-size=16384")
# The arm64 model runtime has thousands of relocations. Android's packed
# format (API 23+) saves about 570 KiB in the two-ABI download without
# compressing the library itself. It can still be mapped directly from the APK.
# The legacy NDK toolchain sets CMAKE_SYSTEM_VERSION to 1.
if(ANDROID AND (ANDROID_PLATFORM_LEVEL GREATER_EQUAL 23 OR CMAKE_SYSTEM_VERSION GREATER_EQUAL 23))
  target_link_options(destinova_mic PRIVATE "-Wl,--pack-dyn-relocs=android")
endif()
