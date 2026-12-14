// Expose only the versioned entry point. Android hides static library symbols
// and iOS dead-strips unused code, so keep this wrapper in the app target.
#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
uint8_t *destinova_core_v1(uint32_t op, uint8_t *input, uint32_t length);
#ifdef _WIN32
__declspec(dllexport)
#else
__attribute__((visibility("default"), used))
#endif
uint8_t *destinova_app_v1(uint32_t op, uint8_t *input, uint32_t length) {
  return destinova_core_v1(op, input, length);
}
#ifdef __cplusplus
}
#endif
