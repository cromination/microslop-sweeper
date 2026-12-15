# SPDX-License-Identifier: GPL-3.0-or-later
"""Draws the disk image window background (needs Python 3 and Pillow).

    python3 tools/make_dmg_background.py

Writes Resources/dmg-background.png (660x440) and dmg-background@2x.png. The
icon positions here must match the Finder layout in build.sh:
    app         (165, 165)
    Applications (495, 165)
    uninstaller (330, 345)
"""
from PIL import Image, ImageDraw, ImageFont
import os, math

W, H = 660, 440
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

FONT_DIRS = ['/usr/share/fonts/opentype/inter', '/Library/Fonts', os.path.expanduser('~/Library/Fonts'),
             '/System/Library/Fonts/Supplemental']


def font(names, size):
    for d in FONT_DIRS:
        for n in names:
            p = os.path.join(d, n)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    for n in ('/System/Library/Fonts/SFNS.ttf', '/System/Library/Fonts/Helvetica.ttc'):
        if os.path.exists(n):
            return ImageFont.truetype(n, size)
    return ImageFont.load_default()


def draw(scale):
    s = scale
    img = Image.new('RGB', (W * s, H * s), (247, 244, 240))
    d = ImageDraw.Draw(img)

    # soft vertical wash
    for y in range(H * s):
        t = y / (H * s)
        c = tuple(int(a + (b - a) * t) for a, b in zip((250, 248, 245), (238, 234, 229)))
        d.line((0, y, W * s, y), fill=c)

    # title
    title = font(['Inter-SemiBold.otf', 'Inter-SemiBold.ttf'], 19 * s)
    sub = font(['Inter-Regular.otf', 'Inter-Regular.ttf'], 12 * s)
    t = 'Drag MicroslopSweeper into Applications'
    w = d.textlength(t, font=title)
    d.text(((W * s - w) / 2, 40 * s), t, font=title, fill=(67, 62, 58))
    t2 = 'Then open it to finish installing. Updating? Just open the new version from here.'
    w2 = d.textlength(t2, font=sub)
    d.text(((W * s - w2) / 2, 68 * s), t2, font=sub, fill=(128, 121, 115))

    # arrow from app (165,165) to Applications (495,165)
    col = (176, 168, 160)
    x0, x1, y = 250 * s, 405 * s, 160 * s
    pts = []
    for i in range(61):
        tt = i / 60
        pts.append((x0 + (x1 - x0) * tt, y - math.sin(math.pi * tt) * 16 * s))
    # dashed
    for i in range(0, 60, 4):
        d.line(pts[i:i + 3], fill=col, width=int(4 * s), joint='curve')
    # arrow head
    ax, ay = pts[-1]
    d.polygon([(ax + 8 * s, ay + 1 * s), (ax - 10 * s, ay - 10 * s), (ax - 8 * s, ay + 11 * s)], fill=col)

    # divider and uninstall caption
    d.line((70 * s, 262 * s, (W - 70) * s, 262 * s), fill=(222, 216, 209), width=max(1, s))
    cap = font(['Inter-Medium.otf', 'Inter-Medium.ttf'], 11.5 * s)
    t3 = 'Want to remove it later? Open the uninstaller below.'
    w3 = d.textlength(t3, font=cap)
    d.text(((W * s - w3) / 2, 274 * s), t3, font=cap, fill=(140, 133, 126))
    return img


if __name__ == '__main__':
    out = os.path.join(ROOT, 'Resources')
    draw(1).save(os.path.join(out, 'dmg-background.png'))
    draw(2).save(os.path.join(out, 'dmg-background@2x.png'))
    print('saved dmg-background.png and dmg-background@2x.png')
