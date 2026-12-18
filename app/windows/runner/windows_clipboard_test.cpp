// Standalone unit test for Windows clipboard DIB decoding, alpha normalization,
// WIC PNG encoding, text-precedence checks, and OLE WindowsDropTarget
// registration/callback delivery. Never reads or mutates the host OS clipboard.
//
// Compile & run (x64 Native Tools / vcvars64.bat):
//   cl /std:c++17 /W4 /WX /wd4100 /EHsc /utf-8 /DUNICODE /D_UNICODE /DNOMINMAX
//      /D_HAS_EXCEPTIONS=0 windows_clipboard.cpp windows_drop.cpp
//      windows_clipboard_test.cpp shell32.lib ole32.lib user32.lib gdi32.lib
//      windowscodecs.lib /Fe:windows_clipboard_test.exe
//   .\windows_clipboard_test.exe

#include "windows_clipboard.h"
#include "windows_drop.h"

#include <objbase.h>
#include <ole2.h>
#include <shlobj.h>
#include <wincodec.h>

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <utility>
#include <vector>

// Minimal Utf8FromUtf16 stub matching utils.cpp so the test links standalone
// without flutter_windows.h.
std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) return std::string();
  int len = static_cast<int>(wcsnlen(utf16_string, 32767));
  int needed = ::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS,
                                     utf16_string, len, nullptr, 0, nullptr,
                                     nullptr);
  if (needed <= 0) return std::string();
  std::string out(static_cast<size_t>(needed), '\0');
  if (::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string, len,
                            out.data(), needed, nullptr, nullptr) <= 0) {
    return std::string();
  }
  return out;
}

namespace {

int g_failures = 0;

void Check(bool cond, const char* expr, int line) {
  if (!cond) {
    std::fprintf(stderr, "FAIL line %d: %s\n", line, expr);
    ++g_failures;
  }
}

#define CHECK(expr) Check((expr), #expr, __LINE__)

bool DecodePngViaWic(const std::vector<uint8_t>& png, int* width, int* height,
                     std::vector<uint8_t>* bgra) {
  IWICImagingFactory* factory = nullptr;
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory)))) {
    return false;
  }
  IWICStream* stream = nullptr;
  IWICBitmapDecoder* decoder = nullptr;
  IWICBitmapFrameDecode* frame = nullptr;
  IWICFormatConverter* converter = nullptr;
  bool ok = false;

  do {
    if (FAILED(factory->CreateStream(&stream))) break;
    if (FAILED(stream->InitializeFromMemory(const_cast<BYTE*>(png.data()),
                                            static_cast<DWORD>(png.size())))) {
      break;
    }
    if (FAILED(factory->CreateDecoderFromStream(
            stream, nullptr, WICDecodeMetadataCacheOnDemand, &decoder))) {
      break;
    }
    if (FAILED(decoder->GetFrame(0, &frame))) break;
    UINT w = 0, h = 0;
    if (FAILED(frame->GetSize(&w, &h))) break;
    if (FAILED(factory->CreateFormatConverter(&converter))) break;
    if (FAILED(converter->Initialize(frame, GUID_WICPixelFormat32bppBGRA,
                                     WICBitmapDitherTypeNone, nullptr, 0.0,
                                     WICBitmapPaletteTypeCustom))) {
      break;
    }
    bgra->resize(static_cast<size_t>(w) * static_cast<size_t>(h) * 4);
    if (FAILED(converter->CopyPixels(nullptr, w * 4,
                                     static_cast<UINT>(bgra->size()),
                                     bgra->data()))) {
      break;
    }
    *width = static_cast<int>(w);
    *height = static_cast<int>(h);
    ok = true;
  } while (false);

  if (converter) converter->Release();
  if (frame) frame->Release();
  if (decoder) decoder->Release();
  if (stream) stream->Release();
  if (factory) factory->Release();
  return ok;
}

