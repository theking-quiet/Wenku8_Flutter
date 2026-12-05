#!/usr/bin/env python3
"""Generate placeholder art for assets/report/.

The upstream public snapshot never shipped the original report
illustrations (character/scene WebP art used by reading report cards,
keepsakes and moments). These placeholders are plain vertical gradients
built from each theme's own background/accent colors in
lib/reading_export_theme.dart, so the report UI keeps its designed
color scheme until the original art is available.

Replace any file here with the original illustration of the same name
when it becomes available; no code change is needed.
Requires Pillow.
"""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]

# name -> (background, accent, portrait?)
PLACEHOLDERS = {
    "char_cover": ("#f4f3ef", "#2a8178", True),
    "char_night_desk": ("#0e1116", "#d9b66f", True),
    "char_papercut": ("#272727", "#dad5c7", True),
    "char_pv_open": ("#0b0c0e", "#b99a6b", True),
    "char_pv_train": ("#eff1e9", "#b96f44", True),
    "char_season_spring": ("#f2efe8", "#7b8d62", True),
    "char_season_summer": ("#f2efe8", "#5d8a7a", True),
    "char_season_autumn": ("#f2efe8", "#a5763f", True),
    "char_season_winter": ("#f2efe8", "#6b7f8c", True),
    "scene_mist_harbor": ("#141e26", "#8db9b0", False),
    "scene_mist_harbor_portrait": ("#141e26", "#8db9b0", True),
    "scene_mountain_dawn": ("#f5f0e6", "#9d704d", False),
    "scene_mountain_dawn_portrait": ("#f5f0e6", "#9d704d", True),
}


def _hex(color: str) -> tuple[int, int, int]:
    color = color.lstrip("#")
    return tuple(int(color[i : i + 2], 16) for i in (0, 2, 4))


def _gradient(size: tuple[int, int], top: str, bottom: str) -> Image.Image:
    width, height = size
    top_rgb = _hex(top)
    bottom_rgb = _hex(bottom)
    image = Image.new("RGB", size)
    pixels = image.load()
    for y in range(height):
        ratio = y / max(height - 1, 1)
        # Ease toward the accent tint in the lower half.
        eased = ratio * ratio * (3 - 2 * ratio)
        row = tuple(
            round(top_rgb[i] + (bottom_rgb[i] - top_rgb[i]) * eased * 0.55)
            for i in range(3)
        )
        for x in range(width):
            pixels[x, y] = row
    return image


def main() -> None:
    folder = ROOT / "assets/report"
    folder.mkdir(exist_ok=True)
    for name, (background, accent, portrait) in PLACEHOLDERS.items():
        size = (1024, 1536) if portrait else (1536, 1024)
        target = folder / f"{name}.webp"
        _gradient(size, background, accent).save(target, "WEBP", quality=90)
        with Image.open(target) as check:
            assert check.size == size, (name, check.size)
        print(f"{name}: {target.stat().st_size} bytes; {size[0]}x{size[1]}")


if __name__ == "__main__":
    main()
