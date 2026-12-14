// The Android app's own microphone clean-up (native/mic_cleanup.h), for MicCleanupNative.java: one MicCleanup for the
// app's life, run by MicChainPlugin.java on the microphone's sound before its sound chain.
#include <jni.h>

#include <string>

#include "mic_cleanup.h"
#ifdef DESTINOVA_DFN
#include "app_core.h"
#endif

namespace {
MicCleanup& Cleanup() {
  static MicCleanup* cleanup = new MicCleanup();  // never freed: the audio thread may still be using it at exit
  return *cleanup;
}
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

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_reset(JNIEnv*, jclass) {
  Cleanup().Reset();
}

extern "C" JNIEXPORT jboolean JNICALL Java_com_destinovacall_app_MicCleanupNative_process(JNIEnv* env, jclass,
                                                                                        jfloatArray block, jint n) {
  if (block == nullptr || n <= 0 || env->GetArrayLength(block) < n || !Cleanup().on()) return JNI_FALSE;
  float* x = static_cast<float*>(env->GetPrimitiveArrayCritical(block, nullptr));
  if (x == nullptr) return JNI_FALSE;
  const bool done = Cleanup().Process(x, n);
  env->ReleasePrimitiveArrayCritical(block, x, done ? 0 : JNI_ABORT);
  return done ? JNI_TRUE : JNI_FALSE;
}

// MicChainPlugin serializes settings, resets and audio on its existing lock.
// Keep one chain for that singleton, including when cleanup itself is off.
#ifdef DESTINOVA_DFN
#include "mic_chain_rs.h"
namespace {
MicChainSettings settings = mic_chain_defaults();
MicChainRs* chain = nullptr;
}
#endif

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_chainSettings(
    JNIEnv*, jclass, jfloat boost, jboolean eq, jfloat low, jfloat mid, jfloat high, jboolean level,
    jfloat target, jfloat maximum, jfloat gate, jboolean comp, jfloat threshold, jfloat ratio) {
#ifdef DESTINOVA_DFN
  settings = {boost, eq, low, mid, high, level, target, maximum, gate, comp, threshold, ratio};
  mic_chain_rs_set(chain, &settings);
#endif
}

extern "C" JNIEXPORT void JNICALL Java_com_destinovacall_app_MicCleanupNative_chainReset(JNIEnv*, jclass) {
#ifdef DESTINOVA_DFN
  mic_chain_rs_free(chain);
  chain = nullptr;
#endif
}

extern "C" JNIEXPORT jboolean JNICALL Java_com_destinovacall_app_MicCleanupNative_chainProcess(
    JNIEnv* env, jclass, jfloatArray block, jint n) {
#ifdef DESTINOVA_DFN
  if (!block || n <= 0 || n > 960 || env->GetArrayLength(block) < n) return JNI_FALSE;
  const float rate = n * 100.f;
  if (mic_chain_rs_rate(chain) != rate) {
    mic_chain_rs_free(chain);
    chain = mic_chain_rs_new(rate, 32768, &settings);
  }
  float* samples = static_cast<float*>(env->GetPrimitiveArrayCritical(block, nullptr));
  if (!samples) return JNI_FALSE;
  mic_chain_rs_process(chain, samples, n);
  env->ReleasePrimitiveArrayCritical(block, samples, 0);
  return JNI_TRUE;
#else
  return JNI_FALSE;
#endif
}
