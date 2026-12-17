"""Reproduce the Windows and Flutter resources from the two company originals."""

import argparse
import io
import struct
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageOps


SIZES = (16, 24, 32, 48, 64, 128, 256)
RESAMPLE = Image.Resampling.LANCZOS
NAVY = (9, 31, 64)
TEAL = (1, 120, 155)


def white_ink(source: Image.Image) -> Image.Image:
    luminance = ImageOps.grayscale(source)
    alpha = luminance.point(lambda value: max(0, min(255, round((value - 118) * 255 / 115))))
    return ImageChops.multiply(alpha, source.getchannel("A"))


def wordmark(source: Image.Image, color: tuple[int, int, int]) -> Image.Image:
    output = Image.new("RGBA", source.size, color + (255,))
    output.putalpha(white_ink(source))
    return output


def circle_mask(size: int, margin: float = 0.026) -> Image.Image:
    scale = 4
    extent = size * scale
    border = round(extent * margin)
    image = Image.new("L", (extent, extent))
    ImageDraw.Draw(image).ellipse((border, border, extent - border - 1, extent - border - 1), fill=255)
    return image.resize((size, size), RESAMPLE)


def gradient(size: int) -> Image.Image:
    values = []
    for y in range(size):
        for x in range(size):
            ratio = max(0.0, min(1.0, ((x + y) / (size - 1) - 0.33) / 1.33))
            values.append(tuple(round(a + (b - a) * ratio) for a, b in zip(NAVY, TEAL)) + (255,))
    image = Image.new("RGBA", (size, size))
    image.putdata(values)
    return image


def compact_icon(size: int, artwork: Image.Image, fraction: float) -> Image.Image:
    extent = size * 4
    image = gradient(extent)
    width = round(extent * fraction)
    height = round(artwork.height * width / artwork.width)
    ink = artwork.resize((width, height), RESAMPLE)
    image.alpha_composite(ink, ((extent - width) // 2, (extent - height) // 2))
    image.putalpha(circle_mask(extent))
    return image.resize((size, size), RESAMPLE)


def write_ico(path: Path, images: dict[int, Image.Image]) -> None:
    entries = []
    payloads = []
    offset = 6 + 16 * len(images)
    for size, image in images.items():
        stream = io.BytesIO()
        image.save(stream, format="PNG", optimize=True)
        payload = stream.getvalue()
        dimension = size % 256
        entries.append(struct.pack("<BBBBHHII", dimension, dimension, 0, 0, 1, 32, len(payload), offset))
        payloads.append(payload)
        offset += len(payload)
    path.write_bytes(struct.pack("<HHH", 0, 1, len(images)) + b"".join(entries + payloads))


def android_icons(out: Path, logo: Image.Image, monochrome: Image.Image, monogram: Image.Image) -> None:
    for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                          ("xxhdpi", 144), ("xxxhdpi", 192)):
        folder = out / f"mipmap-{density}"
        folder.mkdir(parents=True, exist_ok=True)
        legacy = logo.resize((size, size), RESAMPLE)
        for name in ("ic_launcher", "ic_launcher_round"):
            legacy.save(folder / f"{name}.png", optimize=True)
        status_size = size // 2
        status = Image.new("RGBA", (status_size, status_size))
        mark = monogram.copy()
        mark.thumbnail((status_size * 3 // 4, status_size * 3 // 4), RESAMPLE)
        status.alpha_composite(mark, ((status_size - mark.width) // 2, (status_size - mark.height) // 2))
        status.save(folder / "ic_stat_logo.png", optimize=True)
        extent = size * 108 // 48
        safe_area = size * 64 // 48
        for name, artwork in (("ic_launcher_foreground", logo),
                              ("ic_launcher_monochrome", monochrome)):
            layer = Image.new("RGBA", (extent, extent))
            mark = artwork.copy()
            mark.thumbnail((safe_area, safe_area), RESAMPLE)
            layer.alpha_composite(mark, ((extent - mark.width) // 2, (extent - mark.height) // 2))
            layer.save(folder / f"{name}.png", optimize=True)


def generate(original: Path, out: Path) -> None:
    out.mkdir(parents=True, exist_ok=True)
    horizontal = Image.open(original / "LOGO_ORIZZONTALE.webp").convert("RGBA")
    circular = Image.open(original / "smart_rebit-20240920-0001.webp").convert("RGBA")
    if horizontal.size != (2047, 934) or circular.size != (428, 428):
        raise ValueError("Unexpected original dimensions. Verify the approved logo crops.")

    white = wordmark(horizontal, (255, 255, 255))
    white.save(out / "logo_dark.png", optimize=True)
    wordmark(horizontal, NAVY).save(out / "logo_light.png", optimize=True)
    monogram = white.crop((219, 208, 532, 677))
    compact_word = wordmark(circular.crop((48, 165, 376, 269)), (255, 255, 255))
    circular.putalpha(circle_mask(circular.width))
    android_icons(out / "android", circular, compact_word, monogram)

    images = {}
    for size in SIZES:
        if size <= 24:
            image = compact_icon(size, monogram, 0.43)
        elif size <= 64:
            image = compact_icon(size, compact_word, 0.78)
        else:
            image = circular.resize((size, size), RESAMPLE)
        image.save(out / f"SmartREBIT-{size}.png", optimize=True)
        images[size] = image
    write_ico(out / "SmartREBIT.ico", images)
    for name, dimensions in (("banner", (493, 58)), ("dialog", (493, 312))):
        image = Image.new("RGB", dimensions, NAVY)
        mark = white.copy()
        mark.thumbnail((152, 50) if name == "banner" else (145, 75), RESAMPLE)
        x = dimensions[0] - mark.width - 14 if name == "banner" else 10
        y = (dimensions[1] - mark.height) // 2 if name == "banner" else 62
        image.paste(mark, (x, y), mark)
        image.save(out / f"{name}.bmp")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--original", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    arguments = parser.parse_args()
    generate(arguments.original, arguments.out)
