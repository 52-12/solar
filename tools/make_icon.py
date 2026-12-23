#!/usr/bin/env python3
"""Generate the Solar tweak icon: a rounded-square yellow-to-white gradient
with a white sun glyph. Outputs PreferenceLoader icons (29/58/87 px),
a 512 px package-manager icon, and a 1024 px master for the repo.

Run from anywhere:  python tools/make_icon.py
"""
from pathlib import Path
import math
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
PREFS = ROOT / "prefs"
RES = PREFS / "Resources"
ART = PREFS / "artwork"

# Gradient stops: golden yellow -> sunny yellow -> white.
STOPS = [
    (0.00, (255, 179, 0)),
    (0.50, (255, 214, 64)),
    (1.00, (255, 255, 255)),
]

SUN_CENTER = (0.5, 0.495)
SUN_DISC_R = 0.150
SUN_RAY_INNER = 0.228
SUN_RAY_OUTER = 0.362
SUN_RAY_WIDTH = 0.074
SUN_RAY_COUNT = 8
CORNER_RADIUS = 0.2237  # iOS-like rounded square


def lerp_color(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def stop_color(t):
    t = max(0.0, min(1.0, t))
    for i in range(len(STOPS) - 1):
        t0, c0 = STOPS[i]
        t1, c1 = STOPS[i + 1]
        if t <= t1:
            return lerp_color(c0, c1, (t - t0) / (t1 - t0) if t1 > t0 else 0.0)
    return STOPS[-1][1]


def make_gradient(w, h):
    # Cache at 1024 and resize for speed; diagonal top-left -> bottom-right.
    base_w = 1024
    base = Image.new("RGB", (base_w, base_w))
    px = base.load()
    denom = 2.0 * (base_w - 1)
    for y in range(base_w):
        for x in range(base_w):
            px[x, y] = stop_color((x + y) / denom)
    return base.resize((w, h), Image.Resampling.BICUBIC)


def draw_sun_layer(w, color):
    layer = Image.new("RGBA", (w, w), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    cx, cy = SUN_CENTER[0] * w, SUN_CENTER[1] * w
    disc = SUN_DISC_R * w
    d.ellipse([cx - disc, cy - disc, cx + disc, cy + disc], fill=color)

    half = (SUN_RAY_WIDTH * w) / 2.0
    r0 = SUN_RAY_INNER * w
    r1 = SUN_RAY_OUTER * w
    for i in range(SUN_RAY_COUNT):
        ang = math.radians(i * (360.0 / SUN_RAY_COUNT))
        ux, uy = math.cos(ang), math.sin(ang)
        x0, y0 = cx + ux * r0, cy + uy * r0
        x1, y1 = cx + ux * r1, cy + uy * r1
        d.line([x0, y0, x1, y1], fill=color, width=round(half * 2))
        d.ellipse([x0 - half, y0 - half, x0 + half, y0 + half], fill=color)
        d.ellipse([x1 - half, y1 - half, x1 + half, y1 + half], fill=color)
    return layer


def render(size):
    ss = 8 if size <= 180 else 2
    w = size * ss
    grad = make_gradient(w, w).convert("RGBA")

    # Rounded-square alpha mask.
    mask = Image.new("L", (w, w), 0)
    md = ImageDraw.Draw(mask)
    md.rounded_rectangle([0, 0, w - 1, w - 1], radius=CORNER_RADIUS * w, fill=255)
    icon = Image.new("RGBA", (w, w), (0, 0, 0, 0))
    icon.paste(grad, (0, 0), mask)

    # Soft warm shadow under the sun so white reads against pale yellow.
    shadow = Image.new("RGBA", (w, w), (0, 0, 0, 0))
    shadow_src = draw_sun_layer(w, (150, 84, 0, 84))
    shadow = Image.alpha_composite(shadow, shadow_src)
    shadow = shadow.filter(ImageFilter.GaussianBlur(0.022 * w))
    shadow = shadow.transform((w, w), Image.Transform.AFFINE,
                              (1, 0, 0, 0, 1, -0.014 * w))
    # Clip shadow to the rounded square.
    shadow_clip = Image.new("RGBA", (w, w), (0, 0, 0, 0))
    shadow_clip.paste(shadow, (0, 0), mask)
    icon = Image.alpha_composite(icon, shadow_clip)

    # White sun glyph.
    sun = draw_sun_layer(w, (255, 255, 255, 255))
    icon = Image.alpha_composite(icon, sun)

    # Clip everything to the rounded square once more.
    out = Image.new("RGBA", (w, w), (0, 0, 0, 0))
    out.paste(icon, (0, 0), mask)
    return out.resize((size, size), Image.Resampling.LANCZOS)


def main():
    RES.mkdir(parents=True, exist_ok=True)
    ART.mkdir(parents=True, exist_ok=True)
    outputs = {
        RES / "icon.png": 29,
        RES / "icon@2x.png": 58,
        RES / "icon@3x.png": 87,
        RES / "icon-120.png": 120,
        RES / "package-icon.png": 512,
        ART / "solar-icon-1024.png": 1024,
    }
    for path, size in outputs.items():
        render(size).save(path, "PNG")
        print(f"wrote {path} ({size}x{size})")


if __name__ == "__main__":
    main()
