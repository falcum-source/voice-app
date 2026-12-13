#include <jni.h>
#include <cstdint>

#ifdef DESTINOVA_DFN
extern "C" void screen_sound_push(float*, uint64_t, const int16_t*, size_t);
extern "C" double screen_sound_mix(const float*, uint64_t, double, float*, size_t, uint32_t);

// Only the small audio block is pinned. The ring is a direct FloatBuffer.
static float* Ring(JNIEnv* env, jobject ring) {
  if (!ring || env->GetDirectBufferCapacity(ring) != 48000) return nullptr;
  auto* p = env->GetDirectBufferAddress(ring);
  return reinterpret_cast<uintptr_t>(p) % alignof(float) ? nullptr : static_cast<float*>(p);
}
#endif

extern "C" JNIEXPORT jboolean JNICALL Java_com_destinovacall_app_ScreenMixer_available(JNIEnv*, jclass) {
#ifdef DESTINOVA_DFN
  return JNI_TRUE;
#else
  return JNI_FALSE;
#endif
}

extern "C" JNIEXPORT jboolean JNICALL Java_com_destinovacall_app_ScreenMixer_pushNative(
    JNIEnv* env, jclass, jobject ring, jlong written, jshortArray input, jint n) {
#ifdef DESTINOVA_DFN
  auto* dst = Ring(env, ring);
  if (!dst || !input || n <= 0 || n > 960 || n > env->GetArrayLength(input)) return JNI_FALSE;
  auto* data = static_cast<jshort*>(env->GetPrimitiveArrayCritical(input, nullptr));
  if (!data) return JNI_FALSE;
  screen_sound_push(dst, written, data, n);
  env->ReleasePrimitiveArrayCritical(input, data, JNI_ABORT);
  return JNI_TRUE;
#else
  return JNI_FALSE;
#endif
}

extern "C" JNIEXPORT jdouble JNICALL Java_com_destinovacall_app_ScreenMixer_mixNative(
    JNIEnv* env, jclass, jobject ring, jlong written, jdouble pos, jfloatArray block, jint n, jint rate) {
#ifdef DESTINOVA_DFN
  auto* src = Ring(env, ring);
  if (!src || !block || n <= 0 || n > 960 || n > env->GetArrayLength(block) || rate <= 0) return -1;
  auto* data = static_cast<jfloat*>(env->GetPrimitiveArrayCritical(block, nullptr));
  if (!data) return -1;
  const double next = screen_sound_mix(src, written, pos, data, n, rate);
  env->ReleasePrimitiveArrayCritical(block, data, 0);
  return next;
#else
  return -1;
#endif
}

#ifdef DESTINOVA_DFN
extern "C" void stereo_broadcast(const float*, const float*, uint8_t*, size_t);
#endif

// Copy the two short blocks before mixing. Do not hold a critical JNI
// array while requesting another, or recycle bytes handed to the encoder.
extern "C" JNIEXPORT jboolean JNICALL Java_com_destinovacall_app_ScreenMixer_broadcastNative(
    JNIEnv* env, jclass, jfloatArray phone, jfloatArray voice, jbyteArray output) {
#ifdef DESTINOVA_DFN
  constexpr int frames = 480;
  if (!phone || !voice || !output || env->GetArrayLength(phone) != frames * 2 ||
      env->GetArrayLength(voice) != frames || env->GetArrayLength(output) != frames * 4) return JNI_FALSE;
  float playback[frames * 2], mic[frames];
  uint8_t pcm[frames * 4];
  env->GetFloatArrayRegion(phone, 0, frames * 2, playback);
  env->GetFloatArrayRegion(voice, 0, frames, mic);
  stereo_broadcast(playback, mic, pcm, frames);
  env->SetByteArrayRegion(output, 0, frames * 4, reinterpret_cast<const jbyte*>(pcm));
  return JNI_TRUE;
#else
  return JNI_FALSE;
#endif
}
