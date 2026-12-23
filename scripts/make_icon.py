#!/usr/bin/env python3
"""Draws the Messages Diet app icon and builds an .icns with iconutil."""
import math
import os
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
RESOURCES = os.path.join(ROOT, "Resources")
SIZE = 1024


def lerp(a, b, t):
    return a + (b - a) * t


def gradient_background():
    # Deep teal top-left to a brighter sea green bottom-right.
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    px = img.load()
    for y in range(SIZE):
        for x in range(SIZE):
            t = (x * 0.55 + y * 0.45) / SIZE
            r = int(lerp(8, 30, t))
            g = int(lerp(69, 164, t))
            b = int(lerp(67, 150, t))
            # A soft light in the top-left.
            dx = (x - 230) / 640.0
            dy = (y - 180) / 640.0
            glow = max(0.0, 1.0 - (dx * dx + dy * dy)) * 0.10
            r = min(255, int(r + 255 * glow))
            g = min(255, int(g + 255 * glow))
            b = min(255, int(b + 255 * glow))
            px[x, y] = (r, g, b, 255)
    return img


def rounded_mask():
    mask = Image.new("L", (SIZE, SIZE), 0)
    draw = ImageDraw.Draw(mask)
    inset = 96
    draw.rounded_rectangle(
        [inset, inset, SIZE - inset, SIZE - inset], radius=228, fill=255
    )
    return mask


def bubble_shadow():
    shadow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(shadow)
    draw.rounded_rectangle([248, 320, 800, 728], radius=118, fill=(0, 0, 0, 110))
    draw.polygon([(330, 700), (292, 812), (478, 712)], fill=(0, 0, 0, 110))
    return shadow.filter(ImageFilter.GaussianBlur(26))


def draw_icon():
    base = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    background = gradient_background()
    base.paste(background, (0, 0), rounded_mask())

    # A thin rim light, drawn by insetting a slightly translucent stroke.
    rim = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    rd.rounded_rectangle(
        [112, 112, SIZE - 112, SIZE - 112],
        radius=214,
        outline=(255, 255, 255, 42),
        width=10,
    )
    base = Image.alpha_composite(base, rim)

    shadow = bubble_shadow()
    base = Image.alpha_composite(base, shadow)

    bubble = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bubble)
    white = (247, 250, 249, 255)
    bd.rounded_rectangle([240, 300, 792, 716], radius=120, fill=white)
    bd.polygon([(330, 690), (290, 812), (486, 704)], fill=white)
    base = Image.alpha_composite(base, bubble)

    # Down arrow: less stuff, same message.
    arrow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ad = ImageDraw.Draw(arrow)
    ink = (11, 92, 87, 255)
    ad.rounded_rectangle([478, 378, 554, 566], radius=38, fill=ink)
    ad.polygon([(404, 532), (628, 532), (516, 662)], fill=ink)
    base = Image.alpha_composite(base, arrow)

    # Small accent dot, bottom-right of the bubble, to add a little colour.
    accent = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    ad2 = ImageDraw.Draw(accent)
    ad2.ellipse([648, 604, 708, 664], fill=(255, 205, 112, 255))
    base = Image.alpha_composite(base, accent)

    return base


def main():
    os.makedirs(RESOURCES, exist_ok=True)
    icon = draw_icon()
    icon.save(os.path.join(RESOURCES, "AppIcon-1024.png"))

    iconset = os.path.join(tempfile.mkdtemp(prefix="messagesdiet-iconset"), "AppIcon.iconset")
    os.makedirs(iconset)
    sizes = [16, 32, 128, 256, 512]
    for size in sizes:
        img = icon.resize((size, size), Image.LANCZOS)
        img.save(os.path.join(iconset, f"icon_{size}x{size}.png"))
        if size <= 512:
            double = icon.resize((size * 2, size * 2), Image.LANCZOS)
            double.save(os.path.join(iconset, f"icon_{size}x{size}@2x.png"))

    out = os.path.join(RESOURCES, "AppIcon.icns")
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", out], check=True)
    shutil.rmtree(os.path.dirname(iconset), ignore_errors=True)
    print("wrote", out)


if __name__ == "__main__":
    main()
