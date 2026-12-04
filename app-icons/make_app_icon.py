#!/usr/bin/env python3
"""DuckBuddy macOS app icon: Ducky hero on a sky-blue → turquoise gradient,
in Apple's squircle. Also writes the iconset PNGs (iconutil runs on the Mac)."""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageChops

HERE = os.path.dirname(os.path.abspath(__file__))
HERO = os.path.join(HERE, "..", "..", "render3d", "ducky", "hero-transparent.png")
OUT = HERE
APP = os.path.join(HERE, "..")
S = 1024
B0, BS = 100, 824
SS = 4

def squircle_mask(size=BS, n=5.0):
    big = size * SS
    m = Image.new("L", (big, big), 0)
    px = m.load()
    r = big / 2
    for y in range(big):
        yy = abs((y + 0.5 - r) / r)
        if yy >= 1:
            continue
        xx = (1 - yy ** n) ** (1 / n)
        x0 = int(round(r - xx * r))
        x1 = int(round(r + xx * r))
        for x in range(x0, x1):
            px[x, y] = 255
    return m.resize((size, size), Image.Resampling.LANCZOS)

MASK = squircle_mask()

def vgrad(w, h, top, bot):
    g = Image.new("RGBA", (w, h))
    d = ImageDraw.Draw(g)
    for y in range(h):
        t = y / (h - 1)
        # slight ease so the top stays airy
        t = t ** 1.05
        col = tuple(int(top[k] + (bot[k] - top[k]) * t) for k in range(3)) + (255,)
        d.line([(0, y), (w, y)], fill=col)
    return g

def compose(body, shadow_alpha=0.28):
    icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sh = Image.new("L", (S, S), 0)
    sh.paste(MASK, (B0, B0 + 14))
    sh = sh.filter(ImageFilter.GaussianBlur(18)).point(lambda v: int(v * shadow_alpha))
    icon.paste((0, 0, 0, 255), mask=sh)
    body_m = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    body_m.paste(body, (B0, B0), body)
    # apply squircle
    alpha = body_m.getchannel("A")
    mask_full = Image.new("L", (S, S), 0)
    mask_full.paste(MASK, (B0, B0))
    body_m.putalpha(ImageChops.multiply(alpha, mask_full))
    icon.alpha_composite(body_m)
    # subtle inner rim
    rim = Image.new("L", (S, S), 0)
    pad = Image.new("L", (BS - 8, BS - 8), 255)
    # ring = mask - eroded
    eroded = Image.new("L", (S, S), 0)
    em = MASK.filter(ImageFilter.MinFilter(7))
    eroded.paste(em, (B0, B0))
    ring = ImageChops.subtract(mask_full, eroded).point(lambda v: int(v * 0.22))
    rim_col = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    rim_col.putalpha(ring)
    icon.alpha_composite(rim_col)
    return icon

def main():
    hero = Image.open(HERO).convert("RGBA")
    # crop tight around the duck, keep a little air
    a = hero.getchannel("A")
    bbox = a.point(lambda v: 255 if v > 8 else 0).getbbox()
    duck = hero.crop(bbox)
    # artwork inside the 824 squircle
    art = vgrad(BS, BS, (126, 210, 235), (32, 186, 186))  # sky blue → turquoise
    # soft floor glow under the duck
    glow = Image.new("L", (BS, BS), 0)
    gd = ImageDraw.Draw(glow)
    cx, cy = BS // 2, int(BS * 0.78)
    gd.ellipse((cx - 230, cy - 50, cx + 230, cy + 70), fill=255)
    glow = glow.filter(ImageFilter.GaussianBlur(28)).point(lambda v: int(v * 0.18))
    shade = Image.new("RGBA", (BS, BS), (10, 60, 70, 0))
    shade.putalpha(glow)
    art.alpha_composite(shade)
    # scale duck to fill ~78% of the body, sitting slightly low
    target_h = int(BS * 0.78)
    scale = target_h / duck.height
    dw, dh = int(duck.width * scale), int(duck.height * scale)
    duck = duck.resize((dw, dh), Image.Resampling.LANCZOS)
    x = (BS - dw) // 2
    y = int(BS * 0.96) - dh  # sit near the bottom with a little padding
    art.alpha_composite(duck, (x, y))
    icon = compose(art)
    icon_path = os.path.join(OUT, "icon.png")
    icon.save(icon_path)
    # also a 1024 master used to build the iconset
    master = os.path.join(OUT, "icon-1024.png")
    icon.save(master)
    print("wrote", icon_path)

    # iconset PNG sizes for iconutil
    # 16@1x, 16@2x(32), 32@1x, 32@2x(64), 128, 128@2x(256), 256, 256@2x(512), 512, 512@2x(1024)
    iconset = os.path.join(APP, "AppIcon.iconset")
    os.makedirs(iconset, exist_ok=True)
    specs = [
        ("icon_16x16.png", 16),
        ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32),
        ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128),
        ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256),
        ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512),
        ("icon_512x512@2x.png", 1024),
    ]
    for name, size in specs:
        im = icon.resize((size, size), Image.Resampling.LANCZOS)
        im.save(os.path.join(iconset, name))
    print("iconset", iconset, "files", len(os.listdir(iconset)))
    # preview
    prev = icon.resize((256, 256), Image.Resampling.LANCZOS)
    prev.save(os.path.join(OUT, "preview-256.png"))

if __name__ == "__main__":
    main()
