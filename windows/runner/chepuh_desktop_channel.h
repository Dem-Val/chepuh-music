#ifndef RUNNER_CHEPUH_DESKTOP_CHANNEL_H_
#define RUNNER_CHEPUH_DESKTOP_CHANNEL_H_

#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shobjidl.h>
#include <windows.h>

#include <memory>
#include <string>
#include <vector>

class ChePuhDesktopChannel {
 public:
  ChePuhDesktopChannel(HWND hwnd, flutter::FlutterViewController* controller);
  ~ChePuhDesktopChannel();

  // Returns true if the message was fully handled.
  bool HandleWindowMessage(UINT message, WPARAM wparam, LPARAM lparam,
                           LRESULT* result);

 private:
  void SetupChannel();
  void InitTaskbarList();
  void CreateIcons();
  void DestroyIcons();
  void ApplyThumbbar(bool enabled, bool is_playing);
  void SetThumbnailEnabled(bool enabled);
  void SendIconicThumbnail(int max_width, int max_height);
  void UpdateHotkeys(bool enabled, const flutter::EncodableMap* bindings);
  void UnregisterAllHotkeys();
  void EmitAction(const std::string& action);

  static HICON CreateGlyphIcon(int glyph_kind);
  static bool ParseHotkeyCombo(const std::string& combo, UINT* mods, UINT* vk);

  HWND hwnd_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  ITaskbarList3* taskbar_ = nullptr;
  UINT msg_taskbar_created_ = 0;

  bool thumbbar_enabled_ = true;
  bool thumbbar_added_ = false;
  bool is_playing_ = false;

  HICON icon_prev_ = nullptr;
  HICON icon_play_ = nullptr;
  HICON icon_pause_ = nullptr;
  HICON icon_next_ = nullptr;

  bool thumbnail_enabled_ = true;
  int cover_width_ = 0;
  int cover_height_ = 0;
  std::vector<uint8_t> cover_bgra_;

  static constexpr UINT kBtnPrev = 1001;
  static constexpr UINT kBtnPlayPause = 1002;
  static constexpr UINT kBtnNext = 1003;

  static constexpr int kHkPlayPause = 2001;
  static constexpr int kHkNext = 2002;
  static constexpr int kHkPrev = 2003;
  static constexpr int kHkLike = 2004;
};

#endif  // RUNNER_CHEPUH_DESKTOP_CHANNEL_H_
