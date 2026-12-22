#!/usr/bin/env python3
"""Genera le icone dell'app clienti (Android, iOS, web) dal logo di Mister D.

Uso:  python3 scripts/gen-customer-icon.py
Sorgente: apps/customer/assets/brand/logo-misterd.png
Logo: «Mister D BigBurgers» (PNG trasparente, già ritagliato al contorno). Icona: tutto il
logo circolare centrato su fondo nero #111111 con margine di sicurezza (adaptive: zona 66%).
Genera anche assets/brand/logo-burger.png (solo l'hamburger) per la barra compatta. Idempotente: rieseguendolo si riscrivono gli stessi file.
"""
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "apps" / "customer"
LOGO = APP / "assets" / "brand" / "logo-misterd.png"
BG = (0x11, 0x11, 0x11, 255)

# Ritaglio (px del logo 1338x567): il riquadro con hamburger e «Mister D».
CROP = (530, 66, 810, 226)
# Frazione del lato occupata dal ritaglio: pieno (iOS/legacy) e zona sicura adattiva (66%).
FILL_FULL = 0.78
FILL_SAFE = 0.58


def compose(size, fill, transparent=False):
    src = Image.open(LOGO).convert("RGBA")
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0) if transparent else BG)
    w = int(size * fill)
    h = int(src.height * w / src.width)
    if h > size * fill:
        h = int(size * fill)
        w = int(src.width * h / src.height)
    img = src.resize((w, h), Image.LANCZOS)
    canvas.alpha_composite(img, ((size - w) // 2, (size - h) // 2))
    return canvas


def save(img, path, size, flatten=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    out = img.resize((size, size), Image.LANCZOS)
    if flatten:
        bg = Image.new("RGB", out.size, BG[:3])
        bg.paste(out, mask=out.split()[3])
        out = bg
    out.save(path)


def make_burger():
    """Solo l'hamburger giallo/arancio al centro del logo (barra compatta)."""
    src = Image.open(LOGO).convert("RGBA")
    w, h = src.size
    box = (int(w * 0.285), int(h * 0.282), int(w * 0.735), int(h * 0.592))
    src.crop(box).save(APP / "assets" / "brand" / "logo-burger.png", optimize=True)


def main():
    make_burger()
    master = compose(1024, FILL_FULL)
    save(master, APP / "assets" / "brand" / "icon-1024.png", 1024, flatten=True)

    # Android: icone legacy quadrate + adaptive (primo piano su fondo nero).
    res = APP / "android" / "app" / "src" / "main" / "res"
    for d, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        save(master, res / f"mipmap-{d}" / "ic_launcher.png", px, flatten=True)
    fg = compose(1024, FILL_SAFE, transparent=True)
    for d, px in {"mdpi": 108, "hdpi": 162, "xhdpi": 216, "xxhdpi": 324, "xxxhdpi": 432}.items():
        save(fg, res / f"mipmap-{d}" / "ic_launcher_foreground.png", px)
    any_dir = res / "mipmap-anydpi-v26"
    any_dir.mkdir(exist_ok=True)
    (any_dir / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/launch_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n'
    )

    # iOS: tutte le misure di AppIcon.appiconset (senza trasparenza).
    ios = APP / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
    for f in ios.glob("Icon-App-*.png"):
        name = f.stem.replace("Icon-App-", "")
        base, scale = name.split("@")
        side = float(base.split("x")[0])
        save(master, f, round(side * int(scale.rstrip("x"))), flatten=True)

    # Web / PWA.
    web = APP / "web"
    save(master, web / "favicon.png", 32, flatten=True)
    save(master, web / "icons" / "Icon-192.png", 192, flatten=True)
    save(master, web / "icons" / "Icon-512.png", 512, flatten=True)
    safe = compose(1024, FILL_SAFE)
    save(safe, web / "icons" / "Icon-maskable-192.png", 192, flatten=True)
    save(safe, web / "icons" / "Icon-maskable-512.png", 512, flatten=True)
    print("Icone generate.")


if __name__ == "__main__":
    main()
