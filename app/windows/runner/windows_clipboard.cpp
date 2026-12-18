#include "windows_clipboard.h"

#include <objbase.h>
#include <wincodec.h>

#include <algorithm>
#include <climits>
#include <cstring>
#include <limits>

#include "utils.h"

namespace desktop_clipboard {

namespace {

constexpr int kMaxImageDimension = 16384;
constexpr uint64_t kMaxImagePixels = 64ULL * 1024ULL * 1024ULL;
constexpr size_t kMaxRawDibBytes = 256ULL * 1024ULL * 1024ULL;
constexpr uint8_t kPngSignature[8] = {0x89, 0x50, 0x4E, 0x47,
                                      0x0D, 0x0A, 0x1A, 0x0A};

class ClipboardGuard {
 public:
  explicit ClipboardGuard(HWND owner) {
    // Clipboard viewers / screenshot tools briefly lock the clipboard; retry a
    // few milliseconds before giving up.
    for (int attempt = 0; attempt < 4; ++attempt) {
      if (::OpenClipboard(owner)) {
        opened_ = true;
        return;
      }
      ::Sleep(5);
    }
  }

  ~ClipboardGuard() {
    if (opened_) {
      ::CloseClipboard();
    }
  }

  ClipboardGuard(const ClipboardGuard&) = delete;
  ClipboardGuard& operator=(const ClipboardGuard&) = delete;

  bool is_open() const { return opened_; }

 private:
  bool opened_ = false;
};

template <typename T>
class ComPtr {
 public:
  ComPtr() = default;
  ~ComPtr() { Reset(); }

  ComPtr(const ComPtr&) = delete;
  ComPtr& operator=(const ComPtr&) = delete;

  T** Put() {
    Reset();
    return &ptr_;
  }

  T* Get() const { return ptr_; }
  T* operator->() const { return ptr_; }
  explicit operator bool() const { return ptr_ != nullptr; }

  void Reset() {
    if (ptr_ != nullptr) {
      ptr_->Release();
      ptr_ = nullptr;
    }
  }

