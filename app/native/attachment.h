// Expose the attachment worker from the Windows executable or Android
// shared object even when the Rust archive symbols are hidden.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
int32_t attachment_aes_rs(const uint8_t*, const uint8_t*, size_t, uint8_t*, size_t, int32_t);
#ifdef _WIN32
__declspec(dllexport)
#else
__attribute__((visibility("default"), used))
#endif
int32_t destinova_attachment_aes_v1(const uint8_t* key, const uint8_t* aad, size_t aad_size,
                                    uint8_t* packet, size_t size, int32_t seal) {
  return attachment_aes_rs(key, aad, aad_size, packet, size, seal);
}
#ifdef __cplusplus
}
#endif
