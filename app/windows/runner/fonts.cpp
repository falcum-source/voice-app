// The fonts installed on this computer, by family name, for Settings → Appearance → "A font on this computer"
// (lib/ui/font_choices.dart): asked of DirectWrite, which is where Flutter looks a family up by its name, so every
// name given here is one the app can draw with.
#include "desktop.h"

#include <dwrite.h>

#include <string>
#include <utility>
#include <vector>

namespace desktop {

namespace {

// The family's name in English (the one that's found on every Windows), else the first it has.
std::wstring FamilyName(IDWriteFontFamily* family) {
  std::wstring name;
  IDWriteLocalizedStrings* names = nullptr;
  if (FAILED(family->GetFamilyNames(&names)) || !names) return name;
  UINT32 index = 0;
  BOOL found = FALSE;
  if (FAILED(names->FindLocaleName(L"en-us", &index, &found)) || !found) index = 0;
  UINT32 length = 0;
  if (names->GetCount() > index && SUCCEEDED(names->GetStringLength(index, &length)) && length > 0) {
    std::wstring text(static_cast<size_t>(length) + 1, L'\0');
    if (SUCCEEDED(names->GetString(index, text.data(), length + 1))) {
      text.resize(length);
      name = std::move(text);
    }
  }
  names->Release();
  return name;
}

}  // namespace

std::vector<std::wstring> InstalledFonts() {
  std::vector<std::wstring> fonts;
  IDWriteFactory* factory = nullptr;
  if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory),
                                 reinterpret_cast<IUnknown**>(&factory))) ||
      !factory) {
    return fonts;
  }
  IDWriteFontCollection* collection = nullptr;
  if (SUCCEEDED(factory->GetSystemFontCollection(&collection, FALSE)) && collection) {
    const UINT32 count = collection->GetFontFamilyCount();
    fonts.reserve(count);
    for (UINT32 i = 0; i < count; i++) {
      IDWriteFontFamily* family = nullptr;
      if (FAILED(collection->GetFontFamily(i, &family)) || !family) continue;
      std::wstring name = FamilyName(family);
      if (!name.empty()) fonts.push_back(std::move(name));
      family->Release();
    }
    collection->Release();
  }
  factory->Release();
  return fonts;
}

}  // namespace desktop
