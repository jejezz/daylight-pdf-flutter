#!/usr/bin/env python3
"""Daylight PDF 아이콘을 그려서 모든 플랫폼 아이콘을 만든다.

    python3 tool/icon/make_pdf_icon.py

붉은 문서 + 흰 "PDF" 글씨 + 오른쪽 아래 고양이 발자국 도장. 그림은 이 파일이 직접 그린다
(고양이 원본 이미지가 필요 없다). 그린 글리프를 assets/icon/source_glyph.png(1024px)에 저장하고,
플랫폼별 크기·모양은 generate_icons.py의 함수를 그대로 쓴다. 다른 점은 둘이다:
  - 판(plate)은 보라 그라디언트 대신 크림색 단색이다 (문서가 붉으므로).
  - Windows·Linux 아이콘은 판 없이 문서만 쓴다 — 탐색기가 PDF 파일 아이콘으로
    앱 아이콘을 그대로 쓰기 때문에 문서 모양이 곧 파일 아이콘이다.
글씨는 Windows 글꼴(arialbd.ttf)을 쓴다. 글꼴이 없으면 DejaVuSans-Bold 등을 찾는다.
"""
from __future__ import annotations

import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
import generate_icons as gi  # noqa: E402

SS = 4096            # 그리는 캔버스 (180 단위 좌표 → SS)
K = SS / 180
RED = (0xA8, 0x22, 0x26, 255)
RED_DARK = (0x6E, 0x14, 0x17, 255)
WHITE = (255, 255, 255, 255)
CREAM = (0xF3, 0xEE, 0xE8)
FONTS = ['arialbd.ttf', 'C:/Windows/Fonts/arialbd.ttf', '/System/Library/Fonts/Supplemental/Arial Bold.ttf',
         'DejaVuSans-Bold.ttf', '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf']


def font(size: int) -> ImageFont.FreeTypeFont:
    for name in FONTS:
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            continue
    raise SystemExit('PDF 글씨에 쓸 굵은 글꼴을 찾지 못했다')


def pts(*xy: float) -> list[tuple[float, float]]:
    return [(xy[i] * K, xy[i + 1] * K) for i in range(0, len(xy), 2)]


def ellipse(d: ImageDraw.ImageDraw, cx: float, cy: float, rx: float, ry: float,
            rot: float, fill) -> None:
    a = math.radians(rot)
    poly = []
    for i in range(72):
        t = 2 * math.pi * i / 72
        x, y = rx * math.cos(t), ry * math.sin(t)
        poly.append(((cx + x * math.cos(a) - y * math.sin(a)) * K,
                     (cy + x * math.sin(a) + y * math.cos(a)) * K))
    d.polygon(poly, fill=fill)


def paw(d: ImageDraw.ImageDraw, cx: float, cy: float, s: float, fill) -> None:
    ellipse(d, cx, cy + 8 * s, 12 * s, 10 * s, 0, fill)
    for dx, dy, rot in ((-15, -4, -20), (-6, -14, 0), (6, -14, 0), (15, -4, 20)):
        ellipse(d, cx + dx * s, cy + dy * s, 4.5 * s, 6 * s, rot, fill)


def draw_glyph(em: float = 46, text_y: float = 98) -> Image.Image:
    page = Image.new('RGBA', (SS, SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(page)
    d.polygon(pts(24, 10, 114, 10, 156, 52, 156, 170, 24, 170), fill=RED)
    d.polygon(pts(114, 10, 114, 52, 156, 52), fill=RED_DARK)
    f = font(round(em * K))  # em: 글자 크기(180 단위 좌표). 대문자 높이는 약 0.72배
    d.text((90 * K, text_y * K), 'PDF', font=f, fill=WHITE, anchor='ms')
    page = page.rotate(6, resample=Image.BICUBIC, center=(90 * K, 90 * K))  # 시안은 -6° (반시계)

    d = ImageDraw.Draw(page)
    d.ellipse(((136 - 32) * K, (140 - 32) * K, (136 + 32) * K, (140 + 32) * K),
              fill=RED, outline=None)
    d.ellipse(((136 - 28) * K, (140 - 28) * K, (136 + 28) * K, (140 + 28) * K), fill=WHITE)
    paw(d, 136, 143, 0.8, RED)
    art = page.crop(page.getbbox())
    return gi.centre(Image.new('RGBA', (gi.MASTER, gi.MASTER), (0, 0, 0, 0)),
                     gi.fit(art, gi.MASTER))


def cream_plate(size: int) -> Image.Image:
    return Image.new('RGB', (size, size), CREAM)


def main() -> None:
    glyph = draw_glyph()
    gi.ICON_DIR.mkdir(parents=True, exist_ok=True)
    glyph.save(gi.ICON_DIR / 'source_glyph.png')
    print('glyph    assets/icon/source_glyph.png')

    gi.gradient = cream_plate      # 판 색: 크림 단색
    gi.MAC_GLYPH = 620             # 판(824) 안에서 문서를 크게
    gi.DESKTOP_GLYPH_FRACTION = 0.80
    gi.WINDOWS_GLYPH_FRACTION = 1.0

    mac = gi.macos_icon(glyph)
    mac.save(gi.ICON_DIR / 'app_icon_1024.png')
    mac.resize((256, 256), Image.LANCZOS).save(gi.ICON_DIR / 'app_icon.png')
    print('master   assets/icon/app_icon_1024.png, app_icon.png (256)')
    gi.write_macos(mac)
    gi.write_windows(glyph)
    # Linux도 판 없이 문서만 (Windows와 같게)
    gi.write_linux(gi.centre(Image.new('RGBA', (gi.MASTER, gi.MASTER), (0, 0, 0, 0)),
                             gi.fit(glyph, gi.MASTER)))
    mobile = gi.mobile_icon(glyph)
    gi.write_ios(mobile)
    gi.write_android(mobile, glyph)


if __name__ == '__main__':
    main()