 private:
  T* ptr_ = nullptr;
};

UINT PngFormat() {
  static const UINT fmt = ::RegisterClipboardFormatW(L"PNG");
  return fmt;
}

UINT MimePngFormat() {
  static const UINT fmt = ::RegisterClipboardFormatW(L"image/png");
  return fmt;
}

bool HasPngSignature(const uint8_t* data, size_t size) {
  return data != nullptr && size >= sizeof(kPngSignature) &&
         std::memcmp(data, kPngSignature, sizeof(kPngSignature)) == 0;
}

uint8_t ExtractMaskChannel(uint32_t pixel, uint32_t mask) {
  if (mask == 0) {
    return 0;
  }
  unsigned long shift = 0;
  while (((mask >> shift) & 1u) == 0u && shift < 32) {
    ++shift;
  }
  uint32_t shifted_mask = mask >> shift;
  uint32_t value = (pixel & mask) >> shift;
  if (shifted_mask == 0xFFu) {
    return static_cast<uint8_t>(value);
  }
  if (shifted_mask == 0) {
    return 0;
  }
  return static_cast<uint8_t>((static_cast<uint64_t>(value) * 255ULL +
                               (shifted_mask / 2ULL)) /
                              shifted_mask);
}

enum class DirectDecodeStatus {
  kDecoded,
  kUnsupported,
  kInvalid,
};

DirectDecodeStatus DecodeDibDirect(const uint8_t* data, size_t size,
                                   const BITMAPINFOHEADER& hdr, int width,
                                   int height, bool top_down,
                                   size_t pixel_offset, DecodedImage* out) {
  const uint16_t bpp = hdr.biBitCount;
  const DWORD comp = hdr.biCompression;
  if (comp != BI_RGB && comp != BI_BITFIELDS) {
    return DirectDecodeStatus::kUnsupported;
  }
  if (bpp != 32 && bpp != 24 && bpp != 16) {
    return DirectDecodeStatus::kUnsupported;
  }
  if (comp == BI_BITFIELDS && bpp != 32 && bpp != 16) {
    return DirectDecodeStatus::kInvalid;
  }

  uint32_t r_mask = 0;
  uint32_t g_mask = 0;
  uint32_t b_mask = 0;
  uint32_t a_mask = 0;

  if (comp == BI_BITFIELDS) {
    if (hdr.biSize >= sizeof(BITMAPV4HEADER)) {
      BITMAPV4HEADER v4{};
      std::memcpy(&v4, data, sizeof(BITMAPV4HEADER));
      r_mask = v4.bV4RedMask;
      g_mask = v4.bV4GreenMask;
      b_mask = v4.bV4BlueMask;
      a_mask = v4.bV4AlphaMask;
    } else {
      if (hdr.biSize + 12 > size) {
        return DirectDecodeStatus::kInvalid;
      }
      std::memcpy(&r_mask, data + hdr.biSize + 0, 4);
      std::memcpy(&g_mask, data + hdr.biSize + 4, 4);
      std::memcpy(&b_mask, data + hdr.biSize + 8, 4);
      a_mask = 0;
    }
    if (r_mask == 0 && g_mask == 0 && b_mask == 0) {
      return DirectDecodeStatus::kInvalid;
    }
  } else if (bpp == 16) {
    r_mask = 0x7C00u;
    g_mask = 0x03E0u;
    b_mask = 0x001Fu;
    a_mask = 0;
  }

  const uint64_t row_bytes_u64 =
      ((static_cast<uint64_t>(width) * bpp + 31ULL) / 32ULL) * 4ULL;
  const uint64_t total_src_u64 = row_bytes_u64 * static_cast<uint64_t>(height);
  if (pixel_offset > size || total_src_u64 > size - pixel_offset) {
    return DirectDecodeStatus::kInvalid;
  }
  const size_t src_stride = static_cast<size_t>(row_bytes_u64);
  const size_t dst_stride = static_cast<size_t>(width) * 4;
  std::vector<uint8_t> bgra(dst_stride * static_cast<size_t>(height));
  const uint8_t* pixels = data + pixel_offset;

  bool any_nonzero_alpha = false;
  bool any_transparent_alpha = false;
  const bool check_alpha =
      (bpp == 32 && (comp == BI_RGB || a_mask != 0));

  for (int y = 0; y < height; ++y) {
    const int src_y = top_down ? y : (height - 1 - y);
    const uint8_t* src_row = pixels + static_cast<size_t>(src_y) * src_stride;
    uint8_t* dst_row = bgra.data() + static_cast<size_t>(y) * dst_stride;

    if (bpp == 32 && comp == BI_RGB) {
      std::memcpy(dst_row, src_row, dst_stride);
      for (int x = 0; x < width; ++x) {
        const uint8_t a = dst_row[static_cast<size_t>(x) * 4 + 3];
        if (a != 0) any_nonzero_alpha = true;
        if (a != 255) any_transparent_alpha = true;
      }
    } else if (bpp == 24) {
      for (int x = 0; x < width; ++x) {
        const size_t s = static_cast<size_t>(x) * 3;
        const size_t d = static_cast<size_t>(x) * 4;
        dst_row[d + 0] = src_row[s + 0];
        dst_row[d + 1] = src_row[s + 1];
        dst_row[d + 2] = src_row[s + 2];
        dst_row[d + 3] = 255;
      }
    } else if (bpp == 32 && comp == BI_BITFIELDS) {
      for (int x = 0; x < width; ++x) {
        uint32_t px = 0;
        std::memcpy(&px, src_row + static_cast<size_t>(x) * 4, 4);
        const size_t d = static_cast<size_t>(x) * 4;
        dst_row[d + 0] = ExtractMaskChannel(px, b_mask);
        dst_row[d + 1] = ExtractMaskChannel(px, g_mask);
        dst_row[d + 2] = ExtractMaskChannel(px, r_mask);
        const uint8_t a =
            a_mask != 0 ? ExtractMaskChannel(px, a_mask) : 255;
        dst_row[d + 3] = a;
        if (a_mask != 0) {
          if (a != 0) any_nonzero_alpha = true;
          if (a != 255) any_transparent_alpha = true;
        }
      }
    } else {
      // 16-bit BI_RGB (RGB555) or BI_BITFIELDS (RGB565 / custom masks).
      for (int x = 0; x < width; ++x) {
        uint16_t px = 0;
        std::memcpy(&px, src_row + static_cast<size_t>(x) * 2, 2);
        const size_t d = static_cast<size_t>(x) * 4;
        dst_row[d + 0] = ExtractMaskChannel(px, b_mask);
        dst_row[d + 1] = ExtractMaskChannel(px, g_mask);
        dst_row[d + 2] = ExtractMaskChannel(px, r_mask);
        dst_row[d + 3] = 255;
      }
    }
  }

  // Many Windows apps (Snipping Tool, Paint, PrintScreen) emit 32-bit DIBs
  // with all-zero alpha bytes (BGRX). Force opaque 0xFF so pasted screenshots
  // never become completely transparent.
  bool has_alpha = false;
  if (check_alpha) {
    if (!any_nonzero_alpha) {
      for (size_t i = 3; i < bgra.size(); i += 4) {
        bgra[i] = 255;
      }
    } else if (any_transparent_alpha) {
      has_alpha = true;
    }
  }

  out->width = width;
  out->height = height;
  out->bgra = std::move(bgra);
  out->has_alpha = has_alpha;
  return DirectDecodeStatus::kDecoded;
}

bool DecodeDibViaGdi(const uint8_t* data, size_t size,
                     const BITMAPINFOHEADER& hdr, int width, int height,
                     size_t pixel_offset, DecodedImage* out) {
  // Only uncompressed palettized BI_RGB DIBs (1/4/8 bpp) reach GDI, and only
  // after verifying the entire pixel buffer fits inside [data, data + size) so
  // CreateDIBitmap can never read past the backing buffer.
  if (hdr.biCompression != BI_RGB ||
      (hdr.biBitCount != 1 && hdr.biBitCount != 4 && hdr.biBitCount != 8)) {
    return false;
  }
  const uint64_t row_bytes_u64 =
      ((static_cast<uint64_t>(width) * hdr.biBitCount + 31ULL) / 32ULL) * 4ULL;
  const uint64_t total_src_u64 = row_bytes_u64 * static_cast<uint64_t>(height);
  if (pixel_offset >= size || total_src_u64 > size - pixel_offset) {
    return false;
  }
  HDC screen_dc = ::GetDC(nullptr);
  if (screen_dc == nullptr) {
    return false;
  }
  const auto* bmi = reinterpret_cast<const BITMAPINFO*>(data);
  HBITMAP bmp = ::CreateDIBitmap(screen_dc, &bmi->bmiHeader, CBM_INIT,
                                 data + pixel_offset, bmi, DIB_RGB_COLORS);
  if (bmp == nullptr) {
    ::ReleaseDC(nullptr, screen_dc);
    return false;
  }

  BITMAPINFO dst_bmi{};
  dst_bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  dst_bmi.bmiHeader.biWidth = width;
  dst_bmi.bmiHeader.biHeight = -height;  // top-down
  dst_bmi.bmiHeader.biPlanes = 1;
  dst_bmi.bmiHeader.biBitCount = 32;
  dst_bmi.bmiHeader.biCompression = BI_RGB;

  std::vector<uint8_t> bgra(static_cast<size_t>(width) *
                            static_cast<size_t>(height) * 4);
  const int lines = ::GetDIBits(screen_dc, bmp, 0, static_cast<UINT>(height),
                                bgra.data(), &dst_bmi, DIB_RGB_COLORS);
  ::DeleteObject(bmp);
  ::ReleaseDC(nullptr, screen_dc);
  if (lines != height) {
    return false;
  }
  for (size_t i = 3; i < bgra.size(); i += 4) {
    bgra[i] = 255;
  }
  out->width = width;
  out->height = height;
  out->bgra = std::move(bgra);
  out->has_alpha = false;
  return true;
}

bool CopyRawClipboardBytes(UINT format, size_t max_bytes,
                           std::vector<uint8_t>* out, bool* too_large) {
  if (too_large != nullptr) {
    *too_large = false;
  }
  HANDLE handle = ::GetClipboardData(format);
  if (handle == nullptr) {
    return false;
  }
  const size_t size = ::GlobalSize(handle);
  if (size == 0) {
    return false;
  }
  if (size > max_bytes) {
    if (too_large != nullptr) {
      *too_large = true;
    }
    return false;
  }
  const void* ptr = ::GlobalLock(handle);
  if (ptr == nullptr) {
    return false;
  }
  out->resize(size);
  std::memcpy(out->data(), ptr, size);
  ::GlobalUnlock(handle);
  return true;
}

}  // namespace

std::vector<std::string> ExtractDropPaths(HDROP drop) {
  std::vector<std::string> paths;
  if (drop == nullptr) {
    return paths;
  }
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFFu, nullptr, 0);
  if (count == 0) {
    return paths;
  }
  paths.reserve(count);
  for (UINT i = 0; i < count; ++i) {
    const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
    if (length == 0 || length >= UNICODE_STRING_MAX_CHARS) {
      continue;
    }
    std::wstring wide(static_cast<size_t>(length) + 1, L'\0');
    const UINT written =
        ::DragQueryFileW(drop, i, wide.data(), length + 1);
    if (written == 0) {
      continue;
    }
    wide.resize(written);
    std::string utf8 = Utf8FromUtf16(wide.c_str());
    if (!utf8.empty()) {
      paths.push_back(std::move(utf8));
    }
  }
  return paths;
}

