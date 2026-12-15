# SPDX-License-Identifier: GPL-3.0-or-later
"""MicroslopSweeper app icon: a broom sweeping away tumbling, dripping tiles.

Regenerates Resources/AppIcon.iconset (needs Python 3 and Pillow):
    pip3 install pillow
    python3 tools/make_icon.py
Then rebuild the app with ./build.sh.
"""
from PIL import Image, ImageDraw, ImageFilter
import math, os, sys

SS = 2048            # draw large, downsample for smooth edges
INSET = 200          # macOS icon grid: artwork ~80% of canvas


def squircle(size, inset, n=5):
    m = Image.new('L', (size, size), 0)
    r = (size - 2 * inset) / 2; c = size / 2; pts = []
    for i in range(1440):
        t = 2 * math.pi * i / 1440; ct, st = math.cos(t), math.sin(t)
        pts.append((c + r * abs(ct) ** (2 / n) * (1 if ct >= 0 else -1),
                    c + r * abs(st) ** (2 / n) * (1 if st >= 0 else -1)))
    ImageDraw.Draw(m).polygon(pts, fill=255)
    return m


def vgrad(size, top, bot):
    g = Image.new('RGB', (1, size))
    for y in range(size):
        t = y / (size - 1)
        g.putpixel((0, y), tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)))
    return g.resize((size, size))


