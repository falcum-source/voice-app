#ifndef RUNNER_OVERLAY_H_
#define RUNNER_OVERLAY_H_

// The in-game overlay (Settings > Voice & audio, see lib/game_overlay.dart): who's in your voice call, with a green
// ring on whoever is talking, in a corner of the screen over the game. It's a window of its own, see-through and
// clicked through (the game keeps the mouse and keyboard), drawn with GDI+ and kept above other windows. It never
// touches the main window or its see-through glass. Games in exclusive full screen draw over every window, so it
// shows over games in borderless or windowed mode. With Settings::as_window it's a normal window instead, for
// recording.

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace overlay {

struct Member {
  std::wstring name;
  std::string picture;  // the key of a picture given to SetPicture; "" for none (a coloured circle with an initial)
  uint32_t color = 0;   // the circle's colour without a picture, 0xAARRGGBB
  bool speaking = false;
  bool muted = false;
  bool deafened = false;
  bool you = false;
};

struct Settings {
  bool on = false;            // in a call, with the overlay turned on
  int corner = 0;             // 0 top left, 1 top right, 2 bottom left, 3 bottom right, 4 your own spot (place_x/y)
  // Your own spot (corner 4), as a share of the screen's width and height: the side it's on (left or right half, top
  // or bottom half) is the edge it's held by, so it grows away from it as people join. See SetOnPlaced.
  double place_x = 0;
  double place_y = 0;
  bool moving = false;        // being placed: shown over everything (the app too) and dragged with the mouse
  double size = 1;            // 0.8 small, 1 normal, 1.25 large
  double opacity = 0.9;       // of the whole overlay
  bool only_talking = false;  // only the people talking (and no one while nobody is)
  bool only_full_screen = true;  // only while the window in front covers its whole screen (a game, mostly)
  // Shown as a normal window instead (on the taskbar, moved and sized like any other, not over games), so OBS and
  // other recorders can capture it as a window. Off by default: the overlay as above.
  bool as_window = false;
  bool green_background = false;  // the window's background: a green screen for OBS's chroma key, else dark
};

// Keeps [rgba] (width x height, red green blue alpha, not premultiplied, top row first) as the picture [key].
void SetPicture(const std::string& key, int width, int height, const std::vector<uint8_t>& rgba);

// What the overlay shows (it hides while one of the app's own windows is in front: the call is on screen there).
void Update(const Settings& settings, const std::wstring& title, const std::vector<Member>& members);

// Called when you've dragged it to a new spot (while Settings::moving): place_x and place_y as above.
void SetOnPlaced(std::function<void(double x, double y)> callback);

// Takes the overlay away (the app is closing).
void Close();

}  // namespace overlay

#endif  // RUNNER_OVERLAY_H_
