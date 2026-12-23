#!/usr/bin/env python3
"""make_art.py — the launcher's own Steam library artwork and icon, drawn from scratch (no game art, no characters):
a dusk sky, hills, a sword standing in them and a small fairy light.  Writes steam_{grid,portrait,hero,logo}.png and
icon.png beside itself.  Needs Pillow; the title font is the repo's Comic Relief (OFL, core/fonts).

  python3 launcher/gui/assets/make_art.py
"""
import math
import os
import random

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
FONT = os.path.join(HERE, "..", "..", "..", "core", "fonts", "ComicRelief-Bold.ttf")
SS = 2  # drawn at twice the size, then reduced
SKY = [(0.0, (16, 14, 44)), (0.42, (50, 34, 92)), (0.68, (132, 62, 112)), (0.84, (232, 120, 88)), (1.0, (255, 190, 112))]
GOLD_TOP, GOLD_BOT = (255, 240, 196), (232, 170, 78)


def mix(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def gradient(w, h, stops):
    col = Image.new("RGBA", (1, h))
    for y in range(h):
        t = y / max(1, h - 1)
        for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
            if t0 <= t <= t1:
                col.putpixel((0, y), mix(c0, c1, (t - t0) / (t1 - t0)) + (255,))
                break
    return col.resize((w, h))


def glow(img, x, y, r, colour, strength=1.0):
    pad = int(r * 2.2)
    layer = Image.new("RGBA", (pad * 2, pad * 2), colour + (0,))
    a = Image.new("L", layer.size, 0)
    ImageDraw.Draw(a).ellipse([pad - r, pad - r, pad + r, pad + r], fill=int(255 * strength))
    layer.putalpha(a.filter(ImageFilter.GaussianBlur(r * 0.55)))
    img.alpha_composite(layer, (int(x) - pad, int(y) - pad))


def sparkle(d, x, y, r, alpha):
    k = r * 0.22
    d.polygon([(x, y - r), (x + k, y - k), (x + r, y), (x + k, y + k), (x, y + r), (x - k, y + k), (x - r, y), (x - k, y - k)],
              fill=(255, 250, 232, alpha))


def sky(w, h, seed):
    img = gradient(w, h, SKY)
    rng = random.Random(seed)
    stars = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(stars)
    unit = min(w, h) / 600
    for _ in range(int(w * h / (9000 * unit * unit))):
        x, y = rng.uniform(0, w), rng.uniform(0, h * 0.6) ** 1.0
        r = rng.choice([1.0, 1.0, 1.4, 2.0]) * unit
        d.ellipse([x - r, y - r, x + r, y + r], fill=(255, 244, 232, int(rng.uniform(60, 210) * (1 - y / (h * 0.7)))))
    for _ in range(5):
        sparkle(d, rng.uniform(0, w), rng.uniform(0, h * 0.35), rng.uniform(6, 11) * unit, 180)
    img.alpha_composite(stars)
    return img


def hills(img, base, seed):
    """Three ridges; `base` = the front ridge's height as a fraction of the picture."""
    w, h = img.size
    rng = random.Random(seed)
    for i, (lift, colour) in enumerate([(0.11, (104, 52, 104)), (0.055, (62, 34, 82)), (0.0, (26, 18, 48))]):
        phase = [rng.uniform(0, 6.28) for _ in range(3)]
        pts = []
        for s in range(121):
            u = s / 120
            y = base - lift + 0.035 * math.sin(u * 5.1 + phase[0]) + 0.018 * math.sin(u * 11.7 + phase[1]) + 0.006 * math.sin(u * 29 + phase[2])
            pts.append((u * w, y * h))
        ImageDraw.Draw(img).polygon(pts + [(w, h), (0, h)], fill=colour + (255,))


def sword(size):
    """A sword, point down, on its own transparent layer (`size` = its length)."""
    L = size
    W = int(L * 0.42)
    img = Image.new("RGBA", (W, L), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    cx = W / 2
    hw = L * 0.043  # half the blade's width
    top, tip = L * 0.27, L * 0.995
    # blade: two facets
    d.polygon([(cx - hw, top), (cx, top), (cx, tip), (cx - hw * 0.82, tip - L * 0.09)], fill=(236, 240, 255, 255))
    d.polygon([(cx, top), (cx + hw, top), (cx + hw * 0.82, tip - L * 0.09), (cx, tip)], fill=(164, 172, 214, 255))
    d.line([(cx, top + L * 0.02), (cx, tip - L * 0.14)], fill=(120, 128, 180, 255), width=max(1, int(L * 0.006)))
    # crossguard: swept down at the ends
    g = L * 0.19
    guard = [(cx - g, top + L * 0.012), (cx - g * 0.72, top - L * 0.036), (cx - hw, top - L * 0.026), (cx, top - L * 0.044),
             (cx + hw, top - L * 0.026), (cx + g * 0.72, top - L * 0.036), (cx + g, top + L * 0.012), (cx + g * 0.62, top + L * 0.004),
             (cx + hw * 1.3, top + L * 0.014), (cx, top + L * 0.04), (cx - hw * 1.3, top + L * 0.014), (cx - g * 0.62, top + L * 0.004)]
    d.polygon(guard, fill=GOLD_BOT + (255,))
    d.line(guard[:7], fill=GOLD_TOP + (255,), width=max(1, int(L * 0.008)), joint="curve")
    gem = L * 0.021
    d.ellipse([cx - gem, top - gem, cx + gem, top + gem], fill=(96, 208, 222, 255))
    d.ellipse([cx - gem * 0.45, top - gem * 0.65, cx, top - gem * 0.15], fill=(236, 255, 255, 255))
    # grip and pommel
    gw = L * 0.022
    d.rounded_rectangle([cx - gw, L * 0.075, cx + gw, top - L * 0.036], radius=gw * 0.6, fill=(112, 52, 62, 255))
    for k in range(5):
        y = L * 0.095 + k * L * 0.027
        d.line([(cx - gw, y + L * 0.012), (cx + gw, y - L * 0.004)], fill=(188, 104, 90, 255), width=max(1, int(L * 0.007)))
    p = L * 0.034
    d.ellipse([cx - p, L * 0.02, cx + p, L * 0.02 + 2 * p], fill=GOLD_BOT + (255,))
    d.ellipse([cx - p * 0.55, L * 0.028, cx + p * 0.1, L * 0.028 + p * 0.7], fill=GOLD_TOP + (255,))
    return img


def standing_sword(img, x, ground, length, angle):
    """The sword stuck in the ground at (x, ground), leaning by `angle` degrees."""
    s = sword(int(length))
    sunk = int(length * 0.13)
    s = s.crop((0, 0, s.width, s.height - sunk))
    # rotate about the point where it meets the ground
    canvas = Image.new("RGBA", (s.height * 2, s.height * 2), (0, 0, 0, 0))
    canvas.alpha_composite(s, (s.height - s.width // 2, 0))
    canvas = canvas.rotate(angle, resample=Image.BICUBIC, center=(s.height, s.height))
    glow(img, x, ground - length * 0.62, length * 0.22, (255, 214, 170), 0.35)
    img.alpha_composite(canvas, (int(x) - s.height, int(ground) - s.height))


def fairy(img, x, y, r, trail):
    """A small light with two pairs of thin wings and a trail of sparks; `trail` = the direction it came from."""
    tx, ty = trail
    d = ImageDraw.Draw(img)
    for i in range(1, 26):
        u = i / 25
        px = x + tx * r * 13 * u
        py = y + ty * r * 13 * u + math.sin(u * 7.5) * r * 1.6 * u
        glow(img, px, py, max(2, r * 0.34 * (1 - u)), (150, 232, 255), 0.9 * (1 - u))
        if i % 6 == 2:
            layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
            sparkle(ImageDraw.Draw(layer), px + r * 0.5, py - r * 0.4, r * 0.55 * (1 - u * 0.6), int(230 * (1 - u)))
            img.alpha_composite(layer)
    glow(img, x, y, r * 2.6, (120, 214, 255), 0.55)
    wings = Image.new("RGBA", img.size, (0, 0, 0, 0))
    w = ImageDraw.Draw(wings)
    for side in (-1, 1):
        for ang, ln, wd in ((38, 3.4, 1.05), (-24, 2.3, 0.75)):
            a = math.radians(ang)
            dx, dy = math.cos(a) * side, -math.sin(a)
            nx, ny = -dy, dx
            pts = [(x, y)]
            for k in range(1, 16):
                u = k / 16
                off = math.sin(u * math.pi) * wd * r * 0.62
                pts.append((x + dx * ln * r * u + nx * off, y + dy * ln * r * u + ny * off))
            pts.append((x + dx * ln * r, y + dy * ln * r))
            for k in range(15, 0, -1):
                u = k / 16
                off = -math.sin(u * math.pi) * wd * r * 0.62
                pts.append((x + dx * ln * r * u + nx * off, y + dy * ln * r * u + ny * off))
            w.polygon(pts, fill=(206, 244, 255, 120), outline=(232, 252, 255, 210))
    img.alpha_composite(wings)
    glow(img, x, y, r * 1.05, (190, 244, 255), 1.0)
    d.ellipse([x - r * 0.52, y - r * 0.52, x + r * 0.52, y + r * 0.52], fill=(255, 255, 255, 255))


def title(lines, sizes, gap=0.12):
    """The lines, centred, gold with a dark edge and a soft shadow, on a transparent layer cropped to them."""
    fonts = [ImageFont.truetype(FONT, s) for s in sizes]
    edge = max(2, sizes[0] // 14)
    boxes = [f.getbbox(t, stroke_width=edge) for t, f in zip(lines, fonts)]
    pad = edge * 5
    w = max(b[2] - b[0] for b in boxes) + pad * 2
    h = sum(b[3] - b[1] for b in boxes) + int(sizes[0] * gap) * (len(lines) - 1) + pad * 2
    face = Image.new("L", (w, h), 0)
    body = Image.new("L", (w, h), 0)
    y = pad
    for t, f, b in zip(lines, fonts, boxes):
        at = ((w - (b[2] - b[0])) // 2 - b[0], y - b[1])
        ImageDraw.Draw(face).text(at, t, font=f, fill=255)
        ImageDraw.Draw(body).text(at, t, font=f, fill=255, stroke_width=edge, stroke_fill=255)
        y += b[3] - b[1] + int(sizes[0] * gap)
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    shadow = Image.new("RGBA", (w, h), (10, 6, 24, 0))
    shadow.putalpha(body.filter(ImageFilter.GaussianBlur(edge * 1.6)).point(lambda v: v * 3 // 4))
    out.alpha_composite(shadow, (0, edge))
    dark = Image.new("RGBA", (w, h), (44, 22, 56, 255))
    dark.putalpha(body)
    out.alpha_composite(dark)
    gold = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    y = pad
    for b in boxes:
        lh = b[3] - b[1]
        gold.paste(gradient(w, lh, [(0.0, GOLD_TOP), (1.0, GOLD_BOT)]), (0, y))
        y += lh + int(sizes[0] * gap)
    gold.putalpha(face)
    out.alpha_composite(gold)
    return out


def save(img, name, size):
    img.resize(size, Image.LANCZOS).save(os.path.join(HERE, name), optimize=True)


def place(img, layer, cx, cy):
    img.alpha_composite(layer, (int(cx - layer.width / 2), int(cy - layer.height / 2)))


def grid():
    w, h = 920 * SS, 430 * SS
    img = sky(w, h, 1)
    hills(img, 0.86, 3)
    standing_sword(img, w * 0.18, h * 0.90, h * 0.82, -8)
    fairy(img, w * 0.29, h * 0.24, h * 0.034, (-0.55, 0.62))
    place(img, title(["Chantelise", "Mods"], [118 * SS, 84 * SS]), w * 0.62, h * 0.42)
    save(img.convert("RGB"), "steam_grid.png", (920, 430))


def portrait():
    w, h = 600 * SS, 900 * SS
    img = sky(w, h, 2)
    hills(img, 0.85, 5)
    standing_sword(img, w * 0.48, h * 0.89, h * 0.58, -7)
    fairy(img, w * 0.73, h * 0.46, h * 0.019, (0.62, -0.34))
    place(img, title(["Chantelise", "Mods"], [106 * SS, 82 * SS]), w * 0.5, h * 0.17)
    save(img.convert("RGB"), "steam_portrait.png", (600, 900))


def hero():
    # Steam lays the logo over the left of the hero: the picture keeps to the right
    w, h = 1920 * SS, 620 * SS
    img = sky(w, h, 4)
    hills(img, 0.86, 8)
    standing_sword(img, w * 0.73, h * 0.90, h * 0.80, -9)
    fairy(img, w * 0.64, h * 0.30, h * 0.028, (-0.62, 0.42))
    save(img.convert("RGB"), "steam_hero.png", (1920, 620))


def logo():
    t = title(["Chantelise", "Mods"], [150 * SS, 108 * SS])
    w, h = t.width + 80 * SS, t.height
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    img.alpha_composite(t, (80 * SS, 0))
    fairy(img, t.width * 0.22 + 80 * SS, h * 0.72, 16 * SS, (-0.4, -0.06))
    img = img.crop(img.getbbox())
    save(img, "steam_logo.png", (img.width // SS, img.height // SS))


def icon():
    n = 256 * SS * 2
    img = gradient(n, n, SKY)
    hills(img, 0.88, 11)
    standing_sword(img, n * 0.44, n * 0.98, n * 1.0, -20)
    fairy(img, n * 0.77, n * 0.56, n * 0.05, (0.3, 0.35))
    mask = Image.new("L", (n, n), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, n - 1, n - 1], radius=n * 0.2, fill=255)
    img.putalpha(mask)
    save(img, "icon.png", (256, 256))


if __name__ == "__main__":
    for make in (grid, portrait, hero, logo, icon):
        make()
    print("wrote the art to", HERE)
