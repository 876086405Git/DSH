#ifndef RUNNER_WINDOWS_TRAY_H_
#define RUNNER_WINDOWS_TRAY_H_

#include <windows.h>
#include <shellapi.h>

#include <functional>
#include <optional>
#include <string>
#include <vector>

struct WindowsTrayMenuItem {
  std::string key;
  std::wstring label;
  bool separator = false;
  bool disabled = false;
};

// Native Windows notification-area icon and context menu for DSH Go.
// Handles DPI-scaled icon loading (with embedded IDI_APP_ICON fallback),
// Unicode menu labels, outside-click menu dismissal (MSDN KB135788),
// Explorer restart / sleep-wake recovery, and clean removal on exit.
class WindowsTray {
 public:
  // Distinct from WM_USER + 1 used by window_manager and tray_manager plugins.
  static constexpr UINT kCallbackMessage = WM_APP + 101;

  using ActionCallback = std::function<void(const std::string& key)>;

  WindowsTray();
  ~WindowsTray();

  WindowsTray(const WindowsTray&) = delete;
  WindowsTray& operator=(const WindowsTray&) = delete;

  // Initializes the tray icon on |hwnd|. Returns false if neither the icon file
  // nor the embedded app icon could be loaded or Shell_NotifyIconW failed.
  bool Init(HWND hwnd,
            const std::wstring& icon_path,
            const std::wstring& tooltip,
            const std::vector<WindowsTrayMenuItem>& items,
            ActionCallback on_action);

  bool SetToolTip(const std::wstring& tooltip);
  bool SetMenu(const std::vector<WindowsTrayMenuItem>& items);
  void Destroy();
  bool IsActive() const { return added_; }

  // Processes tray-related window messages. Returns a value if handled.
  std::optional<LRESULT> HandleMessage(HWND hwnd,
                                       UINT message,
                                       WPARAM wparam,
                                       LPARAM lparam);

 private:
  HICON LoadScaledIcon(UINT dpi) const;
  bool AddOrRestoreIcon();
  void ReloadIconForDpi(UINT dpi);
  void ShowContextMenu();
  void ClearMenu();

  HWND hwnd_ = nullptr;
  NOTIFYICONDATAW nid_{};
  HICON icon_ = nullptr;
  HMENU menu_ = nullptr;
  bool wanted_ = false;
  bool added_ = false;
  bool menu_open_ = false;
  bool pending_destroy_ = false;
  bool has_pending_items_ = false;
  UINT taskbar_created_msg_ = 0;
  std::wstring icon_path_;
  std::wstring tooltip_;
  std::vector<WindowsTrayMenuItem> items_;
  std::vector<WindowsTrayMenuItem> pending_items_;
  ActionCallback on_action_;
};

#endif  // RUNNER_WINDOWS_TRAY_H_
