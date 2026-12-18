#!/usr/bin/env python3
"""Generate Inno Setup wizard BMP artwork from the 1024px app icon master.

Uses only Python stdlib (struct + zlib) so Windows and CI builds require no
Pillow / System.Drawing dependency.
"""

from __future__ import annotations

import argparse
import math
import struct
import zlib
from pathlib import Path


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgb(path: Path) -> tuple[int, int, bytearray]:
    """Decode an 8-bit non-interlaced RGB or RGBA PNG into packed RGB bytes."""
    data = path.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"Not a PNG file: {path}")

    pos = 8
    width = height = color_type = 0
    idat = bytearray()
    while pos < len(data):
        length, chunk_type = struct.unpack(">I4s", data[pos : pos + 8])
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if chunk_type == b"IHDR":
            width, height, bit_depth, color_type, comp, flt, interlace = (
                struct.unpack(">IIBBBBB", chunk)
            )
            if bit_depth != 8 or comp != 0 or flt != 0 or interlace != 0:
                raise ValueError(f"Unsupported PNG header in {path}")
            if color_type not in (2, 6):
                raise ValueError(f"Unsupported PNG color_type={color_type}")
        elif chunk_type == b"IDAT":
            idat.extend(chunk)
        elif chunk_type == b"IEND":
            break

    bpp = 3 if color_type == 2 else 4
    stride = width * bpp
    raw = zlib.decompress(bytes(idat))
    out = bytearray(width * height * 3)
    prev = bytearray(stride)

    offset = 0
    for y in range(height):
        flt = raw[offset]
        offset += 1
        row = bytearray(raw[offset : offset + stride])
        offset += stride
        if flt == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif flt == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif flt == 3:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif flt == 4:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                up = prev[i]
                ul = prev[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + _paeth(left, up, ul)) & 0xFF
        elif flt != 0:
            raise ValueError(f"Unsupported PNG filter {flt}")
        prev = row

        dst = y * width * 3
        if bpp == 3:
            out[dst : dst + width * 3] = row
        else:
            for x in range(width):
                s = x * 4
                d = dst + x * 3
                out[d] = row[s]
                out[d + 1] = row[s + 1]
                out[d + 2] = row[s + 2]
    return width, height, out


def resize_rgb_box(
    src_w: int, src_h: int, src: bytearray, dst_w: int, dst_h: int
) -> bytearray:
    """Area-average downsample for crisp, alias-free icon scaling."""
    out = bytearray(dst_w * dst_h * 3)
    sx = src_w / dst_w
    sy = src_h / dst_h
    for y in range(dst_h):
        y0 = int(y * sy)
        y1 = max(y0 + 1, min(src_h, int((y + 1) * sy)))
        for x in range(dst_w):
            x0 = int(x * sx)
            x1 = max(x0 + 1, min(src_w, int((x + 1) * sx)))
            r = g = b = count = 0
            for yy in range(y0, y1):
                base = yy * src_w * 3
                for xx in range(x0, x1):
                    idx = base + xx * 3
                    r += src[idx]
                    g += src[idx + 1]
                    b += src[idx + 2]
                    count += 1
            d = (y * dst_w + x) * 3
            out[d] = r // count
            out[d + 1] = g // count
            out[d + 2] = b // count
    return out


def write_bmp24(path: Path, width: int, height: int, rgb: bytearray) -> None:
    """Write an uncompressed bottom-up 24-bit Windows BMP."""
    row_bytes = width * 3
    pad = (4 - (row_bytes % 4)) % 4
    pixel_size = (row_bytes + pad) * height
    file_size = 54 + pixel_size

    header = struct.pack(
        "<2sIHHI", b"BM", file_size, 0, 0, 54
    ) + struct.pack(
        "<IIIHHIIIIII",
        40,
        width,
        height,
        1,
        24,
        0,
        pixel_size,
        2835,
        2835,
        0,
        0,
    )

    pad_bytes = b"\x00" * pad
    rows = bytearray()
    for y in range(height - 1, -1, -1):
        base = y * width * 3
        for x in range(width):
            i = base + x * 3
            rows.append(rgb[i + 2])
            rows.append(rgb[i + 1])
            rows.append(rgb[i])
        rows.extend(pad_bytes)

    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + bytes(rows))