def shadow(layer, offset, blur, alpha):
    a = layer.split()[3].point(lambda v: v * alpha // 255)
    sh = Image.new('RGBA', layer.size, (20, 14, 10, 0)); sh.putalpha(a)
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    out = Image.new('RGBA', layer.size, (0, 0, 0, 0)); out.paste(sh, offset, sh)
    return out


def tile(size, color, angle, drip=None):
    """Rounded square, optionally with a drip running off its bottom edge."""
    pad = size
    L = Image.new('RGBA', (size * 3, size * 3), (0, 0, 0, 0)); d = ImageDraw.Draw(L)
    x0, y0 = pad, pad; r = size * 0.16
    d.rounded_rectangle((x0, y0, x0 + size, y0 + size), radius=r, fill=color)
    # soft top highlight
    hl = Image.new('RGBA', L.size, (0, 0, 0, 0))
    ImageDraw.Draw(hl).rounded_rectangle((x0, y0, x0 + size, y0 + size * 0.45), radius=r, fill=(255, 255, 255, 34))
    if drip:
        for (fx, length, width) in drip:   # fx = position along bottom (0..1)
            cx = x0 + size * fx; w = size * width; top = y0 + size - r * 1.2
            end = y0 + size + size * length
            # tapered run that widens into a round drop
            d.polygon([(cx - w * 0.55, top), (cx + w * 0.55, top), (cx + w * 0.38, end), (cx - w * 0.38, end)], fill=color)
            d.ellipse((cx - w * 0.62, end - w * 0.62, cx + w * 0.62, end + w * 0.62), fill=color)
    L = Image.alpha_composite(L, Image.composite(hl, Image.new('RGBA', L.size, (0, 0, 0, 0)), L.split()[3]))
    return L.rotate(angle, resample=Image.BICUBIC, expand=False)


def broom(scale):
    """Broom drawn upright, head at the bottom; rotated later."""
    W, H = int(700 * scale), int(1500 * scale)
    L = Image.new('RGBA', (W, H), (0, 0, 0, 0)); d = ImageDraw.Draw(L); s = scale
    cx = W / 2
    # handle
    hw = 70 * s
    d.rounded_rectangle((cx - hw / 2, 40 * s, cx + hw / 2, 900 * s), radius=hw / 2, fill=(248, 244, 238, 255))
    d.rounded_rectangle((cx - hw / 2 + 8 * s, 60 * s, cx - hw / 2 + 18 * s, 880 * s), radius=5 * s, fill=(255, 255, 255, 120))
    # ferrule (band joining handle and head)
    d.rounded_rectangle((cx - 120 * s, 860 * s, cx + 120 * s, 960 * s), radius=26 * s, fill=(222, 214, 202, 255))
    # bristle head: flared shape
    top_w, bot_w, top_y, bot_y = 230 * s, 330 * s, 930 * s, 1360 * s
    head = [(cx - top_w / 2, top_y), (cx + top_w / 2, top_y), (cx + bot_w / 2, bot_y), (cx - bot_w / 2, bot_y)]
    d.polygon(head, fill=(240, 196, 92, 255))
    # rounded bottom edge
    d.ellipse((cx - bot_w / 2, bot_y - 40 * s, cx + bot_w / 2, bot_y + 40 * s), fill=(240, 196, 92, 255))
    # bristle grooves
    for k in range(-3, 4):
        x_top = cx + k * (top_w / 8); x_bot = cx + k * (bot_w / 8)
        d.line((x_top, top_y + 40 * s, x_bot, bot_y + 10 * s), fill=(205, 150, 52, 255), width=int(9 * s))
    return L


def build():
    S = SS
    icon = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    mask = squircle(S, INSET)
    # drop shadow for the squircle
    base = Image.new('RGBA', (S, S), (0, 0, 0, 0)); base.paste((0, 0, 0, 255), (0, 0), mask)
    icon = Image.alpha_composite(icon, shadow(base, (0, 24), 36, 90))
    bg = vgrad(S, (104, 98, 93), (60, 56, 53)).convert('RGBA'); bg.putalpha(mask)
    icon = Image.alpha_composite(icon, bg)

    art = Image.new('RGBA', (S, S), (0, 0, 0, 0))

    # tumbling tiles (scattered, tilted; not a grid)
    tiles = [
        # size, colour, angle, centre, drips
        (290, (236, 104, 74, 255), 16, (1330, 720), [(0.3, 0.16, 0.24), (0.74, 0.09, 0.17)]),
        (225, (126, 196, 74, 255), -22, (1590, 1000), [(0.55, 0.2, 0.26)]),
        (240, (64, 170, 238, 255), 30, (1330, 1150), [(0.42, 0.13, 0.22)]),
        (165, (245, 186, 52, 255), -12, (1560, 470), None),
    ]
    for size, col, ang, (cx, cy), drip in tiles:
        t = tile(size, col, ang, drip)
        pos = (int(cx - t.width / 2), int(cy - t.height / 2))
        lay = Image.new('RGBA', (S, S), (0, 0, 0, 0)); lay.paste(t, pos, t)
        art = Image.alpha_composite(art, shadow(lay, (0, 18), 22, 110))
        art = Image.alpha_composite(art, lay)

    # little slop splats on the floor
    d = ImageDraw.Draw(art)
    for (x, y, r, col) in [(1180, 1560, 34, (236, 104, 74, 230)), (1420, 1500, 24, (64, 170, 238, 230)),
                           (1640, 1330, 20, (126, 196, 74, 230))]:
        d.ellipse((x - r * 1.5, y - r * 0.7, x + r * 1.5, y + r * 0.7), fill=col)

    # motion streaks
    for (x0, y0, x1, y1, w) in [(1060, 560, 1160, 600, 16), (1020, 900, 1110, 930, 14), (1760, 760, 1840, 720, 14)]:
        d.line((x0, y0, x1, y1), fill=(255, 255, 255, 120), width=w)
        d.ellipse((x0 - w / 2, y0 - w / 2, x0 + w / 2, y0 + w / 2), fill=(255, 255, 255, 120))
        d.ellipse((x1 - w / 2, y1 - w / 2, x1 + w / 2, y1 + w / 2), fill=(255, 255, 255, 120))

    # broom, tilted so the head sweeps toward the tiles
    b = broom(1.0).rotate(38, resample=Image.BICUBIC, expand=True)
    blay = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    blay.paste(b, (int(170), int(420)), b)
    art = Image.alpha_composite(art, shadow(blay, (0, 22), 26, 120))
    art = Image.alpha_composite(art, blay)

    # keep artwork inside the squircle
    clipped = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    clipped.paste(art, (0, 0), Image.composite(art.split()[3], Image.new('L', (S, S), 0), mask))
    icon = Image.alpha_composite(icon, clipped)

    # subtle inner edge
    edge = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(edge).bitmap((0, 0), mask.filter(ImageFilter.FIND_EDGES), fill=(255, 255, 255, 40))
    icon = Image.alpha_composite(icon, edge)
    return icon.resize((1024, 1024), Image.LANCZOS)


def uninstall_variant(icon):
    """The app icon with a red 'remove' badge, for the uninstaller."""
    S = 1024
    out = icon.copy()
    cx, cy, r = 770, 770, 175
    lay = Image.new('RGBA', (S, S), (0, 0, 0, 0)); d = ImageDraw.Draw(lay)
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 255, 255, 255))           # white ring
    ri = r - 20
    d.ellipse((cx - ri, cy - ri, cx + ri, cy + ri), fill=(224, 49, 49, 255))         # red disc
    bw, bh = ri * 1.05, ri * 0.28
    d.rounded_rectangle((cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2), radius=bh / 2, fill=(255, 255, 255, 255))
    out = Image.alpha_composite(out, shadow(lay, (0, 10), 14, 110))
    return Image.alpha_composite(out, lay)


def save_iconset(icon, d):
    os.makedirs(d, exist_ok=True)
    for base in (16, 32, 128, 256, 512):
        for sc in (1, 2):
            icon.resize((base * sc,) * 2, Image.LANCZOS).save(
                f"{d}/icon_{base}x{base}{'@2x' if sc == 2 else ''}.png")


if __name__ == '__main__':
    icon = build()
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(root, 'Resources', 'AppIcon-1024.png')
    icon.save(out)
    d = sys.argv[2] if len(sys.argv) > 2 else os.path.join(root, 'Resources', 'AppIcon.iconset')
    save_iconset(icon, d)
    save_iconset(uninstall_variant(icon), os.path.join(os.path.dirname(d), 'UninstallIcon.iconset'))
    print('saved', out)
