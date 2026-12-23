#include "chepuh_desktop_channel.h"

#include <dwmapi.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <sstream>

#ifndef DWMWA_FORCE_ICONIC_REPRESENTATION
#define DWMWA_FORCE_ICONIC_REPRESENTATION 7
#endif
#ifndef DWMWA_HAS_ICONIC_BITMAP
#define DWMWA_HAS_ICONIC_BITMAP 10
#endif
#ifndef WM_DWMSENDICONICTHUMBNAIL
#define WM_DWMSENDICONICTHUMBNAIL 0x0323
#endif
#ifndef WM_DWMSENDICONICLIVEPREVIEWBITMAP
#define WM_DWMSENDICONICLIVEPREVIEWBITMAP 0x0326
#endif
#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif

namespace {

std::string ToUpper(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](unsigned char c) { return static_cast<char>(std::toupper(c)); });
  return s;
}

std::string Trim(const std::string& s) {
  const auto start = s.find_first_not_of(" \t\r\n");
  if (start == std::string::npos) return "";
  const auto end = s.find_last_not_of(" \t\r\n");
  return s.substr(start, end - start + 1);
}

// Simple software rasterizer for crisp 16x16 white-on-transparent transport icons.
// glyph_kind: 0 = prev, 1 = play, 2 = pause, 3 = next
HBITMAP CreateColorBitmap16(int glyph_kind, uint32_t** out_bits) {
  constexpr int kSize = 16;
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = kSize;
  bi.bmiHeader.biHeight = -kSize;  // top-down
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;

  void* raw = nullptr;
  HBITMAP bmp = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &raw, nullptr, 0);
  if (!bmp || !raw) {
    *out_bits = nullptr;
    return nullptr;
  }
  auto* px = static_cast<uint32_t*>(raw);
  std::fill(px, px + kSize * kSize, 0x00000000u);

  auto put = [&](int x, int y, uint8_t a) {
    if (x < 0 || x >= kSize || y < 0 || y >= kSize) return;
    px[y * kSize + x] = (static_cast<uint32_t>(a) << 24) |
                        (static_cast<uint32_t>(a) << 16) |
                        (static_cast<uint32_t>(a) << 8) |
                        static_cast<uint32_t>(a);
  };

  if (glyph_kind == 2) {
    // Pause: two vertical bars
    for (int y = 3; y <= 12; ++y) {
      for (int x = 4; x <= 6; ++x) put(x, y, 255);
      for (int x = 9; x <= 11; ++x) put(x, y, 255);
    }
  } else if (glyph_kind == 1) {
    // Play: right-pointing triangle
    for (int y = 3; y <= 12; ++y) {
      int dist = std::abs(y - 7);
      if (y > 7) dist = y - 8;
      int max_x = 12 - dist;
      for (int x = 4; x <= max_x; ++x) put(x, y, 255);
    }
  } else if (glyph_kind == 3) {
    // Next: triangle + right bar
    for (int y = 4; y <= 11; ++y) {
      int dist = std::abs(y - 7);
      if (y > 7) dist = y - 8;
      int max_x = 9 - dist;
      for (int x = 3; x <= max_x; ++x) put(x, y, 255);
    }
    for (int y = 4; y <= 11; ++y) {
      put(11, y, 255);
      put(12, y, 255);
    }
  } else {
    // Prev: left bar + left-pointing triangle
    for (int y = 4; y <= 11; ++y) {
      put(3, y, 255);
      put(4, y, 255);
    }
    for (int y = 4; y <= 11; ++y) {
      int dist = std::abs(y - 7);
      if (y > 7) dist = y - 8;
      int min_x = 6 + dist;
      for (int x = min_x; x <= 12; ++x) put(x, y, 255);
    }
  }

  *out_bits = px;
  return bmp;
}

}  // namespace

ChePuhDesktopChannel::ChePuhDesktopChannel(
    HWND hwnd, flutter::FlutterViewController* controller)
    : hwnd_(hwnd) {
  msg_taskbar_created_ = RegisterWindowMessageW(L"TaskbarButtonCreated");
  CreateIcons();
  InitTaskbarList();
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      controller->engine()->messenger(), "com.chepuh.desktop",
      &flutter::StandardMethodCodec::GetInstance());
  SetupChannel();
}

ChePuhDesktopChannel::~ChePuhDesktopChannel() {
  UnregisterAllHotkeys();
  DestroyIcons();
  if (taskbar_) {
    taskbar_->Release();
    taskbar_ = nullptr;
  }
}