bool HasMeaningfulClipboardText(const wchar_t* text, size_t max_chars) {
  if (text == nullptr || max_chars == 0) {
    return false;
  }
  for (size_t i = 0; i < max_chars; ++i) {
    const wchar_t ch = text[i];
    if (ch == L'\0') {
      break;
    }
    if (ch != 0xFFFC) {
      return true;
    }
  }
  return false;
}

bool DecodeDibToBgra(const uint8_t* data, size_t size, DecodedImage* out) {
  if (data == nullptr || out == nullptr || size < sizeof(BITMAPINFOHEADER)) {
    return false;
  }
  BITMAPINFOHEADER hdr{};
  std::memcpy(&hdr, data, sizeof(BITMAPINFOHEADER));
  if (hdr.biSize < sizeof(BITMAPINFOHEADER) || hdr.biSize > size) {
    return false;
  }
  if (hdr.biPlanes != 1 || hdr.biWidth <= 0 || hdr.biHeight == 0 ||
      hdr.biHeight == INT_MIN) {
    return false;
  }
  const int width = hdr.biWidth;
  const bool top_down = hdr.biHeight < 0;
  const int height = top_down ? -hdr.biHeight : hdr.biHeight;
  if (width > kMaxImageDimension || height > kMaxImageDimension) {
    return false;
  }
  if (static_cast<uint64_t>(width) * static_cast<uint64_t>(height) >
      kMaxImagePixels) {
    return false;
  }

  uint64_t extra_masks = 0;
  if (hdr.biSize == sizeof(BITMAPINFOHEADER) &&
      hdr.biCompression == BI_BITFIELDS) {
    extra_masks = 12;
  }
  uint64_t palette_entries = 0;
  if (hdr.biBitCount <= 8) {
    palette_entries =
        hdr.biClrUsed != 0 ? hdr.biClrUsed : (1ULL << hdr.biBitCount);
  } else {
    palette_entries = hdr.biClrUsed;
  }
  if (palette_entries > 65536ULL) {
    return false;
  }
  const uint64_t pixel_offset_u64 =
      static_cast<uint64_t>(hdr.biSize) + extra_masks + palette_entries * 4ULL;
  if (pixel_offset_u64 > size) {
    return false;
  }
  const size_t pixel_offset = static_cast<size_t>(pixel_offset_u64);

  switch (DecodeDibDirect(data, size, hdr, width, height, top_down,
                          pixel_offset, out)) {
    case DirectDecodeStatus::kDecoded:
      return true;
    case DirectDecodeStatus::kInvalid:
      return false;
    case DirectDecodeStatus::kUnsupported:
      return DecodeDibViaGdi(data, size, hdr, width, height, pixel_offset, out);
  }
  return false;
}

