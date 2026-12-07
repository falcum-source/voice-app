// The Android app's way into the microphone clean-up (native/voice_clean): see VoiceClean.kt.
#include <jni.h>
#include <stdint.h>

#include "voice_clean.h"

JNIEXPORT jlong JNICALL Java_com_falcum_destinova_VoiceClean_nativeCreate(JNIEnv *env, jclass cls) {
  return (jlong)(intptr_t)voice_clean_create();
}

JNIEXPORT void JNICALL Java_com_falcum_destinova_VoiceClean_nativeSet(JNIEnv *env, jclass cls, jlong handle,
                                                                       jint strength, jfloat volume) {
  voice_clean_set((VoiceClean *)(intptr_t)handle, strength, volume);
}

JNIEXPORT void JNICALL Java_com_falcum_destinova_VoiceClean_nativeReset(JNIEnv *env, jclass cls, jlong handle,
                                                                         jint rate) {
  voice_clean_reset((VoiceClean *)(intptr_t)handle, rate);
}

// [buffer] is the voice engine's own 10 ms of sound (floats, written back in place).
JNIEXPORT void JNICALL Java_com_falcum_destinova_VoiceClean_nativeProcess(JNIEnv *env, jclass cls, jlong handle,
                                                                           jobject buffer, jint frames) {
  float *samples = (float *)(*env)->GetDirectBufferAddress(env, buffer);
  const jlong capacity = (*env)->GetDirectBufferCapacity(env, buffer);
  if (!samples || capacity <= 0) return;
  int n = frames;
  if ((jlong)n * (jlong)sizeof(float) > capacity) n = (int)(capacity / (jlong)sizeof(float));
  voice_clean_process((VoiceClean *)(intptr_t)handle, samples, n, frames * 100);
}
