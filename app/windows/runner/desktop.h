#ifndef RUNNER_DESKTOP_H_
#define RUNNER_DESKTOP_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

// What the Windows app does outside its own window: the unread number and being in a voice channel on its taskbar
// button, flashing the button, the push-to-talk key (heard even while a game has the keyboard) and the microphone's
// level in Windows.
namespace desktop {

// Shows [count] in a red dot on the window's taskbar button (none when 0). [in_call]: you're in a voice channel or
// call, shown as a green dot with headphones, or a green ring round the red one when there's unread too. Gives what
// went wrong, or "" if it worked.
std::string SetBadge(HWND window, int count, bool in_call);

// Puts the badge back once the taskbar button exists (Windows' "TaskbarButtonCreated" message).
void TaskbarButtonCreated(HWND window);

// Flashes the taskbar button until the window is opened (if it isn't in front already).
void Flash(HWND window);

// Whether the window is the one in front, taking the keyboard.
bool IsFocused(HWND window);

// Brings [to] in front with the keyboard, even when another app has it (a game, or Explorer right after dropping files
// from it). Windows only lets the app in front (or the one that had the last input) do that: joining that app's input
// for a moment lets it, else a tap of Alt counts as input of ours.
void TakeForeground(HWND to);

// The push-to-talk key: a virtual-key code (VK_*; 4, 5 and 6 are the middle and side mouse buttons), or 0 for none.
// [on_change] hears it go down (true) and up (false), from anywhere in Windows. With [held], also that it's down
// already.
void SetPushToTalkKey(int key, bool held, std::function<void(bool)> on_change);

// The mute ([0]), deafen ([1]) and in-game chat ([2]) shortcuts: each a virtual-key code | modifiers << 16 (Ctrl 1,
// Shift 2, Alt 4), or 0 for none. [on_press] hears which one was pressed, from anywhere in Windows (once per press, not while held).
void SetToggleKeys(int mute, int deafen, int chat, std::function<void(int)> on_press);

// Waits for the next key or mouse button (not the left or right button) pressed anywhere and gives its code, the
// modifiers held with it (Ctrl 1, Shift 2, Alt 4) and its name. Escape alone cancels it (code 0). With [combo],
// Ctrl, Shift, Alt and Windows on their own are skipped: they only count as held with the key.
void CaptureKey(bool combo, std::function<void(int, int, const std::wstring&)> on_key);

// The name of a virtual-key code, as Windows writes it ("F", "Caps Lock", "Mouse 4").
std::wstring KeyName(int key);

// The level of the microphone whose name is [name] (as Windows lists it; the default one when not found), 0 to 1;
// -1 if it can't be read.
double MicLevel(const std::wstring& name);
bool SetMicLevel(const std::wstring& name, double level);

// Keeps Windows from turning other apps' sound down while the app is in a call (Windows' "Communications" setting,
// 80% quieter by default, starts when a voice stream opens). Set on the app's sound on every sound device; called
// at startup and again before joining a voice channel (a device may have been plugged in since). Always from the same
// thread, one that stays: opening each device's sessions can take long, so not the window's (flutter_window.cpp).
void DontDuckOtherSounds();
// [keep] false: set, but not held (from a thread whose COM ends with it).
void DontDuckOtherSounds(bool keep);

// Windows' own "Communications" setting (Sound control panel, Communications tab), for the user: 0 mute other
// sounds, 1 reduce them by 80% (Windows' default), 2 by 50%, 3 do nothing. For when the app's own opt-out isn't heard
// (some sound drivers and Windows versions).
int WindowsDucking();

// For the performance report: what's playing on each sound output now, with each program's own volume ("Speakers:
// Spotify.exe 100%, destinova.exe 100%"; "" for nothing). Programs that turn others down show here. Asks every device
// too, so on that same thread.
std::wstring SoundSessions();
// Each time Windows turned other sounds down for a call (and back up) since last asked, with the program whose
// stream made it do so. Watched from startup (DontDuckOtherSoundsSoon).
std::vector<std::wstring> TakeSoundLog();
bool SetWindowsDucking(int setting);

// The id of Windows' default microphone ([input]) or sound output, the ones other apps use; "" if there's none.
// WebRTC otherwise plays a call on Windows' default *communications* device and records from the first microphone in
// its list: on some PCs that's another device, or a Bluetooth headset's call (hands-free) side, which turns the
// headset's sound down and worse for everything once someone joins, or makes Windows turn other sounds down. The app
// uses these instead (voice.dart, _defaultOutput and _windowsMic).
std::wstring DefaultDeviceId(bool input);

// The sound output with the id [id] (as the voice engine lists it), or Windows' default one for "": its form factor
// (PKEY_AudioEndpoint_FormFactor: 3 headphones, 5 headset, 1 speakers, ...; -1 if unknown) and its name. Echo
// cancellation is turned off on headphones and headsets (voice.dart, headphones.dart).
struct OutputKind {
  int form_factor = -1;
  std::wstring name;
};
OutputKind OutputDevice(const std::wstring& id);

// The same, on a thread of its own (at startup, so the window doesn't wait for the sound devices); and from then on,
// each new session of the app's (on any device, plugged in later too) is opted out as it opens.
void DontDuckOtherSoundsSoon();

// In a call: Windows runs the app at full speed also while a full-screen game covers its window. Windows 11 otherwise
// slows covered programs down and keeps time for them in steps of up to 16 ms, which a shared screen's frames, the
// packets they're sent in and the call's sound can't do with. Off again after the call, so it takes nothing extra then.
void FullSpeed(bool on);

// Shared screens leave the mouse pointer out while it's hidden (as games hide it). The screen capture
// (libwebrtc.dll, from flutter_webrtc) draws its default arrow when Windows reports the pointer hidden, so its
// GetCursorInfo is answered here: a hidden pointer comes back as "suppressed", which it leaves out.
void LeaveHiddenPointerOutOfShares();

// How much the app uses, for the performance report (Settings → Performance). The processor and memory are read when
// asked (the change since the ask before); the graphics card on a thread of its own every 2 seconds while asked for (it
// stops 15 seconds after the last ask), so asking never waits on Windows' slow GPU counters.
struct GpuEngineUse {
  std::string adapter;  // the graphics card's name
  std::string engine;   // Windows' engine type: "3D", "VideoEncode", "VideoDecode", "Copy", ...
  double percent;       // the busiest of this app's engines of that type on that card
};
struct Usage {
  bool ready = false;            // false until two readings have been taken (usage is the change between them)
  double cpu_percent = -1;       // this app, of the whole processor (every core busy = 100)
  double system_cpu_percent = -1;  // the whole computer, the same way
  int cores = 0;                 // logical processors
  double memory_mb = -1;         // this app's own memory (private bytes)
  double private_ram_mb = -1;    // private working set (Task Manager, Processes)
  double gpu_memory_mb = -1;     // this app's memory on graphics cards (dedicated)
  std::vector<GpuEngineUse> gpu;  // empty where Windows has no GPU counters (before Windows 10 1709)
};
struct ReceiverUsage {
  double cpu = -1;
  double ram = -1;
  double commit = -1;
  double decode = -1;
  double render = -1;
};
Usage ReadUsage(DWORD receiver_pid, ReceiverUsage& receiver);

// Where the app's processor time and memory go, for the performance report while it records (dearer than ReadUsage:
// it looks at every thread and at all of the app's memory, tens of milliseconds). Always from the same thread, and not
// the window's (flutter_window.cpp).
struct ThreadUse {
  std::string name;  // the thread's own name if it has one, and the program file it runs from ("libwebrtc.dll")
  double percent;    // of one core, since the reading before; threads with the same name are added up
};
struct UsageDetail {
  std::vector<ThreadUse> threads;  // the busiest first, at most 12; empty on the first reading
  int thread_count = 0;
  double working_set_mb = -1;   // in the computer's memory right now
  double private_mb = -1;       // the app's own memory in use (what "memory" counts), by walking through it
  double heaps_mb = -1;         // of that, in Windows' heaps: native code's own (WebRTC, the engine, drivers); this
  double heaps_used_mb = -1;    //   and what's handed out of them (the rest is kept free) up to a minute old
  double big_blocks_mb = -1;    // of the private memory, in blocks of 16 MB or more (picture and video buffers,
  int big_blocks = 0;           //   Dart's memory), and how many
  std::string big_blocks_detail;  // each of them: "17 MB of 64 reserved (graphics), 16 MB, …"
  double image_mb = -1;         // program files (the app's and Windows' DLLs)
  double mapped_mb = -1;        // files and shared memory mapped in
};
UsageDetail ReadUsageDetail();

// The processor's name ("AMD Ryzen 7 5800X 8-Core Processor") and the graphics cards' ("NVIDIA GeForce RTX 3070").
std::string ProcessorName();
std::vector<std::string> GraphicsCards();

// Ends the usage thread (from Stop).
void StopUsage();

// Takes the hooks away (when the window closes).
void Stop();

// Where the window was when the app last closed (kept in the registry, for each installed copy of the app): its
// bounds when not maximised, in physical pixels on the screen, and whether it was maximised. False if nothing is
// saved yet, or that place is no longer on any screen (a monitor was unplugged).
bool SavedPlacement(RECT* bounds, bool* maximized);

// Where the window should first open without a saved place: centred on the main screen, as big as fits up to
// 1280 x 800 (at that screen's scaling).
RECT DefaultPlacement(int width = 1280, int height = 800);

// The window was moved, resized, maximised or restored: remembered, and saved a moment later (not at every step of a
// drag). Minimised or hidden doesn't count.
void PlacementChanged(HWND window);

// Saves now if a save is waiting (the window is closing).
void SavePlacementNow();

// A video's picture, as Windows shows it for the file (its own thumbnail, from near the start), at most [size] on its
// long side: [pixels] blue, green, red, unused, top row first. False when Windows can't make one (no thumbnail for that
// kind of video, or it can't be read).
bool VideoFrame(const std::wstring& path, int size, int* width, int* height, std::vector<uint8_t>* pixels);

// The other apps with a window open (games.cpp), one entry each: the program's full path, its window's title, and
// whether one of its windows is in front or covers its whole screen. For "what you're playing" (lib/activity.dart).
struct RunningApp {
  std::wstring path;
  std::wstring title;
  bool foreground = false;
  bool fullscreen = false;
  std::wstring name;  // the program's own name for itself (FileDescription), "" if it has none
  bool game = false;  // Windows takes it for a game: on Game Bar's list, or full screen with DirectX in front
};
std::vector<RunningApp> RunningApps();

// The Spotify app's window title while it plays a song ("Artist - Song"), hidden windows included (closed to the
// tray, Spotify keeps playing in a hidden window); "" when it isn't running or nothing plays.
std::wstring SpotifyTitle();

// The icon of the program at [path] (as Explorer shows it), about [size] pixels: [pixels] blue, green, red, alpha, top
// row first. False when it has none that can be read. [from_window]: the icon its open window shows (the taskbar's)
// comes first: an emulator's window shows the game's icon, its program the emulator's.
bool AppIcon(const std::wstring& path, int size, bool from_window, int* width, int* height,
             std::vector<uint8_t>* pixels);

// The fonts installed on this computer (fonts.cpp), by family name ("Segoe UI", "Comic Sans MS"), as the app can ask
// for them. Empty if Windows can't say.
std::vector<std::wstring> InstalledFonts();

// The window's own icon (title bar, taskbar button, Alt+Tab) and the tray icon, drawn by the app in its appearance's
// colours (lib/ui/app_logo.dart): [sizes] pixels square each, [pixels] straight red, green, blue, alpha, top row
// first. The size nearest each place's is used. None: the app's own icon (resources) again. Only WM_SETICON and the
// tray icon: nothing here touches the see-through glass.
void SetAppIcon(HWND window, const std::vector<int>& sizes, const std::vector<std::vector<uint8_t>>& pixels);

// The icon of the app's shortcuts (Start menu, desktop, and the taskbar's pinned button, which shows the shortcut's
// icon rather than the window's): [ico] is the app's logo in the appearance's colours as an .ico file, saved as
// %LOCALAPPDATA%\Destinova\app-icons\icon-<name>.ico; empty: the installed destinova.ico again. Only shortcuts that
// start this destinova.exe are changed, on a thread of its own; Windows is then told to show the new icon.
void SetShortcutIcon(const std::vector<uint8_t>& ico, const std::wstring& name);

}  // namespace desktop

#endif  // RUNNER_DESKTOP_H_
