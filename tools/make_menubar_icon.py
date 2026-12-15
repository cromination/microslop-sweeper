# SPDX-License-Identifier: GPL-3.0-or-later
"""Draws the menu bar icon: a monochrome broom sweeping two tiles.

    pip3 install cairocffi
    python3 tools/make_menubar_icon.py

Writes Resources/MenuBarIcon.png (18x18) and MenuBarIcon@2x.png (36x36).
macOS uses it as a template image: only its shape (alpha) matters, and the
system colours it to suit light or dark menu bars.
"""
import math, os
import cairocffi as cairo

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def rounded_square(ctx, cx, cy, size, angle, radius):
    ctx.save()
    ctx.translate(cx, cy)
    ctx.rotate(math.radians(angle))
    h = size / 2
    ctx.new_sub_path()
    ctx.arc(h - radius, -h + radius, radius, -math.pi / 2, 0)
    ctx.arc(h - radius, h - radius, radius, 0, math.pi / 2)
    ctx.arc(-h + radius, h - radius, radius, math.pi / 2, math.pi)
    ctx.arc(-h + radius, -h + radius, radius, math.pi, 1.5 * math.pi)
    ctx.close_path()
    ctx.fill()
    ctx.restore()


def draw(px):
    s = px / 18.0                      # design on an 18pt grid
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, px, px)
    ctx = cairo.Context(surf)
    ctx.scale(s, s)
    ctx.set_source_rgba(0, 0, 0, 1)

    # Broom: handle from top-left down to the head at the bottom
    ctx.set_line_cap(cairo.LINE_CAP_ROUND)
    ctx.set_line_width(1.7)
    ctx.move_to(2.6, 2.4)
    ctx.line_to(8.6, 10.2)
    ctx.stroke()

    # Bristle head: a flared shape at the end of the handle, tilted with it
    ctx.save()
    ctx.translate(9.6, 11.6)
    ctx.rotate(math.radians(-37))
    ctx.move_to(-2.0, -1.6)
    ctx.line_to(2.0, -1.6)
    ctx.line_to(3.1, 3.6)
    ctx.curve_to(1.2, 4.4, -1.2, 4.4, -3.1, 3.6)
    ctx.close_path()
    ctx.fill()
    # bristle gaps (cut out of the head)
    ctx.set_operator(cairo.OPERATOR_CLEAR)
    ctx.set_line_width(0.55)
    for x in (-1.0, 0.0, 1.0):
        ctx.move_to(x * 0.9, 0.2)
        ctx.line_to(x * 1.6, 3.7)
        ctx.stroke()
    ctx.set_operator(cairo.OPERATOR_OVER)
    ctx.restore()

    # Two tumbling tiles, swept up and to the right
    rounded_square(ctx, 13.6, 4.4, 4.2, 18, 1.0)
    rounded_square(ctx, 15.4, 9.9, 3.0, -20, 0.75)
    return surf


if __name__ == '__main__':
    out = os.path.join(ROOT, 'Resources')
    draw(18).write_to_png(os.path.join(out, 'MenuBarIcon.png'))
    draw(36).write_to_png(os.path.join(out, 'MenuBarIcon@2x.png'))
    print('saved MenuBarIcon.png and MenuBarIcon@2x.png')
