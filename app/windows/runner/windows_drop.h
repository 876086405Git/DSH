#ifndef RUNNER_WINDOWS_DROP_H_
#define RUNNER_WINDOWS_DROP_H_

#include <ole2.h>
#include <windows.h>

#include <atomic>
#include <functional>
#include <string>
#include <vector>

// Win32 OLE IDropTarget registered on the FlutterView child HWND so dragging
// files from Explorer provides real-time hover feedback (onHover) and drops
// UTF-8 file paths (onDrop).
class WindowsDropTarget final : public IDropTarget {
 public:
  using HoverCallback = std::function<void(bool active, int count)>;
  using DropCallback = std::function<void(std::vector<std::string> paths)>;

  WindowsDropTarget(HoverCallback on_hover, DropCallback on_drop);

  bool Attach(HWND hwnd);
  void Detach();
  void SetEnabled(bool enabled);

  // IUnknown:
  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override;
  STDMETHODIMP_(ULONG) AddRef() override;
  STDMETHODIMP_(ULONG) Release() override;

  // IDropTarget:
  STDMETHODIMP DragEnter(IDataObject* data_obj, DWORD key_state, POINTL pt,
                         DWORD* effect) override;
  STDMETHODIMP DragOver(DWORD key_state, POINTL pt, DWORD* effect) override;
  STDMETHODIMP DragLeave() override;
  STDMETHODIMP Drop(IDataObject* data_obj, DWORD key_state, POINTL pt,
                    DWORD* effect) override;

 private:
  ~WindowsDropTarget() = default;

  void ClearHover();
  static int CountDropFiles(IDataObject* data_obj);
  static std::vector<std::string> ReadDropFiles(IDataObject* data_obj);

  std::atomic<ULONG> ref_count_{1};
  HWND hwnd_ = nullptr;
  bool registered_ = false;
  bool enabled_ = false;
  bool hovering_ = false;
  HoverCallback on_hover_;
  DropCallback on_drop_;
};

#endif  // RUNNER_WINDOWS_DROP_H_
