#!/usr/bin/env python3
"""Generate the PDF *file* (document) icon: candidate D, "navy + ribbon".

    python3 tool/icon/generate_document_icon.py

A white page with the app icon's navy border and folded corner, and a red
"PDF" ribbon that sticks out past the left edge. Drawn with Pillow from
shapes only (the letters too), so every machine makes the same pixels and no
font is needed. Sizes of 32px and below use a simpler drawing (no text lines,
thicker border, bigger letters) so the ribbon still reads at 16px.

Writes:
  assets/icon/pdf_document_1024.png        master, for docs
  windows/runner/resources/pdf_document.ico  embedded in the exe as resource
                                             IDI_PDF_DOCUMENT (102); the
                                             installer's DefaultIcon is ",-102"
  macos/Runner/pdf_document.icns           CFBundleTypeIconFile of the PDF
                                           document type in Info.plist

Do not edit the outputs by hand; change this script and run it again.
Needs Pillow (`pip3 install pillow`).
"""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]

GRID = 256          # design grid
SS = 16             # supersampling: draw at GRID*SS, then shrink
RED = (0xC8, 0x32, 0x3A, 255)
RED_DARK = (0x8E, 0x1C, 0x23, 255)
NAVY = (0x23, 0x28, 0x4A, 255)
WHITE = (255, 255, 255, 255)
LINE = (0xC9, 0xCC, 0xD6, 255)

# Page outline in the grid: left, top, right, bottom, fold size.
PL, PT, PR, PB, FOLD = 48, 20, 212, 236, 48


def _draw(small: bool) -> Image.Image:
    n = GRID * SS
    img = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    def s(v: float) -> int:
        return round(v * SS)

    def box(l, t, r, b):
        return (s(l), s(t), s(r) - 1, s(b) - 1)

    stroke = 13 if small else 7

    # Page: navy shape, then white inside, then the corner cut.
    d.rounded_rectangle(box(PL, PT, PR, PB), radius=s(10), fill=NAVY)
    d.rounded_rectangle(box(PL + stroke, PT + stroke, PR - stroke, PB - stroke),
                        radius=s(max(10 - stroke, 2)), fill=WHITE)
    fx = PR - FOLD  # where the fold starts on the top edge
    # Remove the top-right corner beyond the fold diagonal (x - y > fx - PT).
    d.polygon([(s(fx), s(PT) - 1), (s(PR) + 1, s(PT) - 1),
               (s(PR) + 1, s(PT + FOLD))], fill=(0, 0, 0, 0))
    # Navy band along the diagonal (the border of the cut edge).
    k = stroke * 1.4142
    d.polygon([(s(fx), s(PT)), (s(PR), s(PT + FOLD)),
               (s(PR - k), s(PT + FOLD)), (s(fx - k), s(PT))], fill=NAVY)
    # The folded-over flap.
    d.polygon([(s(fx), s(PT)), (s(fx), s(PT + FOLD)), (s(PR), s(PT + FOLD))],
              fill=NAVY)

    # Text lines.
    if not small:
        for y, w in ((92, 104), (114, 88), (136, 96)):
            d.rounded_rectangle(box(76, y, 76 + w, y + 10), radius=s(5), fill=LINE)

    # Ribbon.
    if small:
        rt, rb, rr, rl = 132, 206, 196, 14
    else:
        rt, rb, rr, rl = 160, 214, 188, 22
    tail = PL + (6 if small else 2)
    d.polygon([(s(rl), s(rb)), (s(tail), s(rb)), (s(tail), s(rb + (22 if small else 20)))],
              fill=RED_DARK)
    d.rounded_rectangle(box(rl, rt, rr, rb), radius=s(10),
                        corners=(False, True, True, False), fill=RED)

    # Letters P D F, built from rectangles.
    h = (rb - rt) * (0.58 if small else 0.56)
    w = h * 0.12 + (2.5 if small else 1.5)     # stroke
    widths = (h * 0.70, h * 0.78, h * 0.62)
    gap = h * 0.17
    total = sum(widths) + 2 * gap
    x = (rl + rr) / 2 - total / 2
    y0 = (rt + rb) / 2 - h / 2
    y1 = y0 + h

    def rect(l, t, r, b, fill=WHITE, radius=0.0, corners=None):
        bx = box(l, t, r, b)
        px = max(0, min(s(radius), (bx[2] - bx[0]) // 2 - 2, (bx[3] - bx[1]) // 2 - 2))
        d.rounded_rectangle(bx, radius=px, fill=fill,
                            corners=corners)

    # P
    pw = widths[0]
    bowl = h * 0.60
    rect(x, y0, x + pw, y0 + bowl, radius=bowl / 2, corners=(False, True, True, False))
    rect(x + w, y0 + w, x + pw - w, y0 + bowl - w, fill=RED,
         radius=(bowl - 2 * w) / 2, corners=(False, True, True, False))
    rect(x, y0, x + w, y1)
    x += pw + gap
    # D
    dw = widths[1]
    rect(x, y0, x + dw, y1, radius=h * 0.45, corners=(False, True, True, False))
    rect(x + w, y0 + w, x + dw - w, y1 - w, fill=RED,
         radius=h * 0.45 - w, corners=(False, True, True, False))
    x += dw + gap
    # F
    fw = widths[2]
    rect(x, y0, x + w, y1)
    rect(x, y0, x + fw, y0 + w)
    mid = y0 + h * 0.46
    rect(x, mid, x + fw * 0.82, mid + w)

    return img


def render(size: int) -> Image.Image:
    return _draw(small=size <= 32).resize((size, size), Image.LANCZOS)


def main() -> None:
    master = render(1024)
    out = ROOT / 'assets/icon/pdf_document_1024.png'
    master.save(out)
    print('wrote', out.relative_to(ROOT))

    win = ROOT / 'windows/runner/resources'
    if win.is_dir():
        sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
        frames = [render(n) for n in sizes]
        path = win / 'pdf_document.ico'
        frames[-1].save(path, sizes=[(n, n) for n in sizes], append_images=frames[:-1])
        print('wrote', path.relative_to(ROOT))

    mac = ROOT / 'macos/Runner'
    if mac.is_dir():
        sizes = [16, 32, 64, 128, 256, 512, 1024]
        frames = [render(n) for n in sizes]
        path = mac / 'pdf_document.icns'
        frames[-1].save(path, append_images=frames[:-1])
        print('wrote', path.relative_to(ROOT))


if __name__ == '__main__':
    main()