void TestMeaningfulClipboardText() {
  CHECK(!desktop_clipboard::HasMeaningfulClipboardText(nullptr, 0));
  CHECK(!desktop_clipboard::HasMeaningfulClipboardText(L"", 1));
  const wchar_t obj_only[] = {0xFFFC, 0xFFFC, L'\0'};
  CHECK(!desktop_clipboard::HasMeaningfulClipboardText(obj_only, 3));
  CHECK(desktop_clipboard::HasMeaningfulClipboardText(L"hello", 6));
  CHECK(desktop_clipboard::HasMeaningfulClipboardText(L" ", 2));
}

void Test24BitBottomUpDibRoundTrip() {
  // 2x2 bottom-up 24-bit BGR DIB:
  //   top row (y=0):    red (R=255,G=0,B=0),   green (R=0,G=255,B=0)
  //   bottom row (y=1): blue (R=0,G=0,B=255),  white (R=255,G=255,B=255)
  BITMAPINFOHEADER hdr{};
  hdr.biSize = sizeof(BITMAPINFOHEADER);
  hdr.biWidth = 2;
  hdr.biHeight = 2;  // positive = bottom-up
  hdr.biPlanes = 1;
  hdr.biBitCount = 24;
  hdr.biCompression = BI_RGB;

  // Each 2-pixel 24bpp row is 6 bytes, padded to 8 bytes.
  const uint8_t rows[16] = {
      // bottom row first (y=1): blue, white, pad
      0xFF, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00, 0x00,
      // top row second (y=0): red, green, pad
      0x00, 0x00, 0xFF, 0x00, 0xFF, 0x00, 0x00, 0x00,
  };
  std::vector<uint8_t> dib(sizeof(hdr) + sizeof(rows));
  std::memcpy(dib.data(), &hdr, sizeof(hdr));
  std::memcpy(dib.data() + sizeof(hdr), rows, sizeof(rows));

  desktop_clipboard::DecodedImage img;
  CHECK(desktop_clipboard::DecodeDibToBgra(dib.data(), dib.size(), &img));
  CHECK(img.width == 2 && img.height == 2);
  CHECK(!img.has_alpha);

  std::vector<uint8_t> png;
  bool too_large = false;
  CHECK(desktop_clipboard::EncodeBgraToPng(img, 1024 * 1024, &png, &too_large));
  CHECK(!too_large);
  CHECK(png.size() > 8 && png[0] == 0x89 && png[1] == 'P' && png[2] == 'N' &&
        png[3] == 'G');

  int w = 0, h = 0;
  std::vector<uint8_t> round_trip;
  CHECK(DecodePngViaWic(png, &w, &h, &round_trip));
  CHECK(w == 2 && h == 2 && round_trip.size() == 16);
  // (0,0) red in BGRA
  CHECK(round_trip[0] == 0 && round_trip[1] == 0 && round_trip[2] == 255 &&
        round_trip[3] == 255);
  // (1,0) green in BGRA
  CHECK(round_trip[4] == 0 && round_trip[5] == 255 && round_trip[6] == 0 &&
        round_trip[7] == 255);
  // (0,1) blue in BGRA
  CHECK(round_trip[8] == 255 && round_trip[9] == 0 && round_trip[10] == 0 &&
        round_trip[11] == 255);
  // (1,1) white in BGRA
  CHECK(round_trip[12] == 255 && round_trip[13] == 255 &&
        round_trip[14] == 255 && round_trip[15] == 255);
}

void Test32BitZeroAlphaScreenshotBecomesOpaque() {
  BITMAPINFOHEADER hdr{};
  hdr.biSize = sizeof(BITMAPINFOHEADER);
  hdr.biWidth = 2;
  hdr.biHeight = -1;  // top-down
  hdr.biPlanes = 1;
  hdr.biBitCount = 32;
  hdr.biCompression = BI_RGB;

  // Two pixels with alpha == 0 (typical GDI / Snipping Tool BGRX screenshot).
  const uint8_t pixels[8] = {10, 20, 30, 0, 40, 50, 60, 0};
  std::vector<uint8_t> dib(sizeof(hdr) + sizeof(pixels));
  std::memcpy(dib.data(), &hdr, sizeof(hdr));
  std::memcpy(dib.data() + sizeof(hdr), pixels, sizeof(pixels));

  desktop_clipboard::DecodedImage img;
  CHECK(desktop_clipboard::DecodeDibToBgra(dib.data(), dib.size(), &img));
  CHECK(!img.has_alpha);
  CHECK(img.bgra.size() == 8);
  CHECK(img.bgra[3] == 255 && img.bgra[7] == 255);
  CHECK(img.bgra[0] == 10 && img.bgra[1] == 20 && img.bgra[2] == 30);
}

