#ifndef RUNNER_GLASS_H_
#define RUNNER_GLASS_H_

namespace glass {

enum class Style { Off, Acrylic, Wallpaper, Clear, Blur, Plain, Custom };
enum class Result { Applied, UsingClear, Failed };

// A system backdrop and a window accent are mutually exclusive. Remove the old effect and
// set its replacement LAST: changing the frame or disabling a backdrop after enabling an
// accent can leave black in place of the desktop. Keep the requested style for the next restore.
template <typename Accent, typename Backdrop, typename Extend>
Result Apply(Style requested, bool active, bool reset, Accent accent, Backdrop backdrop, Extend extend) {
  constexpr int none = 1, mica = 2, acrylic = 3;
  constexpr int disabled = 0, transparent = 2, blur = 3, clear = 4;
  if (reset || requested == Style::Off || requested == Style::Acrylic || requested == Style::Wallpaper) {
    accent(disabled, 0);
  }
  if (requested == Style::Off) {
    backdrop(none);
    extend(false);
    return Result::Applied;
  }

  // Inactive system acrylic is solid grey. Use the live acrylic blur until focus returns.
  // Never substitute a view of other windows for the user's wallpaper-only choice.
  if (requested == Style::Wallpaper || (requested == Style::Acrylic && active)) {
    if (reset) backdrop(none);
    if (extend(true) && backdrop(requested == Style::Wallpaper ? mica : acrylic)) return Result::Applied;
    if (requested == Style::Wallpaper) return Result::Failed;
  }

  backdrop(none);
  // Only Windows 10's plain blur needs the extended frame. On Windows 11 it covers the accent.
  if (!extend(requested == Style::Blur)) return Result::Failed;
  // Custom's blur is a window of its own under this one (glass_pane.h): this one only lets it show through.
  if (requested == Style::Plain || requested == Style::Custom) return accent(transparent, 0) ? Result::Applied : Result::Failed;
  if (requested == Style::Blur) return accent(blur, 0) ? Result::Applied : Result::Failed;
  if (!accent(clear, 0x01000000u)) return Result::Failed;
  return requested == Style::Acrylic && active ? Result::UsingClear : Result::Applied;
}

}  // namespace glass

#endif  // RUNNER_GLASS_H_
