#pragma once

#include <codecapi.h>
#include <mftransform.h>
#include <utility>
#include <wchar.h>

namespace destinova {
inline bool IsAmdEncoder(IMFActivate* encoder) {
  wchar_t vendor[64] = {};
  return SUCCEEDED(encoder->GetString(MFT_ENUM_HARDWARE_VENDOR_ID_Attribute,
                                      vendor, 64, nullptr)) &&
         _wcsicmp(vendor, L"VEN_1002") == 0;
}

// Keep the usual ordering as a fallback on systems without an AMD
// transform for the requested format (e.g. AV1 on RX 6000).
inline void PreferAmdEncoder(IMFActivate** encoders, UINT32 count) {
  for (UINT32 i = 0; i < count; ++i) {
    if (IsAmdEncoder(encoders[i])) {
      std::swap(encoders[0], encoders[i]);
      return;
    }
  }
}

// Optional driver hints. Never change the negotiated resolution or bitrate.
inline bool RequestRealtime(ICodecAPI* api) {
  VARIANT value = {};
  value.vt = VT_BOOL;
  value.boolVal = VARIANT_TRUE;
  return SUCCEEDED(api->SetValue(&CODECAPI_AVEncCommonRealTime, &value));
}
}  // namespace destinova
