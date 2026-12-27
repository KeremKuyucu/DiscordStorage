"""DiscordStorage tanıtım görsellerini üretir.

    python tool/store/build_images.py site           # web sitesi için 1920x1080 resim
                                                     # -> build/store/site.jpg
    python tool/store/build_images.py screenshots    # README görselini yenile
                                                     # -> assets/app_screenshot.png
    --lang tr         arayüz dili (varsayılan: en)
    --no-capture      ekranları yeniden çekme

Akış: capture_test.dart uygulamanın gerçek ekranlarını çeker, bu betik onları
Windows penceresi içine yerleştirir. Gerekenler: Windows (Segoe UI), Chrome veya
Edge, Pillow, Flutter; ilk kullanımdan önce `flutter pub get`.
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, ImageChops

ROOT = Path(__file__).resolve().parents[2]
STORE = ROOT / "build/store"
LOGO = ROOT / "assets/logo.png"
# capture_test.dart'taki pencere boyutu ve Windows başlık çubuğu
SHOT_W, SHOT_H, BAR = 900, 600, 32


def capture(lang):
    flutter = shutil.which("flutter")
    if not flutter:
        sys.exit("flutter bulunamadı (PATH).")
    r = subprocess.run([flutter, "test", "--no-pub", "tool/store/capture_test.dart", f"--dart-define=LANGS={lang}"],
                       cwd=ROOT, capture_output=True, text=True, encoding="utf8", errors="replace")
    if r.returncode:
        print(r.stdout[-3000:], r.stderr[-1000:])
        sys.exit("Ekranlar çekilemedi.")


def uri(p):
    return Path(p).resolve().as_uri()


def window(lang, name, x, y, w, rot=0, dark=True):
    """Windows 11 penceresi içinde ekran. x, y: sol üst; w: dış genişlik."""
    s = w / SHOT_W
    bar, ink = ("#202020", "#fff") if dark else ("#F3F3F3", "#1b1b1b")
    buttons = "".join(
        f'<svg style="right:{r * s}px;top:{11 * s}px;width:{10 * s}px;height:{10 * s}px" viewBox="0 0 10 10">'
        f'<path d="{d}" fill="none" stroke="{ink}"/></svg>'
        for r, d in ((18, "M0 0L10 10M10 0L0 10"), (64, "M.5 .5H9.5V9.5H.5Z"), (110, "M0 5.5H10")))
    return (
        f'<div class="window" style="left:{x}px;top:{y}px;width:{w}px;height:{(SHOT_H + BAR) * s}px;'
        f'border-radius:{8 * s}px;background:{bar};transform:rotate({rot}deg)">'
        f'<img src="{uri(LOGO)}" style="left:{10 * s}px;top:{8 * s}px;width:{16 * s}px">'
        f'<span style="left:{34 * s}px;top:0;line-height:{BAR * s}px;font-size:{12 * s}px;color:{ink}">'
        f"discordstorage</span>{buttons}"
        f'<img src="{uri(STORE / "shots" / lang / (name + ".png"))}" '
        f'style="left:0;top:{BAR * s}px;width:{w}px"></div>')


def logo(x, y, w):
    """assets/logo.png içindeki simge; yazısı kesilir, koyu zemini saydamlaşır."""
    im = Image.open(LOGO).convert("RGB")
    bg = im.getpixel((300, 300))
    im = im.crop((490, 610, 1520, 1160))
    lift = [ImageChops.subtract(c, Image.new("L", im.size, v)) for c, v in zip(im.split(), bg)]
    alpha = ImageChops.lighter(ImageChops.lighter(*lift[:2]), lift[2])
    im.putalpha(alpha.point(lambda v: max(0, min(255, (v - 8) * 4))))
    out = STORE / "logo.png"
    im.save(out)
    return f'<img src="{uri(out)}" style="left:{x}px;top:{y}px;width:{w}px">'


def site(lang):
    """Yatay tanıtım resmi. Site kenarları kırptığı için içerik x=230-1690 arasındadır."""
    return (
        '<div style="inset:0;background:radial-gradient(circle at 25% 42%,#3B45D6,#1B2270 45%,#080E24 85%)"></div>'
        + logo(240, 345, 480)
        + '<h1 style="left:180px;top:650px;width:600px">DiscordStorage</h1>'
        + window(lang, "settings", 800, 130, 620, -6)
        + window(lang, "folder_light", 1080, 120, 590, 6, dark=False)
        + window(lang, "menu", 825, 375, 860))


STYLE = """
@font-face{font-family:B;src:url(%s)}
*{margin:0;box-sizing:border-box}
html,body{overflow:hidden}
body{position:relative;font-family:'Segoe UI'}
body *{position:absolute}
h1{font:74px/1 B;letter-spacing:-.03em;text-align:center;color:#fff}
.window{overflow:hidden;box-shadow:0 0 0 1.5px rgba(150,160,255,.35),0 40px 90px rgba(0,0,0,.5)}
"""


def browser():
    for c in (os.environ.get("CHROME"), shutil.which("chrome"),
              r"C:\Program Files\Google\Chrome\Application\chrome.exe",
              r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"):
        if c and Path(c).exists():
            return c
    sys.exit("Chrome veya Edge bulunamadı; CHROME ortam değişkeniyle yolunu verin.")


def render(body, w, h):
    font = Path(shutil.which("flutter")).resolve().parent / "cache/artifacts/material_fonts/roboto-black.ttf"
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
        page, out = Path(tmp) / "page.html", Path(tmp) / "out.png"
        page.write_text(f'<!doctype html><meta charset="utf8"><style>{STYLE % uri(font)}</style>'
                        f'<body style="width:{w}px;height:{h}px">{body}', "utf8")
        subprocess.run([browser(), "--headless=new", "--hide-scrollbars", "--allow-file-access-from-files",
                        "--force-device-scale-factor=1", f"--window-size={w},{h}",
                        "--default-background-color=00000000", "--virtual-time-budget=8000",
                        f"--user-data-dir={tmp}/profile", f"--screenshot={out}", page.as_uri()],
                       check=True, capture_output=True, timeout=120)
        with Image.open(out) as im:
            assert im.size == (w, h), im.size
            return im.copy()


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("target", choices=["site", "screenshots"])
    a.add_argument("--lang", default="en", choices=["en", "tr"])
    a.add_argument("--no-capture", action="store_true")
    o = a.parse_args()
    if not o.no_capture:
        capture(o.lang)
    if o.target == "site":
        out = STORE / "site.jpg"
        render(site(o.lang), 1920, 1080).convert("RGB").save(out, quality=88, optimize=True, progressive=True)
    else:
        out = ROOT / "assets/app_screenshot.png"
        w = 1260
        render(window(o.lang, "files", 0, 0, w), w, round((SHOT_H + BAR) * w / SHOT_W)).save(out, optimize=True)
    print("hazır:", out)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf8")
    main()
