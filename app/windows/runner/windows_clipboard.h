#ifndef RUNNER_WINDOWS_CLIPBOARD_H_
#define RUNNER_WINDOWS_CLIPBOARD_H_

#include <windows.h>
#include <shellapi.h>

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace desktop_clipboard {

enum class AttachmentKind {
  kNone,
  kFiles,
  kImage,
  kImageTooLarge,
};

struct AttachmentResult {
  AttachmentKind kind = AttachmentKind::kNone;
  std::vector<std::string> paths;
  std::vector<uint8_t> image_bytes;
  std::string mime_type;
};

struct DecodedImage {
  int width = 0;
  int height = 0;
  // Top-down 32-bit BGRA pixel buffer (width * height * 4 bytes).
  std::vector<uint8_t> bgra;
  // True when pixel alpha bytes carry genuine transparency; false means every
  // pixel is opaque (alpha == 0xFF).
  bool has_alpha = false;
};

// Extracts UTF-8 file paths from a Win32 HDROP handle (shared by clipboard
// CF_HDROP and OLE drag-and-drop).
std::vector<std::string> ExtractDropPaths(HDROP drop);

// Returns true when |text| contains at least one meaningful character (i.e. not
// empty and not solely U+FFFC object replacement placeholders emitted by rich
// editors when copying embedded images).
bool HasMeaningfulClipboardText(const wchar_t* text, size_t max_chars);

// Decodes a Windows CF_DIB / CF_DIBV5 payload into top-down 32-bit BGRA pixels.
// Handles BI_RGB (16/24/32 bpp), BI_BITFIELDS (16/32 bpp), and GDI fallback for
// palettized or compressed DIBs. Forces opaque alpha when a 32-bit DIB has all
// zero alpha bytes (common for screenshots and GDI bitmaps).
bool DecodeDibToBgra(const uint8_t* data, size_t size, DecodedImage* out);

// Encodes |image| into PNG bytes using Windows Imaging Component (WIC).
// Sets |too_large| to true and returns false if the encoded PNG exceeds
// |max_bytes|.
bool EncodeBgraToPng(const DecodedImage& image, size_t max_bytes,
                     std::vector<uint8_t>* out_png, bool* too_large);

// Fast check for whether the clipboard currently contains files (CF_HDROP) or
// an image format (PNG / CF_DIBV5 / CF_DIB).
bool HasClipboardAttachment();

// Reads attachments from the Windows clipboard with precedence:
//   1. CF_HDROP (copied files from Explorer / apps)
//   2. Meaningful CF_UNICODETEXT -> returns kNone so normal text paste runs
//   3. Registered PNG / image/png bytes (returned without re-encoding)
//   4. CF_DIBV5 / CF_DIB decoded and PNG-encoded via WIC
AttachmentResult ReadClipboardAttachment(HWND owner, size_t max_image_bytes);

}  // namespace desktop_clipboard

#endif  // RUNNER_WINDOWS_CLIPBOARD_H_