def _clamp8(v: float) -> int:
    return 0 if v < 0 else (255 if v > 255 else int(v + 0.5))


def _rounded_rect_alpha(x: float, y: float, size: float, radius: float) -> float:
    """Anti-aliased coverage for a rounded square of width/height |size|."""
    dx = max(0.0, abs(x - size * 0.5) - (size * 0.5 - radius))
    dy = max(0.0, abs(y - size * 0.5) - (size * 0.5 - radius))
    dist = math.hypot(dx, dy) - radius
    return max(0.0, min(1.0, 0.5 - dist))


def render_banner(
    width: int,
    height: int,
    icon_w: int,
    icon_h: int,
    icon_rgb: bytearray,
) -> bytearray:
    """Render vertical welcome/finish wizard banner with deep slate-indigo atmosphere."""
    buf = bytearray(width * height * 3)
    cx = width * 0.5
    cy = height * 0.37
    glow_r = width * 0.92

    for y in range(height):
        ty = y / max(1, height - 1)
        # Deep midnight obsidian -> oceanic slate gradient.
        base_r = 14.0 + 10.0 * ty
        base_g = 18.0 + 18.0 * ty
        base_b = 30.0 + 28.0 * ty

        # Subtle bottom teal ambient tint.
        bottom_glow = max(0.0, (ty - 0.55) / 0.45) ** 2
        base_r += 6.0 * bottom_glow
        base_g += 22.0 * bottom_glow
        base_b += 34.0 * bottom_glow

        for x in range(width):
            dx = (x - cx) / glow_r
            dy = (y - cy) / (glow_r * 1.15)
            d2 = dx * dx + dy * dy
            aura = math.exp(-d2 * 2.4)
            r = base_r + 34.0 * aura
            g = base_g + 64.0 * aura
            b = base_b + 112.0 * aura

            # Hairline right-edge separator so banner meets light/dark dialog cleanly.
            if x == width - 1:
                r = r * 0.72 + 255.0 * 0.10
                g = g * 0.72 + 255.0 * 0.10
                b = b * 0.72 + 255.0 * 0.14

            idx = (y * width + x) * 3
            buf[idx] = _clamp8(r)
            buf[idx + 1] = _clamp8(g)
            buf[idx + 2] = _clamp8(b)

    # Composite centered squircle app icon with soft elevation shadow.
    icon_size = int(round(width * 0.48))
    scaled = resize_rgb_box(icon_w, icon_h, icon_rgb, icon_size, icon_size)
    ox = (width - icon_size) // 2
    oy = int(round(height * 0.37 - icon_size * 0.5))
    radius = icon_size * 0.24

    # Soft shadow behind icon (wide pad so Gaussian tail fades cleanly to 0).
    shadow_sigma = max(8.0, icon_size * 0.16)
    shadow_pad = int(math.ceil(shadow_sigma * 3.0))
    for y in range(max(0, oy - shadow_pad), min(height, oy + icon_size + shadow_pad + int(icon_size * 0.1))):
        for x in range(max(0, ox - shadow_pad), min(width, ox + icon_size + shadow_pad)):
            sx = x - ox
            sy = y - (oy + icon_size * 0.08)
            dx = max(0.0, abs(sx - icon_size * 0.5) - (icon_size * 0.5 - radius))
            dy = max(0.0, abs(sy - icon_size * 0.5) - (icon_size * 0.5 - radius))
            dist = max(0.0, math.hypot(dx, dy) - radius)
            sh = 0.42 * math.exp(-(dist * dist) / (shadow_sigma * shadow_sigma))
            if sh > 0.002:
                idx = (y * width + x) * 3
                buf[idx] = _clamp8(buf[idx] * (1.0 - sh))
                buf[idx + 1] = _clamp8(buf[idx + 1] * (1.0 - sh))
                buf[idx + 2] = _clamp8(buf[idx + 2] * (1.0 - sh))

    for iy in range(icon_size):
        py = oy + iy
        if py < 0 or py >= height:
            continue
        for ix in range(icon_size):
            px = ox + ix
            if px < 0 or px >= width:
                continue
            alpha = _rounded_rect_alpha(ix + 0.5, iy + 0.5, float(icon_size), radius)
            if alpha <= 0.0:
                continue
            s = (iy * icon_size + ix) * 3
            d = (py * width + px) * 3
            buf[d] = _clamp8(buf[d] * (1.0 - alpha) + scaled[s] * alpha)
            buf[d + 1] = _clamp8(buf[d + 1] * (1.0 - alpha) + scaled[s + 1] * alpha)
            buf[d + 2] = _clamp8(buf[d + 2] * (1.0 - alpha) + scaled[s + 2] * alpha)

    # Subtle decorative accent rule beneath the icon.
    bar_w = int(round(width * 0.24))
    bar_h = max(2, width // 82)
    bar_x0 = (width - bar_w) // 2
    bar_y0 = oy + icon_size + int(round(height * 0.075))
    for y in range(bar_y0, min(height, bar_y0 + bar_h)):
        for x in range(bar_x0, min(width, bar_x0 + bar_w)):
            t = (x - bar_x0) / max(1, bar_w - 1)
            fade = math.sin(t * math.pi)
            d = (y * width + x) * 3
            buf[d] = _clamp8(buf[d] * (1.0 - 0.55 * fade) + 125.0 * 0.55 * fade)
            buf[d + 1] = _clamp8(buf[d + 1] * (1.0 - 0.55 * fade) + 178.0 * 0.55 * fade)
            buf[d + 2] = _clamp8(buf[d + 2] * (1.0 - 0.55 * fade) + 255.0 * 0.55 * fade)

    return buf


def render_small(
    width: int,
    height: int,
    icon_w: int,
    icon_h: int,
    icon_rgb: bytearray,
) -> bytearray:
    """Render top-right header badge BMP (clean neutral card + rounded app icon)."""
    buf = bytearray(width * height * 3)
    # Clean crisp white/neutral header backdrop matching Inno modern header bar.
    for i in range(0, len(buf), 3):
        buf[i] = 255
        buf[i + 1] = 255
        buf[i + 2] = 255

    icon_size = min(width, height) - max(6, min(width, height) // 7)
    scaled = resize_rgb_box(icon_w, icon_h, icon_rgb, icon_size, icon_size)
    ox = (width - icon_size) // 2
    oy = (height - icon_size) // 2
    radius = icon_size * 0.24

    for iy in range(icon_size):
        py = oy + iy
        for ix in range(icon_size):
            px = ox + ix
            alpha = _rounded_rect_alpha(ix + 0.5, iy + 0.5, float(icon_size), radius)
            if alpha <= 0.0:
                continue
            s = (iy * icon_size + ix) * 3
            d = (py * width + px) * 3
            buf[d] = _clamp8(buf[d] * (1.0 - alpha) + scaled[s] * alpha)
            buf[d + 1] = _clamp8(buf[d + 1] * (1.0 - alpha) + scaled[s + 1] * alpha)
            buf[d + 2] = _clamp8(buf[d + 2] * (1.0 - alpha) + scaled[s + 2] * alpha)

    return buf


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate Inno Setup BMP artwork")
    parser.add_argument(
        "--source",
        type=Path,
        default=Path(__file__).resolve().parents[2]
        / "app/ios/Runner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
    )
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    w, h, rgb = decode_png_rgb(args.source)
    write_bmp24(args.out / "wizard-banner.bmp", 164, 314, render_banner(164, 314, w, h, rgb))
    write_bmp24(args.out / "wizard-banner-200.bmp", 328, 628, render_banner(328, 628, w, h, rgb))
    write_bmp24(args.out / "wizard-small.bmp", 55, 58, render_small(55, 58, w, h, rgb))
    write_bmp24(args.out / "wizard-small-200.bmp", 110, 116, render_small(110, 116, w, h, rgb))


if __name__ == "__main__":
    main()
