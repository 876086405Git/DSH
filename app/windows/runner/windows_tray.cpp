#include "windows_tray.h"

#include <strsafe.h>

#include "resource.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kFirstMenuCommandId = 1001;

UINT GetWindowDpiSafe(HWND hwnd) {
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
  if (user32 != nullptr) {
    auto fn = reinterpret_cast<GetDpiForWindowFn>(
        ::GetProcAddress(user32, "GetDpiForWindow"));
    if (fn != nullptr && hwnd != nullptr) {
      UINT dpi = fn(hwnd);
      if (dpi != 0) {
        return dpi;
      }
    }
  }
  return 96;
}

int GetSmallIconMetric(int index, UINT dpi) {
  using GetSystemMetricsForDpiFn = int(WINAPI*)(int, UINT);
  HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
  if (user32 != nullptr && dpi != 0) {
    auto fn = reinterpret_cast<GetSystemMetricsForDpiFn>(
        ::GetProcAddress(user32, "GetSystemMetricsForDpi"));
    if (fn != nullptr) {
      int value = fn(index, dpi);
      if (value > 0) {
        return value;
      }
    }
  }
  return ::GetSystemMetrics(index);
}

}  // namespace

WindowsTray::WindowsTray() {
  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");
}

WindowsTray::~WindowsTray() {
  Destroy();
}

bool WindowsTray::Init(HWND hwnd,
                       const std::wstring& icon_path,
                       const std::wstring& tooltip,
                       const std::vector<WindowsTrayMenuItem>& items,
                       ActionCallback on_action) {
  if (menu_open_) {
    return false;
  }
  Destroy();
  if (hwnd == nullptr) {
    return false;
  }

  hwnd_ = hwnd;
  icon_path_ = icon_path;
  tooltip_ = tooltip;
  on_action_ = std::move(on_action);

  icon_ = LoadScaledIcon(GetWindowDpiSafe(hwnd_));
  if (icon_ == nullptr) {
    Destroy();
    return false;
  }

  if (!SetMenu(items)) {
    Destroy();
    return false;
  }

  wanted_ = true;
  return AddOrRestoreIcon();
}

HICON WindowsTray::LoadScaledIcon(UINT dpi) const {
  const int cx = GetSmallIconMetric(SM_CXSMICON, dpi);
  const int cy = GetSmallIconMetric(SM_CYSMICON, dpi);

  HICON loaded = nullptr;
  if (!icon_path_.empty()) {
    loaded = static_cast<HICON>(::LoadImageW(
        nullptr, icon_path_.c_str(), IMAGE_ICON, cx, cy, LR_LOADFROMFILE));
  }
  if (loaded == nullptr) {
    loaded = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON),
        IMAGE_ICON, cx, cy, LR_DEFAULTCOLOR));
  }
  return loaded;
}

bool WindowsTray::AddOrRestoreIcon() {
  if (hwnd_ == nullptr || icon_ == nullptr) {
    return false;
  }
  ::ZeroMemory(&nid_, sizeof(nid_));
  nid_.cbSize = sizeof(nid_);
  nid_.hWnd = hwnd_;
  nid_.uID = kTrayIconId;
  nid_.uCallbackMessage = kCallbackMessage;
  nid_.hIcon = icon_;
  nid_.uFlags = NIF_MESSAGE | NIF_ICON;
  if (!tooltip_.empty()) {
    nid_.uFlags |= NIF_TIP;
    ::StringCchCopyW(nid_.szTip, ARRAYSIZE(nid_.szTip), tooltip_.c_str());
  }
  if (!::Shell_NotifyIconW(NIM_ADD, &nid_)) {
    return false;
  }
  added_ = true;
  return true;
}

void WindowsTray::ReloadIconForDpi(UINT dpi) {
  if (!added_) {
    return;
  }
  HICON next = LoadScaledIcon(dpi);
  if (next == nullptr) {
    return;
  }
  HICON prev = icon_;
  icon_ = next;
  nid_.hIcon = icon_;
  nid_.uFlags = NIF_MESSAGE | NIF_ICON | (tooltip_.empty() ? 0u : NIF_TIP);
  ::Shell_NotifyIconW(NIM_MODIFY, &nid_);
  if (prev != nullptr) {
    ::DestroyIcon(prev);
  }
}

bool WindowsTray::SetToolTip(const std::wstring& tooltip) {
  tooltip_ = tooltip;
  if (!added_) {
    return false;
  }
  nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  ::StringCchCopyW(nid_.szTip, ARRAYSIZE(nid_.szTip), tooltip_.c_str());
  return ::Shell_NotifyIconW(NIM_MODIFY, &nid_) != FALSE;
}