void ChePuhDesktopChannel::CreateIcons() {
  icon_prev_ = CreateGlyphIcon(0);
  icon_play_ = CreateGlyphIcon(1);
  icon_pause_ = CreateGlyphIcon(2);
  icon_next_ = CreateGlyphIcon(3);
}

void ChePuhDesktopChannel::DestroyIcons() {
  if (icon_prev_) DestroyIcon(icon_prev_);
  if (icon_play_) DestroyIcon(icon_play_);
  if (icon_pause_) DestroyIcon(icon_pause_);
  if (icon_next_) DestroyIcon(icon_next_);
  icon_prev_ = icon_play_ = icon_pause_ = icon_next_ = nullptr;
}

HICON ChePuhDesktopChannel::CreateGlyphIcon(int glyph_kind) {
  uint32_t* bits = nullptr;
  HBITMAP color = CreateColorBitmap16(glyph_kind, &bits);
  if (!color) return nullptr;
  HBITMAP mask = CreateBitmap(16, 16, 1, 1, nullptr);
  ICONINFO ii{};
  ii.fIcon = TRUE;
  ii.hbmColor = color;
  ii.hbmMask = mask;
  HICON icon = CreateIconIndirect(&ii);
  DeleteObject(color);
  if (mask) DeleteObject(mask);
  return icon;
}

void ChePuhDesktopChannel::InitTaskbarList() {
  if (taskbar_) return;
  CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                   IID_PPV_ARGS(&taskbar_));
  if (taskbar_) {
    taskbar_->HrInit();
  }
}

void ChePuhDesktopChannel::SetupChannel() {
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        const auto* args =
            std::get_if<flutter::EncodableMap>(call.arguments());

        if (method == "updateThumbbar") {
          bool enabled = true;
          bool playing = false;
          if (args) {
            if (auto it = args->find(flutter::EncodableValue("enabled"));
                it != args->end()) {
              if (auto* b = std::get_if<bool>(&it->second)) enabled = *b;
            }
            if (auto it = args->find(flutter::EncodableValue("isPlaying"));
                it != args->end()) {
              if (auto* b = std::get_if<bool>(&it->second)) playing = *b;
            }
          }
          ApplyThumbbar(enabled, playing);
          result->Success();
          return;
        }

        if (method == "setThumbnailEnabled") {
          bool enabled = true;
          if (args) {
            if (auto it = args->find(flutter::EncodableValue("enabled"));
                it != args->end()) {
              if (auto* b = std::get_if<bool>(&it->second)) enabled = *b;
            }
          }
          SetThumbnailEnabled(enabled);
          result->Success();
          return;
        }

        if (method == "setCoverThumbnail") {
          if (args) {
            int w = 0, h = 0;
            const std::vector<uint8_t>* bgra = nullptr;
            if (auto it = args->find(flutter::EncodableValue("width"));
                it != args->end()) {
              if (auto* v = std::get_if<int32_t>(&it->second)) w = *v;
            }
            if (auto it = args->find(flutter::EncodableValue("height"));
                it != args->end()) {
              if (auto* v = std::get_if<int32_t>(&it->second)) h = *v;
            }
            if (auto it = args->find(flutter::EncodableValue("bgra"));
                it != args->end()) {
              bgra = std::get_if<std::vector<uint8_t>>(&it->second);
            }
            if (w > 0 && h > 0 && bgra &&
                bgra->size() >= static_cast<size_t>(w) * h * 4) {
              cover_width_ = w;
              cover_height_ = h;
              cover_bgra_ = *bgra;
              if (thumbnail_enabled_) {
                BOOL on = TRUE;
                DwmSetWindowAttribute(hwnd_, DWMWA_FORCE_ICONIC_REPRESENTATION,
                                      &on, sizeof(on));
                DwmSetWindowAttribute(hwnd_, DWMWA_HAS_ICONIC_BITMAP, &on,
                                      sizeof(on));
                DwmInvalidateIconicBitmaps(hwnd_);
              }
            }
          }
          result->Success();
          return;
        }

        if (method == "clearCoverThumbnail") {
          cover_bgra_.clear();
          cover_width_ = cover_height_ = 0;
          BOOL off = FALSE;
          DwmSetWindowAttribute(hwnd_, DWMWA_FORCE_ICONIC_REPRESENTATION, &off,
                                sizeof(off));
          DwmSetWindowAttribute(hwnd_, DWMWA_HAS_ICONIC_BITMAP, &off,
                                sizeof(off));
          result->Success();
          return;
        }

        if (method == "setHotkeys") {
          bool enabled = false;
          const flutter::EncodableMap* bindings = nullptr;
          if (args) {
            if (auto it = args->find(flutter::EncodableValue("enabled"));
                it != args->end()) {
              if (auto* b = std::get_if<bool>(&it->second)) enabled = *b;
            }
            if (auto it = args->find(flutter::EncodableValue("bindings"));
                it != args->end()) {
              bindings = std::get_if<flutter::EncodableMap>(&it->second);
            }
          }
          UpdateHotkeys(enabled, bindings);
          result->Success();
          return;
        }

        result->NotImplemented();
      });
}