void TestDibV5BitfieldsPreservesRealAlpha() {
  BITMAPV5HEADER v5{};
  v5.bV5Size = sizeof(BITMAPV5HEADER);
  v5.bV5Width = 2;
  v5.bV5Height = -1;
  v5.bV5Planes = 1;
  v5.bV5BitCount = 32;
  v5.bV5Compression = BI_BITFIELDS;
  v5.bV5RedMask = 0x00FF0000u;
  v5.bV5GreenMask = 0x0000FF00u;
  v5.bV5BlueMask = 0x000000FFu;
  v5.bV5AlphaMask = 0xFF000000u;

  const uint32_t pixels[2] = {0x80112233u, 0xFF445566u};
  std::vector<uint8_t> dib(sizeof(v5) + sizeof(pixels));
  std::memcpy(dib.data(), &v5, sizeof(v5));
  std::memcpy(dib.data() + sizeof(v5), pixels, sizeof(pixels));

  desktop_clipboard::DecodedImage img;
  CHECK(desktop_clipboard::DecodeDibToBgra(dib.data(), dib.size(), &img));
  CHECK(img.has_alpha);
  CHECK(img.bgra[0] == 0x33 && img.bgra[1] == 0x22 && img.bgra[2] == 0x11 &&
        img.bgra[3] == 0x80);

  std::vector<uint8_t> png;
  bool too_large = false;
  CHECK(desktop_clipboard::EncodeBgraToPng(img, 1024 * 1024, &png, &too_large));
  int w = 0, h = 0;
  std::vector<uint8_t> round_trip;
  CHECK(DecodePngViaWic(png, &w, &h, &round_trip));
  CHECK(w == 2 && h == 1);
  CHECK(round_trip[3] == 0x80 && round_trip[7] == 0xFF);
}

void TestEncodeEnforcesMaxBytes() {
  desktop_clipboard::DecodedImage img;
  img.width = 4;
  img.height = 4;
  img.bgra.assign(4 * 4 * 4, 0xFF);
  std::vector<uint8_t> png;
  bool too_large = false;
  CHECK(!desktop_clipboard::EncodeBgraToPng(img, 10, &png, &too_large));
  CHECK(too_large);
  CHECK(png.empty());
}

void TestInvalidDibRejected() {
  desktop_clipboard::DecodedImage img;
  // Truncated header.
  const uint8_t tiny[8] = {};
  CHECK(!desktop_clipboard::DecodeDibToBgra(tiny, sizeof(tiny), &img));

  // Oversized dimensions.
  BITMAPINFOHEADER huge{};
  huge.biSize = sizeof(BITMAPINFOHEADER);
  huge.biWidth = 30000;
  huge.biHeight = 30000;
  huge.biPlanes = 1;
  huge.biBitCount = 32;
  huge.biCompression = BI_RGB;
  CHECK(!desktop_clipboard::DecodeDibToBgra(
      reinterpret_cast<const uint8_t*>(&huge), sizeof(huge), &img));

  // Truncated 32bpp DIB (header claims 4x4 = 64 bytes of pixels, only 8 exist).
  {
    BITMAPINFOHEADER hdr{};
    hdr.biSize = sizeof(BITMAPINFOHEADER);
    hdr.biWidth = 4;
    hdr.biHeight = -4;
    hdr.biPlanes = 1;
    hdr.biBitCount = 32;
    hdr.biCompression = BI_RGB;
    std::vector<uint8_t> truncated(sizeof(hdr) + 8, 0xAB);
    std::memcpy(truncated.data(), &hdr, sizeof(hdr));
    CHECK(!desktop_clipboard::DecodeDibToBgra(truncated.data(),
                                              truncated.size(), &img));
  }

  // Truncated 8bpp palettized DIB must also be rejected before reaching GDI.
  {
    BITMAPINFOHEADER hdr{};
    hdr.biSize = sizeof(BITMAPINFOHEADER);
    hdr.biWidth = 8;
    hdr.biHeight = 4;
    hdr.biPlanes = 1;
    hdr.biBitCount = 8;
    hdr.biCompression = BI_RGB;
    hdr.biClrUsed = 2;
    // 2 palette entries (8 bytes) + only 4 bytes of pixels (needs 32 bytes).
    std::vector<uint8_t> truncated(sizeof(hdr) + 8 + 4, 0);
    std::memcpy(truncated.data(), &hdr, sizeof(hdr));
    CHECK(!desktop_clipboard::DecodeDibToBgra(truncated.data(),
                                              truncated.size(), &img));
  }
}

