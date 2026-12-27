#!/usr/bin/env python3
"""Kit de estilo reutilizable (fondos, tags, cards, LUT, música) — look del proyecto 2K."""
import argparse, sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter

STYLE = Path.home() / ".local/share/video-ai/style"
INTER = "/nix/store/35vk7p1yhsnndrjrh4p5nmzm0w45l2b0-inter-4.1/share/fonts/truetype/InterVariable.ttf"
MONO = "/nix/store/y6aqdih91hwvj24rpy4y4172xp8ba99x-jetbrains-mono-2.304/share/fonts/opentype/JetBrainsMono-Bold.otf"
COLORS = {
    "cyan": (0, 229, 255),
    "magenta": (255, 43, 214),
    "green": (255, 170, 70),  # placeholder overwritten below (RGB)
    "red": (255, 70, 100),
    "yellow": (255, 229, 82),
    "white": (245, 248, 255),
}
COLORS["green"] = (70, 255, 170)


def font(size, weight="Bold", mono=False):
    if mono:
        return ImageFont.truetype(MONO, size)
    f = ImageFont.truetype(INTER, size)
    try:
        f.set_variation_by_name(weight)
    except Exception:
        pass
    return f


def make_tag(text, out, accent="cyan", width=2560, height=1440, x=110, y=96, size=48):
    accent_rgb = COLORS.get(accent, COLORS["cyan"])
    im = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    f = font(size, "Bold")
    bbox = d.textbbox((0, 0), text, font=f)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    pad_x, pad_y = 46, 30
    bar = 12
    box = (x, y, x + pad_x * 2 + bar + tw, y + pad_y * 2 + th)
    shadow = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((box[0] + 6, box[1] + 10, box[2] + 6, box[3] + 10), radius=24, fill=(0, 0, 0, 130))
    im.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(14)))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle(box, radius=24, fill=(8, 12, 24, 205), outline=accent_rgb + (180,), width=3)
    d.rounded_rectangle((box[0] + 18, box[1] + pad_y, box[0] + 18 + bar, box[3] - pad_y), radius=6, fill=accent_rgb + (255,))
    tx = box[0] + 18 + bar + 26
    d.text((tx, box[1] + (box[3] - box[1] - th) / 2 - bbox[1]), text, font=f, fill=COLORS["white"] + (255,))
    Path(out).parent.mkdir(parents=True, exist_ok=True)
    im.save(out)
    print(f"tag: {out} ({width}x{height})")


def main():
    ap = argparse.ArgumentParser(description="Generador de tags con el estilo del canal")
    ap.add_argument("text")
    ap.add_argument("out")
    ap.add_argument("--accent", default="cyan", choices=list(COLORS))
    ap.add_argument("--width", type=int, default=2560)
    ap.add_argument("--height", type=int, default=1440)
    ap.add_argument("--x", type=int, default=110)
    ap.add_argument("--y", type=int, default=96)
    ap.add_argument("--size", type=int, default=48)
    a = ap.parse_args()
    make_tag(a.text, a.out, a.accent, a.width, a.height, a.x, a.y, a.size)


if __name__ == "__main__":
    main()
