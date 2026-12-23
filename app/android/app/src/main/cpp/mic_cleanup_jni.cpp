// The Android app's own microphone clean-up (native/mic_cleanup.h), for MicCleanupNative.java: one MicCleanup for the
// app's life, run by MicChainPlugin.java on the microphone's sound before its sound chain.
#include <jni.h>

#include <string>

#include "mic_cleanup.h"
#ifdef DESTINOVA_DFN
#include "attachment.h"
#include "app_core.h"
#endif
#ifdef DESTINOVA_RUST_CHAIN
#include "mic_chain_rs.h"
#include "gif_palette.h"
#endif

namespace {
MicCleanup& Cleanup() {
  static MicCleanup* cleanup = new MicCleanup();  // never freed: the audio thread may still be using it at exit
  return *cleanup;
}
#ifdef DESTINOVA_RUST_CHAIN
// Like Cleanup, one per app. MicChainPlugin serializes settings, resets and processing.
MicChainRs* Chain() {
  static MicChainRs* chain = mic_chain_rs_new(48000, 32768, nullptr);
  return chain;
}
#endif
}  // namespace

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_set(JNIEnv* env, jclass, jint strength,
                                                                                 jint engine, jstring model_dir) {
  std::string dir;
  if (model_dir != nullptr) {
    const char* chars = env->GetStringUTFChars(model_dir, nullptr);
    if (chars != nullptr) {
      dir = chars;
      env->ReleaseStringUTFChars(model_dir, chars);
    }
  }
  Cleanup().Set(strength, engine, dir);
}

// The caller serializes this with processing. Freeing the model happens on a thread of its own.
extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_release(JNIEnv*, jclass) {
  Cleanup().ReleaseModel();
}

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_reset(JNIEnv*, jclass) {
  Cleanup().Reset();
}

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_level(
    JNIEnv*, jclass, jboolean on, jfloat target, jfloat max_db, jfloat floor_db, jfloat boost) {
  Cleanup().SetLevel({on == JNI_TRUE, target, max_db, floor_db, boost});
}

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_configure(
    JNIEnv*, jclass, jfloat boost, jboolean eq, jfloat low, jfloat mid, jfloat high, jboolean level,
    jfloat target, jfloat max_gain, jfloat gate, jboolean comp, jfloat threshold, jfloat ratio) {
#ifdef DESTINOVA_RUST_CHAIN
  const MicChainSettings settings{boost, eq, low, mid, high, level, target, max_gain, gate, comp, threshold, ratio};
  mic_chain_rs_set(Chain(), &settings);
#endif
}

// The same stages and flags for WebRTC's direct memory and the array fallback.
// The caller serializes all access to the chain and lends the block for this call only.
static jint Process(float* x, jint n, jboolean restart, jboolean wait) {
#ifdef DESTINOVA_RUST_CHAIN
  auto* chain = Chain();
  const float rate = n * 100.0f;
  if (restart || mic_chain_rs_rate(chain) != rate) mic_chain_rs_reset(chain, rate, nullptr);
#endif
  int flags = Cleanup().Process(x, n, wait == JNI_TRUE) ? 1 : 0;
#ifdef DESTINOVA_RUST_CHAIN
  mic_chain_rs_process(chain, x, n);
  flags |= 2;
#endif
  return flags;
}

extern "C" JNIEXPORT jint JNICALL Java_com_destinovacall_app_MicCleanupNative_processBuffer(
    JNIEnv* env, jclass, jobject buffer, jint offset, jint n, jboolean restart, jboolean wait) {
  if (!buffer || offset < 0 || n <= 0 || n > MicCleanup::kMaxBlock ||
      env->GetDirectBufferCapacity(buffer) < static_cast<jlong>(offset) + n * 4) return -1;
  auto* bytes = static_cast<uint8_t*>(env->GetDirectBufferAddress(buffer));
  if (!bytes || reinterpret_cast<uintptr_t>(bytes + offset) % alignof(float)) return -1;
  return Process(reinterpret_cast<float*>(bytes + offset), n, restart, wait);
}

extern "C" JNIEXPORT jint JNICALL Java_com_destinovacall_app_MicCleanupNative_processBlock(
    JNIEnv* env, jclass, jfloatArray block, jint n, jboolean restart, jboolean wait) {
  if (!block || n <= 0 || n > MicCleanup::kMaxBlock || env->GetArrayLength(block) < n) return 0;
  // A heap-backed or unaligned buffer still works without pinning the Java
  // heap for the duration of a model load or noise-removal inference.
  float x[MicCleanup::kMaxBlock];
  env->GetFloatArrayRegion(block, 0, n, x);
  if (env->ExceptionCheck()) return 0;
  const int flags = Process(x, n, restart, wait);
  if (flags) env->SetFloatArrayRegion(block, 0, n, x);
  return flags;
}

// The caller serializes access to its direct stereo buffer. Pin only the small
// microphone block and release it before returning to Java.
extern "C" JNIEXPORT jdouble JNICALL Java_com_destinovacall_app_MicCleanupNative_mixScreenBlock(
    JNIEnv* env, jclass, jobject storage, jlong written, jdouble read_at, jfloatArray block, jint n, jint rate) {
#ifdef DESTINOVA_RUST_CHAIN
  if (!storage || !block || written < 0 || !(read_at >= 0) || n <= 0 || n > 960 || rate <= 0 ||
      env->GetArrayLength(block) < n || env->GetDirectBufferCapacity(storage) != 16384 * 4) return -1;
  auto* stereo = static_cast<const int16_t*>(env->GetDirectBufferAddress(storage));
  if (!stereo || reinterpret_cast<uintptr_t>(stereo) % alignof(int16_t)) return -1;
  auto* x = static_cast<float*>(env->GetPrimitiveArrayCritical(block, nullptr));
  if (!x) return -1;
  const double next = screen_audio_mix_rs(stereo, written, read_at, x, n, rate);
  env->ReleasePrimitiveArrayCritical(block, x, 0);
  return next;
#else
  return -1;
#endif
}

// StreamSound hands us one 10 ms block at 48 kHz, padded with silence on underrun.
extern "C" JNIEXPORT jboolean JNICALL Java_com_destinovacall_app_MicCleanupNative_mixStreamBlock(
    JNIEnv* env, jclass, jshortArray stereo, jfloatArray mono, jbyteArray output) {
#ifdef DESTINOVA_RUST_CHAIN
  if (!stereo || !mono || !output || env->GetArrayLength(stereo) != 960 ||
      env->GetArrayLength(mono) != 480 || env->GetArrayLength(output) != 1920) return JNI_FALSE;
  jshort phone[960];
  jfloat voice[480];
  int16_t pcm[960]{};
  env->GetShortArrayRegion(stereo, 0, 960, phone);
  if (env->ExceptionCheck()) return JNI_FALSE;
  env->GetFloatArrayRegion(mono, 0, 480, voice);
  if (env->ExceptionCheck()) return JNI_FALSE;
  stream_audio_mix_rs(phone, voice, pcm);
  env->SetByteArrayRegion(output, 0, 1920, reinterpret_cast<const jbyte*>(pcm));
  return JNI_TRUE;
#else
  return JNI_FALSE;
#endif
}