class FakeDropDataObject final : public IDataObject {
 public:
  explicit FakeDropDataObject(std::vector<std::wstring> paths)
      : paths_(std::move(paths)) {}

  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (ppv == nullptr) return E_POINTER;
    if (::IsEqualIID(riid, IID_IUnknown) ||
        ::IsEqualIID(riid, IID_IDataObject)) {
      *ppv = static_cast<IDataObject*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  STDMETHODIMP_(ULONG) AddRef() override {
    return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
  }

  STDMETHODIMP_(ULONG) Release() override {
    ULONG n = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (n == 0) delete this;
    return n;
  }

  STDMETHODIMP QueryGetData(FORMATETC* fmt) override {
    if (fmt == nullptr) return E_INVALIDARG;
    return (fmt->cfFormat == CF_HDROP && (fmt->tymed & TYMED_HGLOBAL) != 0)
               ? S_OK
               : DV_E_FORMATETC;
  }

  STDMETHODIMP GetData(FORMATETC* fmt, STGMEDIUM* medium) override {
    if (fmt == nullptr || medium == nullptr) return E_INVALIDARG;
    if (QueryGetData(fmt) != S_OK) return DV_E_FORMATETC;
    size_t chars = 1;  // final double-NUL terminator
    for (const auto& p : paths_) {
      chars += p.size() + 1;
    }
    const size_t total_bytes = sizeof(DROPFILES) + chars * sizeof(wchar_t);
    HGLOBAL mem = ::GlobalAlloc(GHND, total_bytes);
    if (mem == nullptr) return E_OUTOFMEMORY;
    auto* df = static_cast<DROPFILES*>(::GlobalLock(mem));
    if (df == nullptr) {
      ::GlobalFree(mem);
      return E_OUTOFMEMORY;
    }
    df->pFiles = sizeof(DROPFILES);
    df->fWide = TRUE;
    auto* dst = reinterpret_cast<wchar_t*>(
        reinterpret_cast<uint8_t*>(df) + sizeof(DROPFILES));
    for (const auto& p : paths_) {
      std::memcpy(dst, p.c_str(), (p.size() + 1) * sizeof(wchar_t));
      dst += p.size() + 1;
    }
    *dst = L'\0';
    ::GlobalUnlock(mem);
    medium->tymed = TYMED_HGLOBAL;
    medium->hGlobal = mem;
    medium->pUnkForRelease = nullptr;
    return S_OK;
  }

  STDMETHODIMP GetDataHere(FORMATETC*, STGMEDIUM*) override {
    return E_NOTIMPL;
  }
  STDMETHODIMP GetCanonicalFormatEtc(FORMATETC*, FORMATETC*) override {
    return E_NOTIMPL;
  }
  STDMETHODIMP SetData(FORMATETC*, STGMEDIUM*, BOOL) override {
    return E_NOTIMPL;
  }
  STDMETHODIMP EnumFormatEtc(DWORD, IEnumFORMATETC**) override {
    return E_NOTIMPL;
  }
  STDMETHODIMP DAdvise(FORMATETC*, DWORD, IAdviseSink*, DWORD*) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }
  STDMETHODIMP DUnadvise(DWORD) override { return OLE_E_ADVISENOTSUPPORTED; }
  STDMETHODIMP EnumDAdvise(IEnumSTATDATA**) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