bool WindowsTray::SetMenu(const std::vector<WindowsTrayMenuItem>& items) {
  if (menu_open_) {
    // TrackPopupMenuEx runs a nested modal loop; defer HMENU replacement until it returns.
    pending_items_ = items;
    has_pending_items_ = true;
    return true;
  }
  has_pending_items_ = false;
  pending_items_.clear();
  HMENU next = ::CreatePopupMenu();
  if (next == nullptr) {
    return false;
  }
  for (size_t i = 0; i < items.size(); ++i) {
    const auto& item = items[i];
    if (item.separator) {
      ::AppendMenuW(next, MF_SEPARATOR, 0, nullptr);
    } else {
      UINT flags = MF_STRING;
      if (item.disabled) {
        flags |= MF_GRAYED;
      }
      UINT_PTR id = static_cast<UINT_PTR>(kFirstMenuCommandId + i);
      ::AppendMenuW(next, flags, id, item.label.c_str());
    }
  }
  ClearMenu();
  menu_ = next;
  items_ = items;
  return true;
}

void WindowsTray::ClearMenu() {
  if (menu_ != nullptr) {
    ::DestroyMenu(menu_);
    menu_ = nullptr;
  }
  items_.clear();
}

void WindowsTray::Destroy() {
  wanted_ = false;
  if (added_) {
    ::Shell_NotifyIconW(NIM_DELETE, &nid_);
    added_ = false;
  }
  on_action_ = nullptr;
  has_pending_items_ = false;
  pending_items_.clear();
  if (menu_open_) {
    // Keep HMENU alive until TrackPopupMenuEx unwinds; EndMenu exits the modal loop cleanly.
    pending_destroy_ = true;
    ::EndMenu();
    return;
  }
  pending_destroy_ = false;
  if (icon_ != nullptr) {
    ::DestroyIcon(icon_);
    icon_ = nullptr;
  }
  ClearMenu();
  ::ZeroMemory(&nid_, sizeof(nid_));
  hwnd_ = nullptr;
}

void WindowsTray::ShowContextMenu() {
  if (!added_ || menu_open_ || menu_ == nullptr || hwnd_ == nullptr) {
    return;
  }
  menu_open_ = true;
  POINT pt{};
  ::GetCursorPos(&pt);
  // Required by MSDN KB135788 so clicking outside dismisses the popup menu.
  ::SetForegroundWindow(hwnd_);
  UINT chosen = static_cast<UINT>(::TrackPopupMenuEx(
      menu_, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_LEFTALIGN | TPM_BOTTOMALIGN,
      pt.x, pt.y, hwnd_, nullptr));
  ::PostMessageW(hwnd_, WM_NULL, 0, 0);
  menu_open_ = false;

  if (pending_destroy_) {
    Destroy();
    return;
  }

  std::string chosen_key;
  if (added_ && chosen >= kFirstMenuCommandId) {
    size_t index = static_cast<size_t>(chosen - kFirstMenuCommandId);
    if (index < items_.size() && !items_[index].separator) {
      chosen_key = items_[index].key;
    }
  }

  if (has_pending_items_) {
    auto deferred = std::move(pending_items_);
    has_pending_items_ = false;
    pending_items_.clear();
    SetMenu(deferred);
  }

  if (added_ && !chosen_key.empty() && on_action_) {
    on_action_(chosen_key);
  }
}

std::optional<LRESULT> WindowsTray::HandleMessage(HWND hwnd,
                                                  UINT message,
                                                  WPARAM wparam,
                                                  LPARAM lparam) {
  if (!wanted_) {
    return std::nullopt;
  }
  if (message == WM_DESTROY || (message == WM_ENDSESSION && wparam != 0)) {
    Destroy();
    return std::nullopt;
  }
  const bool recreated = taskbar_created_msg_ != 0 && message == taskbar_created_msg_;
  const bool resumed = message == WM_POWERBROADCAST &&
      (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND);
  if (recreated || resumed) {
    if (recreated || !added_ || !::Shell_NotifyIconW(NIM_MODIFY, &nid_)) {
      const bool was_added = added_;
      added_ = false;
      AddOrRestoreIcon();
      if (added_ != was_added && on_action_) {
        on_action_(added_ ? "restored" : "unavailable");
      }
    }
    if (recreated) return 0;
    return std::nullopt;
  }
  if (!added_) {
    return std::nullopt;
  }
  if (message == kCallbackMessage) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
        if (on_action_) {
          on_action_("open");
        }
        return 0;
      case WM_RBUTTONUP:
      case WM_CONTEXTMENU:
        ShowContextMenu();
        return 0;
      default:
        return std::nullopt;
    }
  }
  if (message == WM_DPICHANGED) {
    ReloadIconForDpi(HIWORD(wparam));
    return std::nullopt;
  }
  return std::nullopt;
}
