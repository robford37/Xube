#!/usr/bin/env python3
"""Draws every icon in both asset catalogs. Needs Pillow.

    python3 Scripts/generate_icons.py
"""

import json
import shutil
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
TV_ASSETS = ROOT / "XTubeOpus/Assets.xcassets"
PHONE_ASSETS = ROOT / "XTubeOpusCompanion/Assets.xcassets"
INFO = {"author": "xcode", "version": 1}

NIGHT = (5, 5, 8)
DEEP = (13, 38, 58)
ICE = (127, 227, 255)
BLUE = (40, 150, 230)
WHITE = (255, 255, 255)

# Shapes are drawn this much larger than needed, then reduced, which is what smooths their edges.
SUPERSAMPLE = 3


# Drawing. Positions and sizes are fractions of the icon's height, measured from its center.


def gradient(size, top_left, bottom_right):
    """A diagonal gradient, interpolated from a tiny image."""
    middle = tuple((a + b) // 2 for a, b in zip(top_left, bottom_right))
    seed = Image.new("RGB", (2, 2))
    seed.putdata([top_left, middle, middle, bottom_right])
    return seed.resize(size, Image.Resampling.BICUBIC)


def glow(size, center, radius, strength):
    """A soft round light, as a mask."""
    width, height = size
    small = (max(width // 8, 1), max(height // 8, 1))
    mask = Image.new("L", small, 0)
    x, y, r = (value / 8 for value in (width / 2 + center[0] * height, height / 2 + center[1] * height, radius * height))
    ImageDraw.Draw(mask).ellipse((x - r, y - r, x + r, y + r), fill=int(255 * strength))
    return mask.filter(ImageFilter.GaussianBlur(r * 0.55)).resize(size, Image.Resampling.BICUBIC)


def shape_mask(size, draw_shape):
    large = Image.new("L", (size[0] * SUPERSAMPLE, size[1] * SUPERSAMPLE), 0)
    draw_shape(ImageDraw.Draw(large), large.size)
    return large.resize(size, Image.Resampling.LANCZOS)


def play_mask(size, scale):
    """A play triangle with rounded corners, optically centered."""

    def draw_shape(draw, large):
        unit = large[1] * scale
        x, y = large[0] / 2, large[1] / 2
        corner = unit * 0.085
        points = [(x - unit * 0.30, y - unit * 0.40), (x + unit * 0.42, y), (x - unit * 0.30, y + unit * 0.40)]
        draw.polygon(points, fill=255)
        draw.line(points + points[:2], fill=255, width=int(corner * 2), joint="curve")
        for px, py in points:
            draw.ellipse((px - corner, py - corner, px + corner, py + corner), fill=255)

    return shape_mask(size, draw_shape)


def ring_mask(size, radius, width):
    def draw_shape(draw, large):
        x, y, r = large[0] / 2, large[1] / 2, large[1] * radius
        draw.ellipse((x - r, y - r, x + r, y + r), outline=255, width=int(large[1] * width))

    return shape_mask(size, draw_shape)


def layer(size, color, mask):
    image = color if isinstance(color, Image.Image) else Image.new("RGB", size, color)
    image = image.convert("RGBA")
    image.putalpha(mask)
    return image


def back_layer(size):
    image = gradient(size, DEEP, NIGHT)
    image.paste(Image.new("RGB", size, BLUE), mask=glow(size, (-0.45, -0.5), 0.75, 0.42))
    image.paste(Image.new("RGB", size, NIGHT), mask=glow(size, (0.7, 0.6), 0.7, 0.8))
    return image


def middle_layer(size, scale=1.0):
    image = layer(size, ICE, glow(size, (0, 0), 0.26 * scale, 0.5))
    image.alpha_composite(layer(size, gradient(size, ICE, BLUE), ring_mask(size, 0.37 * scale, 0.022 * scale)))
    return image


def front_layer(size, scale=1.0):
    triangle = play_mask(size, 0.46 * scale)
    offset = max(int(size[1] * 0.018), 1)
    shadow = ImageChops.offset(triangle, 0, offset).filter(ImageFilter.GaussianBlur(offset * 1.4)).point(lambda value: value * 0.55)
    image = layer(size, NIGHT, shadow)
    image.alpha_composite(layer(size, gradient(size, WHITE, ICE), triangle))
    return image


def flattened(size, scale=1.0):
    image = back_layer(size).convert("RGBA")
    image.alpha_composite(middle_layer(size, scale))
    image.alpha_composite(front_layer(size, scale))
    return image.convert("RGB")


# Asset catalogs


def write_contents(folder, **contents):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps({**contents, "info": INFO}, indent=2) + "\n")


def write_tv_imageset(folder, draw, size, scales):
    images = []
    for scale in scales:
        name = f"{folder.stem.lower().replace(' ', '-')}@{scale}x.png"
        folder.mkdir(parents=True, exist_ok=True)
        draw((size[0] * scale, size[1] * scale)).save(folder / name, optimize=True)
        images.append({"filename": name, "idiom": "tv", "scale": f"{scale}x"})
    write_contents(folder, images=images)


def write_image_stack(folder, size, scales):
    layers = [("Front", front_layer), ("Middle", middle_layer), ("Back", back_layer)]
    for name, draw in layers:
        write_contents(folder / f"{name}.imagestacklayer")
        write_tv_imageset(folder / f"{name}.imagestacklayer/Content.imageset", draw, size, scales)
    write_contents(folder, layers=[{"filename": f"{name}.imagestacklayer"} for name, _ in layers])


def write_launch_color(catalog):
    components = {channel: f"0x{value:02X}" for channel, value in zip(("red", "green", "blue"), NIGHT)}
    color = {"color-space": "srgb", "components": {**components, "alpha": "1.000"}}
    write_contents(catalog / "LaunchBackground.colorset", colors=[{"color": color, "idiom": "universal"}])


def main():
    for catalog in (TV_ASSETS, PHONE_ASSETS):
        shutil.rmtree(catalog, ignore_errors=True)
        write_contents(catalog)
        write_launch_color(catalog)

    icon = TV_ASSETS / "AppIcon.brandassets"
    write_image_stack(icon / "App Icon.imagestack", (400, 240), (1, 2))
    write_image_stack(icon / "App Icon - App Store.imagestack", (1280, 768), (1,))
    write_tv_imageset(icon / "Top Shelf Image.imageset", lambda size: flattened(size, 0.8), (1920, 720), (1, 2))
    write_tv_imageset(icon / "Top Shelf Image Wide.imageset", lambda size: flattened(size, 0.8), (2320, 720), (1, 2))
    write_contents(icon, assets=[
        {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ])

    phone_icon = PHONE_ASSETS / "AppIcon.appiconset"
    write_contents(phone_icon, images=[{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}])
    flattened((1024, 1024), 0.95).save(phone_icon / "AppIcon.png", optimize=True)


if __name__ == "__main__":
    main()