bool EncodeBgraToPng(const DecodedImage& image, size_t max_bytes,
                     std::vector<uint8_t>* out_png, bool* too_large) {
  if (too_large != nullptr) {
    *too_large = false;
  }
  if (out_png == nullptr || image.width <= 0 || image.height <= 0) {
    return false;
  }
  const size_t expected_bytes =
      static_cast<size_t>(image.width) * static_cast<size_t>(image.height) * 4;
  if (image.bgra.size() != expected_bytes) {
    return false;
  }

  ComPtr<IWICImagingFactory> factory;
  HRESULT hr = ::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(factory.Put()));
  if (FAILED(hr) || !factory) {
    return false;
  }

  ComPtr<IStream> stream;
  hr = ::CreateStreamOnHGlobal(nullptr, TRUE, stream.Put());
  if (FAILED(hr) || !stream) {
    return false;
  }

  ComPtr<IWICBitmapEncoder> encoder;
  hr = factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, encoder.Put());
  if (FAILED(hr) || !encoder) {
    return false;
  }
  hr = encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache);
  if (FAILED(hr)) {
    return false;
  }

  ComPtr<IWICBitmapFrameEncode> frame;
  hr = encoder->CreateNewFrame(frame.Put(), nullptr);
  if (FAILED(hr) || !frame) {
    return false;
  }
  hr = frame->Initialize(nullptr);
  if (FAILED(hr)) {
    return false;
  }
  hr = frame->SetSize(static_cast<UINT>(image.width),
                      static_cast<UINT>(image.height));
  if (FAILED(hr)) {
    return false;
  }

  WICPixelFormatGUID desired =
      image.has_alpha ? GUID_WICPixelFormat32bppBGRA
                      : GUID_WICPixelFormat32bppBGR;
  WICPixelFormatGUID actual = desired;
  hr = frame->SetPixelFormat(&actual);
  if (FAILED(hr)) {
    return false;
  }
  if (!::IsEqualGUID(actual, desired)) {
    actual = GUID_WICPixelFormat32bppBGRA;
    hr = frame->SetPixelFormat(&actual);
    if (FAILED(hr) || !::IsEqualGUID(actual, GUID_WICPixelFormat32bppBGRA)) {
      return false;
    }
  }

  const UINT stride = static_cast<UINT>(image.width * 4);
  hr = frame->WritePixels(
      static_cast<UINT>(image.height), stride,
      static_cast<UINT>(image.bgra.size()),
      const_cast<BYTE*>(image.bgra.data()));
  if (FAILED(hr)) {
    return false;
  }
  hr = frame->Commit();
  if (FAILED(hr)) {
    return false;
  }
  hr = encoder->Commit();
  if (FAILED(hr)) {
    return false;
  }

  STATSTG stat{};
  hr = stream->Stat(&stat, STATFLAG_NONAME);
  if (FAILED(hr) || stat.cbSize.QuadPart == 0) {
    return false;
  }
  const uint64_t exact_size = stat.cbSize.QuadPart;
  if (exact_size > max_bytes) {
    if (too_large != nullptr) {
      *too_large = true;
    }
    return false;
  }

  HGLOBAL hglobal = nullptr;
  hr = ::GetHGlobalFromStream(stream.Get(), &hglobal);
  if (FAILED(hr) || hglobal == nullptr) {
    return false;
  }
  const void* ptr = ::GlobalLock(hglobal);
  if (ptr == nullptr) {
    return false;
  }
  out_png->resize(static_cast<size_t>(exact_size));
  std::memcpy(out_png->data(), ptr, static_cast<size_t>(exact_size));
  ::GlobalUnlock(hglobal);
  return true;
}

