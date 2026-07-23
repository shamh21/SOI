#!/usr/bin/env python3
from pathlib import Path

from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]
ICON_PATH = ROOT / "static" / "icons" / "icon-512.png"
OUTPUT_DIR = ROOT / "static" / "splash"

PORTRAIT_SIZES = [
    (750, 1334),
    (828, 1792),
    (1080, 2340),
    (1125, 2436),
    (1170, 2532),
    (1179, 2556),
    (1242, 2688),
    (1284, 2778),
    (1290, 2796),
]

BACKGROUND = (7, 8, 9, 255)
TILE_FILL = (18, 20, 23, 255)
TILE_OUTLINE = (60, 66, 72, 160)


def resize_icon(icon: Image.Image, size: int) -> Image.Image:
    return icon.resize((size, size), Image.Resampling.LANCZOS)


def splash(width: int, height: int, icon: Image.Image) -> Image.Image:
    canvas = Image.new("RGBA", (width, height), BACKGROUND)
    draw = ImageDraw.Draw(canvas)

    icon_size = min(max(int(min(width, height) * 0.23), 160), 292)
    tile_size = int(icon_size * 1.34)
    x = (width - tile_size) // 2
    y = (height - tile_size) // 2 - int(height * 0.018)
    radius = max(36, int(tile_size * 0.22))

    draw.rounded_rectangle(
        (x, y, x + tile_size, y + tile_size),
        radius=radius,
        fill=TILE_FILL,
        outline=TILE_OUTLINE,
        width=max(2, width // 390),
    )

    resized = resize_icon(icon, icon_size)
    canvas.alpha_composite(resized, (x + (tile_size - icon_size) // 2, y + (tile_size - icon_size) // 2))
    return canvas.convert("RGB")


def main() -> None:
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    icon = Image.open(ICON_PATH).convert("RGBA")
    all_sizes = PORTRAIT_SIZES + [(height, width) for width, height in PORTRAIT_SIZES]
    for width, height in all_sizes:
        splash(width, height, icon).save(OUTPUT_DIR / f"apple-splash-{width}x{height}.png", optimize=True)


if __name__ == "__main__":
    main()