void ChePuhDesktopChannel::ApplyThumbbar(bool enabled, bool is_playing) {
  thumbbar_enabled_ = enabled;
  is_playing_ = is_playing;
  if (!taskbar_) InitTaskbarList();
  if (!taskbar_) return;

  THUMBBUTTON buttons[3]{};
  buttons[0].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[0].iId = kBtnPrev;
  buttons[0].hIcon = icon_prev_;
  wcscpy_s(buttons[0].szTip, L"Previous");
  buttons[0].dwFlags = enabled ? THBF_ENABLED : THBF_HIDDEN;

  buttons[1].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[1].iId = kBtnPlayPause;
  buttons[1].hIcon = is_playing ? icon_pause_ : icon_play_;
  wcscpy_s(buttons[1].szTip, is_playing ? L"Pause" : L"Play");
  buttons[1].dwFlags = enabled ? THBF_ENABLED : THBF_HIDDEN;

  buttons[2].dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
  buttons[2].iId = kBtnNext;
  buttons[2].hIcon = icon_next_;
  wcscpy_s(buttons[2].szTip, L"Next");
  buttons[2].dwFlags = enabled ? THBF_ENABLED : THBF_HIDDEN;

  if (!thumbbar_added_) {
    if (SUCCEEDED(taskbar_->ThumbBarAddButtons(hwnd_, 3, buttons))) {
      thumbbar_added_ = true;
    }
  } else {
    taskbar_->ThumbBarUpdateButtons(hwnd_, 3, buttons);
  }
}

void ChePuhDesktopChannel::SetThumbnailEnabled(bool enabled) {
  thumbnail_enabled_ = enabled;
  BOOL flag = (enabled && !cover_bgra_.empty()) ? TRUE : FALSE;
  DwmSetWindowAttribute(hwnd_, DWMWA_FORCE_ICONIC_REPRESENTATION, &flag,
                        sizeof(flag));
  DwmSetWindowAttribute(hwnd_, DWMWA_HAS_ICONIC_BITMAP, &flag, sizeof(flag));
  if (flag) {
    DwmInvalidateIconicBitmaps(hwnd_);
  }
}

void ChePuhDesktopChannel::SendIconicThumbnail(int max_width, int max_height) {
  if (!thumbnail_enabled_ || cover_bgra_.empty() || cover_width_ <= 0 ||
      cover_height_ <= 0) {
    return;
  }
  const int dim = std::max(1, std::min({max_width, max_height, 256}));
  BITMAPINFO bi{};
  bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bi.bmiHeader.biWidth = dim;
  bi.bmiHeader.biHeight = -dim;
  bi.bmiHeader.biPlanes = 1;
  bi.bmiHeader.biBitCount = 32;
  bi.bmiHeader.biCompression = BI_RGB;

  void* raw = nullptr;
  HBITMAP bmp = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &raw, nullptr, 0);
  if (!bmp || !raw) return;
  auto* dst = static_cast<uint8_t*>(raw);
  for (int y = 0; y < dim; ++y) {
    const int sy = (y * cover_height_) / dim;
    for (int x = 0; x < dim; ++x) {
      const int sx = (x * cover_width_) / dim;
      const size_t si = (static_cast<size_t>(sy) * cover_width_ + sx) * 4;
      const size_t di = (static_cast<size_t>(y) * dim + x) * 4;
      dst[di] = cover_bgra_[si];
      dst[di + 1] = cover_bgra_[si + 1];
      dst[di + 2] = cover_bgra_[si + 2];
      dst[di + 3] = 255;
    }
  }
  DwmSetIconicThumbnail(hwnd_, bmp, 0);
  DeleteObject(bmp);
}