bool HasClipboardAttachment() {
  if (::IsClipboardFormatAvailable(CF_HDROP)) {
    return true;
  }
  const UINT png = PngFormat();
  const UINT mime_png = MimePngFormat();
  return (png != 0 && ::IsClipboardFormatAvailable(png)) ||
         (mime_png != 0 && ::IsClipboardFormatAvailable(mime_png)) ||
         ::IsClipboardFormatAvailable(CF_DIBV5) ||
         ::IsClipboardFormatAvailable(CF_DIB);
}

AttachmentResult ReadClipboardAttachment(HWND owner, size_t max_image_bytes) {
  AttachmentResult result;
  std::vector<uint8_t> raw_dib;
  bool dib_present = false;

  {
    ClipboardGuard clip(owner);
    if (!clip.is_open()) {
      return result;
    }

    // 1. Copied files from Explorer or apps (CF_HDROP) always win so copying
    //    files or chat images keeps original filenames and formats (e.g. GIF).
    if (::IsClipboardFormatAvailable(CF_HDROP)) {
      HANDLE handle = ::GetClipboardData(CF_HDROP);
      if (handle != nullptr) {
        auto paths = ExtractDropPaths(reinterpret_cast<HDROP>(handle));
        if (!paths.empty()) {
          result.kind = AttachmentKind::kFiles;
          result.paths = std::move(paths);
          return result;
        }
      }
    }

    // 2. If meaningful plain text is also on the clipboard (e.g. Excel cells
    //    or formatted Word selections that include a bitmap preview), let
    //    Flutter's normal text paste handle it.
    if (::IsClipboardFormatAvailable(CF_UNICODETEXT)) {
      HANDLE text_handle = ::GetClipboardData(CF_UNICODETEXT);
      if (text_handle != nullptr) {
        const size_t bytes = ::GlobalSize(text_handle);
        const auto* chars =
            static_cast<const wchar_t*>(::GlobalLock(text_handle));
        const bool has_text =
            HasMeaningfulClipboardText(chars, bytes / sizeof(wchar_t));
        if (chars != nullptr) {
          ::GlobalUnlock(text_handle);
        }
        if (has_text) {
          return result;
        }
      }
    }

    // 3. Direct PNG format (preserves original bytes and transparency).
    const UINT png_formats[2] = {PngFormat(), MimePngFormat()};
    for (UINT fmt : png_formats) {
      if (fmt == 0 || !::IsClipboardFormatAvailable(fmt)) {
        continue;
      }
      std::vector<uint8_t> png_bytes;
      bool too_large = false;
      if (CopyRawClipboardBytes(fmt, max_image_bytes, &png_bytes, &too_large)) {
        if (HasPngSignature(png_bytes.data(), png_bytes.size())) {
          result.kind = AttachmentKind::kImage;
          result.image_bytes = std::move(png_bytes);
          result.mime_type = "image/png";
          return result;
        }
      } else if (too_large) {
        result.kind = AttachmentKind::kImageTooLarge;
        return result;
      }
    }

    // 4. Snapshot DIB bytes while holding the clipboard lock briefly, then
    //    release the clipboard before running WIC PNG encoding.
    const UINT dib_formats[2] = {CF_DIBV5, CF_DIB};
    for (UINT fmt : dib_formats) {
      if (!::IsClipboardFormatAvailable(fmt)) {
        continue;
      }
      bool too_large = false;
      if (CopyRawClipboardBytes(fmt, kMaxRawDibBytes, &raw_dib, &too_large)) {
        dib_present = true;
        break;
      }
      if (too_large) {
        result.kind = AttachmentKind::kImageTooLarge;
        return result;
      }
    }
  }

  if (!dib_present) {
    return result;
  }

  DecodedImage decoded;
  if (!DecodeDibToBgra(raw_dib.data(), raw_dib.size(), &decoded)) {
    return result;
  }
  std::vector<uint8_t> png;
  bool too_large = false;
  if (EncodeBgraToPng(decoded, max_image_bytes, &png, &too_large)) {
    result.kind = AttachmentKind::kImage;
    result.image_bytes = std::move(png);
    result.mime_type = "image/png";
  } else if (too_large) {
    result.kind = AttachmentKind::kImageTooLarge;
  }
  return result;
}

}  // namespace desktop_clipboard