 private:
  ~FakeDropDataObject() = default;

  std::atomic<ULONG> ref_count_{1};
  std::vector<std::wstring> paths_;
};

void TestWindowsDropTargetFirstAttachFiresCallbacks() {
  HWND hwnd = ::CreateWindowExW(0, L"STATIC", L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                                nullptr, ::GetModuleHandleW(nullptr), nullptr);
  CHECK(hwnd != nullptr);
  if (hwnd == nullptr) return;

  std::vector<std::pair<bool, int>> hovers;
  std::vector<std::vector<std::string>> drops;
  auto* target = new WindowsDropTarget(
      [&](bool active, int count) { hovers.emplace_back(active, count); },
      [&](std::vector<std::string> paths) {
        drops.push_back(std::move(paths));
      });

  // First Attach() must preserve callbacks rather than clearing them via Detach().
  CHECK(target->Attach(hwnd));
  target->SetEnabled(true);

  auto* data = new FakeDropDataObject(
      {L"C:\\temp\\notes.txt", L"C:\\temp\\\u622A\u56FE.png"});
  POINTL pt{10, 10};
  DWORD effect = DROPEFFECT_COPY;
  CHECK(SUCCEEDED(target->DragEnter(data, 0, pt, &effect)));
  CHECK(effect == DROPEFFECT_COPY);
  CHECK(hovers.size() == 1 && hovers[0].first && hovers[0].second == 2);

  effect = DROPEFFECT_COPY;
  CHECK(SUCCEEDED(target->DragOver(0, pt, &effect)));
  CHECK(effect == DROPEFFECT_COPY);

  effect = DROPEFFECT_COPY;
  CHECK(SUCCEEDED(target->Drop(data, 0, pt, &effect)));
  CHECK(effect == DROPEFFECT_COPY);
  CHECK(hovers.size() == 2 && !hovers[1].first && hovers[1].second == 0);
  CHECK(drops.size() == 1 && drops[0].size() == 2);
  if (drops.size() == 1 && drops[0].size() == 2) {
    CHECK(drops[0][0] == "C:\\temp\\notes.txt");
    CHECK(drops[0][1] == "C:\\temp\\\xE6\x88\xAA\xE5\x9B\xBE.png");
  }

  // Disabled target refuses drags and emits no hover callbacks.
  target->SetEnabled(false);
  effect = DROPEFFECT_COPY;
  CHECK(SUCCEEDED(target->DragEnter(data, 0, pt, &effect)));
  CHECK(effect == DROPEFFECT_NONE);
  CHECK(hovers.size() == 2);

  data->Release();
  target->Detach();
  target->Release();
  ::DestroyWindow(hwnd);
}

}  // namespace

int main() {
  const HRESULT hr = ::OleInitialize(nullptr);
  if (FAILED(hr)) {
    std::fprintf(stderr, "OleInitialize failed\n");
    return EXIT_FAILURE;
  }

  TestMeaningfulClipboardText();
  Test24BitBottomUpDibRoundTrip();
  Test32BitZeroAlphaScreenshotBecomesOpaque();
  TestDibV5BitfieldsPreservesRealAlpha();
  TestEncodeEnforcesMaxBytes();
  TestInvalidDibRejected();
  TestWindowsDropTargetFirstAttachFiresCallbacks();

  ::OleUninitialize();
  if (g_failures > 0) {
    std::fprintf(stderr, "FAILED: %d assertions\n", g_failures);
    return EXIT_FAILURE;
  }
  std::printf("PASS: windows_clipboard_test\n");
  return EXIT_SUCCESS;
}
