#!/usr/bin/env python3
"""Generate TEUMVIEW launcher/splash/store icons from vector-like primitives.

The icon PNGs are generated artifacts: the repository's source of truth is
this script (plus branding/icon.svg as a design reference), so the design
can be versioned and pushed as text. scripts/bootstrap_android.sh runs
this before copying branding/android-res into the Android scaffold, which
means a fresh checkout always builds with the current icon even if the
checked-in PNGs are stale.

Standard library only (zlib/struct PNG writer, supersampled rasterizer),
so it runs anywhere python3 does, including CI, with no Pillow install.

Design (512-unit space): pure navy-black #070B12, thin white "12" with an
amber colon on the left panel, a hairline divider, and a 4x4 calendar-dot
grid on the right panel with one amber-ringed day.
"""
import math
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

BG = (7, 11, 18, 255)          # #070B12
INK = (245, 247, 250, 255)     # thin white numerals
AMBER = (232, 163, 61, 255)    # #E8A33D point color
LINE = (62, 72, 87, 255)       # hairline divider / underline
DOT = (200, 208, 220, 255)     # calendar dots
CLEAR = (0, 0, 0, 0)


def _arc(cx, cy, r, start_deg, end_deg, steps=40):
    return [
        (cx + r * math.cos(math.radians(start_deg + (end_deg - start_deg) * i / steps)),
         cy + r * math.sin(math.radians(start_deg + (end_deg - start_deg) * i / steps)))
        for i in range(steps + 1)
    ]


# Stroke paths in 512-unit design space: (points, width, color)
def _paths():
    # Screen coords (y down): sweep 195 -> 370 passes over the top (270).
    two = _arc(152, 242, 31, 195, 370) + [(121, 330), (186, 330)]
    return [
        ([(76, 240), (99, 214), (99, 330)], 7, INK),   # "1"
        (two, 7, INK),                                  # "2"
        ([(256, 92), (256, 408)], 3, LINE),             # panel divider
        ([(55, 378), (200, 378)], 3, LINE),             # underline
    ]


def _circles():
    dots = []
    for row, y in enumerate((148, 204, 260, 316)):
        for col, x in enumerate((308, 356, 404, 452)):
            if (col, row) == (2, 1):
                continue  # amber-ringed day, drawn below
            dots.append((x, y, 5, DOT, 0))
    dots.append((404, 204, 14, AMBER, 4))   # ring (stroke width 4)
    dots.append((404, 204, 5, AMBER, 0))    # ring center dot
    dots.append((214, 232, 9, AMBER, 0))    # colon, upper
    dots.append((214, 288, 9, AMBER, 0))    # colon, lower
    return dots


class Canvas:
    """Supersampled RGBA canvas; shapes drawn hard-edged, averaged down."""

    def __init__(self, size, background):
        self.size = size
        self.ss = max(1, round(1024 / size))
        self.w = size * self.ss
        self.px = bytearray(background * (self.w * self.w))

    def _set(self, x, y, color):
        if 0 <= x < self.w and 0 <= y < self.w:
            i = (y * self.w + x) * 4
            self.px[i:i + 4] = bytes(color)

    def _scale(self, v, offset, scale):
        return (offset + v * scale) * self.w / 512.0

    def segment(self, p1, p2, width, color, offset, scale):
        x1, y1 = (self._scale(p1[0], offset, scale), self._scale(p1[1], offset, scale))
        x2, y2 = (self._scale(p2[0], offset, scale), self._scale(p2[1], offset, scale))
        half = width * scale * self.w / 512.0 / 2.0
        dx, dy = x2 - x1, y2 - y1
        length2 = dx * dx + dy * dy or 1.0
        for y in range(int(min(y1, y2) - half - 1), int(max(y1, y2) + half + 2)):
            for x in range(int(min(x1, x2) - half - 1), int(max(x1, x2) + half + 2)):
                t = max(0.0, min(1.0, ((x - x1) * dx + (y - y1) * dy) / length2))
                if math.hypot(x - (x1 + t * dx), y - (y1 + t * dy)) <= half:
                    self._set(x, y, color)

    def circle(self, cx, cy, r, color, stroke, offset, scale):
        cx, cy = self._scale(cx, offset, scale), self._scale(cy, offset, scale)
        r *= scale * self.w / 512.0
        inner = r - stroke * scale * self.w / 512.0 if stroke else -1
        for y in range(int(cy - r - 1), int(cy + r + 2)):
            for x in range(int(cx - r - 1), int(cx + r + 2)):
                d = math.hypot(x - cx, y - cy)
                if inner < d <= r:
                    self._set(x, y, color)

    def finish(self):
        """Box-downsample to final size, returning RGBA rows."""
        ss, size = self.ss, self.size
        rows = []
        for y in range(size):
            row = bytearray()
            for x in range(size):
                acc = [0, 0, 0, 0]
                for yy in range(y * ss, (y + 1) * ss):
                    base = yy * self.w * 4
                    for xx in range(x * ss, (x + 1) * ss):
                        i = base + xx * 4
                        # Premultiply by alpha so transparent edges stay clean.
                        a = self.px[i + 3]
                        acc[0] += self.px[i] * a
                        acc[1] += self.px[i + 1] * a
                        acc[2] += self.px[i + 2] * a
                        acc[3] += a
                n = ss * ss
                alpha = acc[3] // n
                if alpha:
                    row += bytes((acc[0] // acc[3], acc[1] // acc[3],
                                  acc[2] // acc[3], alpha))
                else:
                    row += b"\x00\x00\x00\x00"
            rows.append(bytes(row))
        return rows


def render(size, background=BG, inset=0.0):
    """inset: fraction of the canvas left empty on each side (adaptive
    foreground safe zone); 0 draws the full-bleed icon."""
    canvas = Canvas(size, background)
    offset = 512 * inset
    scale = 1.0 - 2 * inset
    for points, width, color in _paths():
        for p1, p2 in zip(points, points[1:]):
            canvas.segment(p1, p2, width, color, offset, scale)
    for cx, cy, r, color, stroke in _circles():
        canvas.circle(cx, cy, r, color, stroke, offset, scale)
    return canvas.finish()


def write_png(path, size, rows):
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data
                + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF))

    raw = b"".join(b"\x00" + row for row in rows)
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9))
           + chunk(b"IEND", b""))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)
    print(f"generated {path.relative_to(ROOT)} ({size}x{size})")


def main():
    res = ROOT / "branding" / "android-res"
    # Adaptive-icon foreground: transparent, content inside the safe zone.
    write_png(res / "drawable-nodpi" / "teumview_foreground.png", 432,
              render(432, background=CLEAR, inset=0.14))
    # Splash mark and legacy launcher icons: full-bleed design.
    write_png(res / "drawable-nodpi" / "teumview_splash.png", 192, render(192))
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                          ("xxhdpi", 144), ("xxxhdpi", 192)):
        write_png(res / f"mipmap-{density}" / "ic_launcher.png", size, render(size))
    # Play Store listing icon.
    write_png(ROOT / "branding" / "play-store-icon-512.png", 512, render(512))


if __name__ == "__main__":
    main()
