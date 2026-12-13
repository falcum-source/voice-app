// The Android app's own microphone clean-up (native/mic_cleanup.h), for MicCleanupNative.java: one MicCleanup for the
// app's life, run by MicChainPlugin.java on the microphone's sound before its sound chain.
#include <jni.h>

#include <string>

#include "mic_cleanup.h"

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
