# The microphone clean-up (RNNoise and a noise gate, shared with the Windows app; see native/voice_clean).
cmake_minimum_required(VERSION 3.18)
project(voice_clean C)

set(VOICE_CLEAN_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../native/voice_clean")
file(GLOB RNNOISE_SOURCES "${VOICE_CLEAN_DIR}/rnnoise/src/*.c")
add_library(voice_clean SHARED voice_clean_jni.c "${VOICE_CLEAN_DIR}/voice_clean.c" ${RNNOISE_SOURCES})
target_include_directories(voice_clean PRIVATE
  "${VOICE_CLEAN_DIR}" "${VOICE_CLEAN_DIR}/rnnoise/include" "${VOICE_CLEAN_DIR}/rnnoise/src")
target_compile_options(voice_clean PRIVATE -O2 -w)
target_link_libraries(voice_clean m)
# 16 KB memory pages (newer Android phones need native libraries built for them).
target_link_options(voice_clean PRIVATE "-Wl,-z,max-page-size=16384")
