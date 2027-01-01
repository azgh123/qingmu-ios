"""Generate the 1024x1024 Qingmu (轻幕) app icon."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

S = 1024
SCALE = 2
W = S * SCALE
OUT = Path(__file__).resolve().parent.parent / "Qingmu" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon-1024.png"


def s(v: float) -> int:
    return int(round(v * SCALE))


def gradient(size: int, top: tuple, bottom: tuple, diagonal: bool = False) -> Image.Image:
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        for x in range(size):
            t = ((x + y) / (2 * (size - 1))) if diagonal else (y / max(size - 1, 1))
            px[x, y] = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return img


def main() -> None:
    # 1. Background: lime brand gradient
    img = gradient(W, (214, 255, 138), (134, 214, 72), diagonal=True)

    # 2. Soft highlight glow top-left
    glow = Image.new("RGB", (W, W), (0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([s(-120), s(-160), s(520), s(480)], fill=(60, 70, 30))
    glow = glow.filter(ImageFilter.GaussianBlur(s(120)))
    from PIL import ImageChops
    img = ImageChops.add(img, glow)

    draw = ImageDraw.Draw(img)
    ink = (24, 32, 13)

    # 3. Monitor body (dark ink)
    draw.rounded_rectangle([s(196), s(232), s(828), s(716)], radius=s(78), fill=ink)
    # 4. Screen inset (lime, lighter)
    screen = [s(238), s(274), s(786), s(674)]
    screen_img = gradient(W, (236, 255, 196), (168, 232, 104), diagonal=True)
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(screen, radius=s(44), fill=255)
    img.paste(screen_img, (0, 0), mask)

    # 5. Play triangle (ink)
    draw = ImageDraw.Draw(img)
    draw.polygon([(s(462), s(392)), (s(462), s(560)), (s(608), s(476))], fill=ink)

    # 6. Stand
    draw.rounded_rectangle([s(468), s(716), s(556), s(770)], radius=s(10), fill=ink)
    draw.rounded_rectangle([s(378), s(766), s(646), s(804)], radius=s(19), fill=ink)

    final = img.resize((S, S), Image.LANCZOS).convert("RGB")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    final.save(OUT, "PNG", optimize=True)
    print(f"wrote {OUT} ({OUT.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
