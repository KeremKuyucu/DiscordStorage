"""Uygulama logosunu çizer: sohbet balonu biçiminde bulut ve yükleme oku.

    python tool/build_logo.py     # -> assets/logo.png, assets/logo.ico,
                                  #    windows/runner/resources/app_icon.ico,
                                  #    android/.../mipmap-xxxhdpi/ic_launcher_*.png,
                                  #    .github/installer/*.bmp

Gereken: Pillow.
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
SIZE = 2048  # çizim boyutu; çıktılar bundan küçültülür
TOP, BOTTOM = (0x6F, 0x7B, 0xFF), (0x40, 0x4C, 0xE0)
ICON_SIZES = (16, 20, 24, 32, 40, 48, 64, 128, 256)


def px(*values):
    """0-1 arasındaki ölçüleri piksele çevirir."""
    return [v * SIZE for v in values]


def circle(draw, x, y, r, fill):
    draw.ellipse(px(x - r, y - r, x + r, y + r), fill=fill)


def line(draw, points, width, fill):
    """Uçları yuvarlak çizgi."""
    draw.line(px(*(v for point in points for v in point)), fill=fill, width=round(width * SIZE))
    for x, y in points:
        circle(draw, x, y, width / 2, fill)


def symbol(arrow):
    mask = Image.new("L", (SIZE, SIZE), 0)
    draw = ImageDraw.Draw(mask)
    circle(draw, 0.295, 0.515, 0.155, 255)
    circle(draw, 0.505, 0.400, 0.213, 255)
    circle(draw, 0.700, 0.527, 0.143, 255)
    draw.rectangle(px(0.295, 0.44, 0.700, 0.67), fill=255)
    draw.polygon(px(0.255, 0.60, 0.255, 0.855, 0.485, 0.66), fill=255)
    # Bulutun girintilerini ve kuyruğun ucunu yuvarlatır.
    mask = mask.filter(ImageFilter.GaussianBlur(0.014 * SIZE)).point(lambda v: 255 if v > 127 else 0)
    if arrow:
        draw = ImageDraw.Draw(mask)
        line(draw, [(0.505, 0.365), (0.505, 0.585)], 0.070, 0)
        line(draw, [(0.400, 0.450), (0.505, 0.345), (0.610, 0.450)], 0.070, 0)
    return mask


def background(size):
    colors = [Image.new("RGB", (size, size), color) for color in (BOTTOM, TOP)]
    return Image.composite(*colors, Image.linear_gradient("L").resize((size, size)))


def logo(arrow=True):
    image = background(SIZE)
    image.paste((255, 255, 255), mask=symbol(arrow))
    corners = Image.new("L", (SIZE, SIZE), 0)
    ImageDraw.Draw(corners).rounded_rectangle(
        [0, 0, SIZE - 1, SIZE - 1], radius=0.235 * SIZE, fill=255)
    image.putalpha(corners)
    return image


def installer(full):
    """Windows kurulum penceresinin resimleri; ölçüler Inno Setup'ın %250 ve %200 boyutları."""
    folder = ROOT / ".github/installer"
    folder.mkdir(exist_ok=True)
    small = Image.new("RGB", (138, 140), "white")
    icon = full.resize((130, 130), Image.LANCZOS)
    small.paste(icon, (4, 5), icon)
    small.save(folder / "logo.bmp")
    banner = background(628).resize((328, 628))
    mark = symbol(True).resize((300, 300), Image.LANCZOS)
    banner.paste((255, 255, 255), (14, 150), mark)
    banner.save(folder / "banner.bmp")


def main():
    full, simple = logo(), logo(arrow=False)
    full.resize((512, 512), Image.LANCZOS).save(ROOT / "assets/logo.png", optimize=True)
    # Ok, çok küçük simgede lekeye dönüşür.
    icons = [(full if s >= 32 else simple).resize((s, s), Image.LANCZOS) for s in ICON_SIZES]
    for path in ("assets/logo.ico", "windows/runner/resources/app_icon.ico"):
        icons[-1].save(ROOT / path, sizes=[icon.size for icon in icons], append_images=icons[:-1])
    # Android simgenin dış üçte birini kendi biçimine göre kırpar; sembol ortada kalır.
    android = ROOT / "android/app/src/main/res/mipmap-xxxhdpi"
    background(SIZE).resize((432, 432), Image.LANCZOS).save(android / "ic_launcher_background.png", optimize=True)
    mask = Image.new("L", (432, 432), 0)
    mask.paste(symbol(True).resize((288, 288), Image.LANCZOS), (72, 72))
    foreground = Image.new("RGBA", (432, 432), (255, 255, 255, 0))
    foreground.putalpha(mask)
    foreground.save(android / "ic_launcher_foreground.png", optimize=True)
    installer(full)
    print("hazır: assets/logo.png, assets/logo.ico, windows/runner/resources/app_icon.ico")


if __name__ == "__main__":
    main()