void ChePuhDesktopChannel::UnregisterAllHotkeys() {
  UnregisterHotKey(hwnd_, kHkPlayPause);
  UnregisterHotKey(hwnd_, kHkNext);
  UnregisterHotKey(hwnd_, kHkPrev);
  UnregisterHotKey(hwnd_, kHkLike);
}

bool ChePuhDesktopChannel::ParseHotkeyCombo(const std::string& combo,
                                            UINT* mods, UINT* vk) {
  *mods = MOD_NOREPEAT;
  *vk = 0;
  std::stringstream ss(combo);
  std::string token;
  while (std::getline(ss, token, '+')) {
    const std::string up = ToUpper(Trim(token));
    if (up.empty()) continue;
    if (up == "CTRL" || up == "CONTROL") {
      *mods |= MOD_CONTROL;
    } else if (up == "ALT") {
      *mods |= MOD_ALT;
    } else if (up == "SHIFT") {
      *mods |= MOD_SHIFT;
    } else if (up == "WIN" || up == "META") {
      *mods |= MOD_WIN;
    } else if (up == "LEFT") {
      *vk = VK_LEFT;
    } else if (up == "RIGHT") {
      *vk = VK_RIGHT;
    } else if (up == "UP") {
      *vk = VK_UP;
    } else if (up == "DOWN") {
      *vk = VK_DOWN;
    } else if (up == "SPACE") {
      *vk = VK_SPACE;
    } else if (up.size() == 1 &&
               ((up[0] >= 'A' && up[0] <= 'Z') ||
                (up[0] >= '0' && up[0] <= '9'))) {
      *vk = static_cast<UINT>(up[0]);
    } else if (up.size() >= 2 && up[0] == 'F') {
      const int n = std::atoi(up.substr(1).c_str());
      if (n >= 1 && n <= 12) *vk = VK_F1 + (n - 1);
    }
  }
  return *vk != 0;
}

void ChePuhDesktopChannel::UpdateHotkeys(
    bool enabled, const flutter::EncodableMap* bindings) {
  UnregisterAllHotkeys();
  if (!enabled || !bindings) return;

  auto reg = [&](const char* key, int id) {
    auto it = bindings->find(flutter::EncodableValue(key));
    if (it == bindings->end()) return;
    const auto* combo = std::get_if<std::string>(&it->second);
    if (!combo || combo->empty()) return;
    UINT mods = 0, vk = 0;
    if (ParseHotkeyCombo(*combo, &mods, &vk)) {
      RegisterHotKey(hwnd_, id, mods, vk);
    }
  };
  reg("playPause", kHkPlayPause);
  reg("nextTrack", kHkNext);
  reg("prevTrack", kHkPrev);
  reg("likeTrack", kHkLike);
}

void ChePuhDesktopChannel::EmitAction(const std::string& action) {
  if (!channel_) return;
  channel_->InvokeMethod(
      "action", std::make_unique<flutter::EncodableValue>(action));
}

bool ChePuhDesktopChannel::HandleWindowMessage(UINT message, WPARAM wparam,
                                               LPARAM lparam, LRESULT* result) {
  if (msg_taskbar_created_ != 0 && message == msg_taskbar_created_) {
    thumbbar_added_ = false;
    ApplyThumbbar(thumbbar_enabled_, is_playing_);
    return false;
  }

  if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED) {
    const UINT id = LOWORD(wparam);
    if (id == kBtnPrev) {
      EmitAction("prevTrack");
      *result = 0;
      return true;
    }
    if (id == kBtnPlayPause) {
      EmitAction("playPause");
      *result = 0;
      return true;
    }
    if (id == kBtnNext) {
      EmitAction("nextTrack");
      *result = 0;
      return true;
    }
  }

  if (message == WM_HOTKEY) {
    const int id = static_cast<int>(wparam);
    if (id == kHkPlayPause) {
      EmitAction("playPause");
      *result = 0;
      return true;
    }
    if (id == kHkNext) {
      EmitAction("nextTrack");
      *result = 0;
      return true;
    }
    if (id == kHkPrev) {
      EmitAction("prevTrack");
      *result = 0;
      return true;
    }
    if (id == kHkLike) {
      EmitAction("likeTrack");
      *result = 0;
      return true;
    }
  }

  if (message == WM_DWMSENDICONICTHUMBNAIL) {
    SendIconicThumbnail(HIWORD(lparam), LOWORD(lparam));
    *result = 0;
    return true;
  }

  return false;
}
