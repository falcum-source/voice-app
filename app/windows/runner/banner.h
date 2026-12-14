#ifndef RUNNER_BANNER_H_
#define RUNNER_BANNER_H_

// Notifications in the Windows app's own style (lib/ui/banner.dart): a rounded card that slides down at the top
// middle of the screen in front, like a phone's, with the sender's picture, their name, where it's from and the
// message. It stays a few seconds (longer while the mouse is on it); clicking it opens the chat, dragging it up sends
// it away. A call ringing for you gets Decline and Answer buttons and stays while it rings. A window of its own that
// never takes the keyboard (a game in front keeps it), drawn with GDI+ (its words with DirectWrite, for emojis) and
// kept out of shared screens. It never touches the main window or its see-through glass.

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace banner {

struct Content {
  std::wstring title;     // who it's from
  std::wstring subtitle;  // where: "#general - Server" ("" for a DM)
  std::wstring text;      // the message; each U+FFFC in it is the next of [emojis]
  std::string target;     // what clicking it opens (given back to on_click)
  std::string about;      // what reading it is about (Hide takes it away)
  std::vector<uint8_t> picture;  // the sender's picture: width x height, red green blue alpha, top row first
  int picture_width = 0;
  int picture_height = 0;
  // Custom emojis' pictures (red green blue alpha, top row first), in the order of the U+FFFCs in [text].
  struct Emoji {
    std::vector<uint8_t> rgba;
    int width = 0;
    int height = 0;
  };
  std::vector<Emoji> emojis;
  uint32_t color = 0;  // without a picture: a circle of this colour (0xAARRGGBB) with the title's first letter
  // A call ringing for you: a red Decline and a green Answer button on the right, clicking one gives its target to
  // on_click. Such a card stays until Hide (the call stops ringing) or it's flicked up. Both "" for a message.
  std::string answer;
  std::string decline;
};

// Shows [content] (in place of the one showing, if any). [on_click] hears its target when it's clicked.
void Show(const Content& content, std::function<void(const std::string&)> on_click);

// Takes it away if it's about [about] (it's been read).
void Hide(const std::string& about);

// Takes it away at once (the app is closing).
void Close();

}  // namespace banner

#endif  // RUNNER_BANNER_H_
