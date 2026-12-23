#!/usr/bin/env python3
"""Makes the Finder background art for the Messages Diet DMG.

A plain light window, SF Pro text, and one quiet arrow pointing at the only
visible item in the DMG: Install Messages Diet.command.
"""
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
RESOURCES = os.path.join(ROOT, "Resources")

W, H = 690, 436
SCALE = 2

INK = (29, 29, 31, 255)
SECONDARY = (110, 110, 115, 255)
BLUE = (0, 113, 227, 255)


def font(size, weight="Regular"):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", int(size * SCALE))
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def make_background():
    w, h = W * SCALE, H * SCALE

    # Apple's light system grey with a very slight top-to-bottom shade.
    yy = np.linspace(0, 1, h, dtype=np.float32)[:, None]
    top = np.array([249, 249, 251], dtype=np.float32)
    bottom = np.array([238, 238, 242], dtype=np.float32)
    rows = top[None, :] * (1 - yy) + bottom[None, :] * yy
    pixels = np.repeat(rows[:, None, :], w, axis=1).astype("uint8")
    img = Image.fromarray(pixels, "RGB").convert("RGBA")
    draw = ImageDraw.Draw(img)

    def P(x, y):
        return int(x * SCALE), int(y * SCALE)

    draw.text(P(W / 2, 56), "Messages Diet", font=font(27, "Semibold"), fill=INK, anchor="mm")
    draw.text(P(W / 2, 86), "Double-click to install", font=font(16.5, "Regular"), fill=SECONDARY, anchor="mm")

    # One slim, slightly curved arrow down to the installer.
    start = (345, 108)
    end = (345, 190)
    points = []
    for i in range(41):
        t = i / 40
        # a bow to the right of ~7 px in the middle
        x = start[0] + math.sin(math.pi * t) * 7
        y = start[1] + (end[1] - start[1]) * t
        points.append(P(x, y))
    draw.line(points, fill=BLUE, width=int(2.6 * SCALE), joint="curve")
    # arrowhead (pointing down, leaning the tiny bit the curve ends with)
    tip = P(end[0], end[1] + 5)
    left = P(end[0] - 7, end[1] - 8)
    right = P(end[0] + 7, end[1] - 8)
    draw.polygon([tip, left, right], fill=BLUE)

    draw.text(P(W / 2, 405), "Installs to Applications  ·  no password", font=font(12.5, "Medium"), fill=SECONDARY, anchor="mm")

    return img


def main():
    os.makedirs(RESOURCES, exist_ok=True)
    img = make_background()
    img.resize((W, H), Image.LANCZOS).save(os.path.join(RESOURCES, "DMG-Background.png"))
    img.save(os.path.join(RESOURCES, "DMG-Background@2x.png"))
    print(f"wrote DMG-Background.png ({W}x{H}) and DMG-Background@2x.png ({W*2}x{H*2})")


if __name__ == "__main__":
    main()
