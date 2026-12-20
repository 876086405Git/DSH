#include "windows_drop.h"

#include <shellapi.h>

#include <utility>

#include "windows_clipboard.h"

namespace {

FORMATETC DropFilesFormat() {
  FORMATETC fmt{};
  fmt.cfFormat = CF_HDROP;
  fmt.ptd = nullptr;
  fmt.dwAspect = DVASPECT_CONTENT;
  fmt.lindex = -1;
  fmt.tymed = TYMED_HGLOBAL;
  return fmt;
}

}  // namespace

WindowsDropTarget::WindowsDropTarget(HoverCallback on_hover,
                                     DropCallback on_drop)
    : on_hover_(std::move(on_hover)), on_drop_(std::move(on_drop)) {}

bool WindowsDropTarget::Attach(HWND hwnd) {
  if (hwnd == nullptr) {
    return false;
  }
  ClearHover();
  if (registered_ && hwnd_ != nullptr) {
    ::RevokeDragDrop(hwnd_);
    registered_ = false;
    hwnd_ = nullptr;
  }
  const HRESULT hr = ::RegisterDragDrop(hwnd, this);
  if (FAILED(hr)) {
    return false;
  }
  hwnd_ = hwnd;
  registered_ = true;
  return true;
}

void WindowsDropTarget::Detach() {
  ClearHover();
  on_hover_ = nullptr;
  on_drop_ = nullptr;
  enabled_ = false;
  if (registered_ && hwnd_ != nullptr) {
    ::RevokeDragDrop(hwnd_);
  }
  registered_ = false;
  hwnd_ = nullptr;
}

void WindowsDropTarget::SetEnabled(bool enabled) {
  enabled_ = enabled;
  if (!enabled_) {
    ClearHover();
  }
}

STDMETHODIMP WindowsDropTarget::QueryInterface(REFIID riid, void** ppv) {
  if (ppv == nullptr) {
    return E_POINTER;
  }
  if (::IsEqualIID(riid, IID_IUnknown) || ::IsEqualIID(riid, IID_IDropTarget)) {
    *ppv = static_cast<IDropTarget*>(this);
    AddRef();
    return S_OK;
  }
  *ppv = nullptr;
  return E_NOINTERFACE;
}

STDMETHODIMP_(ULONG) WindowsDropTarget::AddRef() {
  return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
}

STDMETHODIMP_(ULONG) WindowsDropTarget::Release() {
  const ULONG remaining =
      ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
  if (remaining == 0) {
    delete this;
  }
  return remaining;
}

STDMETHODIMP WindowsDropTarget::DragEnter(IDataObject* data_obj,
                                          DWORD key_state, POINTL pt,
                                          DWORD* effect) {
  if (effect == nullptr) {
    return E_INVALIDARG;
  }
  if (!enabled_ || data_obj == nullptr) {
    ClearHover();
    *effect = DROPEFFECT_NONE;
    return S_OK;
  }
  const int count = CountDropFiles(data_obj);
  if (count <= 0) {
    ClearHover();
    *effect = DROPEFFECT_NONE;
    return S_OK;
  }
  hovering_ = true;
  *effect = DROPEFFECT_COPY;
  if (on_hover_) {
    on_hover_(true, count);
  }
  return S_OK;
}

STDMETHODIMP WindowsDropTarget::DragOver(DWORD key_state, POINTL pt,
                                         DWORD* effect) {
  if (effect == nullptr) {
    return E_INVALIDARG;
  }
  if (enabled_ && hovering_) {
    *effect = DROPEFFECT_COPY;
  } else {
    ClearHover();
    *effect = DROPEFFECT_NONE;
  }
  return S_OK;
}

STDMETHODIMP WindowsDropTarget::DragLeave() {
  ClearHover();
  return S_OK;
}

STDMETHODIMP WindowsDropTarget::Drop(IDataObject* data_obj, DWORD key_state,
                                     POINTL pt, DWORD* effect) {
  if (effect == nullptr) {
    return E_INVALIDARG;
  }
  ClearHover();
  if (!enabled_ || data_obj == nullptr) {
    *effect = DROPEFFECT_NONE;
    return S_OK;
  }
  auto paths = ReadDropFiles(data_obj);
  if (paths.empty()) {
    *effect = DROPEFFECT_NONE;
    return S_OK;
  }
  *effect = DROPEFFECT_COPY;
  if (on_drop_) {
    on_drop_(std::move(paths));
  }
  return S_OK;
}

void WindowsDropTarget::ClearHover() {
  if (!hovering_) {
    return;
  }
  hovering_ = false;
  if (on_hover_) {
    on_hover_(false, 0);
  }
}

int WindowsDropTarget::CountDropFiles(IDataObject* data_obj) {
  FORMATETC fmt = DropFilesFormat();
  if (FAILED(data_obj->QueryGetData(&fmt))) {
    return 0;
  }
  STGMEDIUM stg{};
  if (FAILED(data_obj->GetData(&fmt, &stg))) {
    return 0;
  }
  int count = 0;
  if (stg.tymed == TYMED_HGLOBAL && stg.hGlobal != nullptr) {
    const UINT n = ::DragQueryFileW(reinterpret_cast<HDROP>(stg.hGlobal),
                                    0xFFFFFFFFu, nullptr, 0);
    count = static_cast<int>(n);
  }
  ::ReleaseStgMedium(&stg);
  return count;
}

std::vector<std::string> WindowsDropTarget::ReadDropFiles(
    IDataObject* data_obj) {
  FORMATETC fmt = DropFilesFormat();
  STGMEDIUM stg{};
  if (FAILED(data_obj->GetData(&fmt, &stg))) {
    return {};
  }
  std::vector<std::string> paths;
  if (stg.tymed == TYMED_HGLOBAL && stg.hGlobal != nullptr) {
    paths = desktop_clipboard::ExtractDropPaths(
        reinterpret_cast<HDROP>(stg.hGlobal));
  }
  ::ReleaseStgMedium(&stg);
  return paths;
}
