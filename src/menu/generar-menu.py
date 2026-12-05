"""Draws the boot menu images of the PRS-T1 (600x800, 8-bit raw grey) and PNG previews.

Usage: python generar-menu.py <output dir> [es|en] [font dir]
Writes menu-android.gray and menu-koreader.gray (the default option has a thick frame) + *-preview.png.
Needs Pillow and the DejaVu fonts (DejaVuSans.ttf, DejaVuSans-Bold.ttf): on Linux /usr/share/fonts/truetype/dejavu.
The countdown bar inside BARRA is drawn by menu-arranque.c at run time; here only its frame is drawn.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

W, H = 600, 800
BARRA = (60, 700, 540, 724)          # x0, y0, x1, y1: must match menu-arranque.c

TEXT = {
    "es": {
        "question": "¿Qué sistema arranco?",
        "ko": "tecla de página ‹ (atrás)",
        "sony": "tecla de página › (adelante)",
        "nokey": "Sin pulsar nada: ",
        "foot": "Quitar la microSD = sistema original de la memoria interna",
    },
    "en": {
        "question": "Which system should I start?",
        "ko": "page key ‹ (back)",
        "sony": "page key › (forward)",
        "nokey": "If no key is pressed: ",
        "foot": "Remove the microSD = original system in internal memory",
    },
}

out = sys.argv[1]
lang = sys.argv[2] if len(sys.argv) > 2 else "es"
fonts = sys.argv[3] if len(sys.argv) > 3 else next(
    (d for d in (r"C:\Windows\Fonts", "/usr/share/fonts/truetype/dejavu")
     if os.path.exists(os.path.join(d, "DejaVuSans.ttf"))), ".")
t = TEXT[lang]


def fuente(nombre, tam):
    return ImageFont.truetype(os.path.join(fonts, nombre), tam)


os.makedirs(out, exist_ok=True)
for DEF in ("android", "koreader"):
    im = Image.new("L", (W, H), 255)
    d = ImageDraw.Draw(im)
    f_tit = fuente("DejaVuSans-Bold.ttf", 44)
    f_sub = fuente("DejaVuSans.ttf", 26)
    f_op = fuente("DejaVuSans-Bold.ttf", 34)
    f_txt = fuente("DejaVuSans.ttf", 22)

    def centrado(y, texto, f, color=0):
        w = d.textlength(texto, font=f)
        d.text(((W - w) / 2, y), texto, font=f, fill=color)

    centrado(70, "Sony PRS-T1", f_tit)
    centrado(135, t["question"], f_sub, 60)

    def opcion(y, flecha, titulo, detalle, defecto):
        d.rounded_rectangle((40, y, W - 40, y + 150), radius=18, outline=0, width=10 if defecto else 3)
        d.rounded_rectangle((70, y + 35, 150, y + 115), radius=10, fill=0)   # the physical key, with its arrow
        if flecha == "izq":
            d.polygon([(125, y + 50), (125, y + 100), (90, y + 75)], fill=255)
        else:
            d.polygon([(95, y + 50), (95, y + 100), (130, y + 75)], fill=255)
        d.text((180, y + 32), titulo, font=f_op, fill=0)
        d.text((180, y + 85), detalle, font=f_txt, fill=70)

    opcion(230, "izq", "KOReader", t["ko"], DEF == "koreader")
    opcion(430, "der", "Sony Reader", t["sony"], DEF == "android")

    centrado(640, t["nokey"] + ("KOReader" if DEF == "koreader" else "Sony Reader"), f_txt, 40)
    x0, y0, x1, y1 = BARRA
    d.rectangle((x0 - 3, y0 - 3, x1 + 3, y1 + 3), outline=0, width=2)
    centrado(745, t["foot"], fuente("DejaVuSans.ttf", 16), 90)

    open(os.path.join(out, f"menu-{DEF}.gray"), "wb").write(im.tobytes())
    im.save(os.path.join(out, f"menu-{DEF}-preview.png"))
    print("ok", lang, DEF, len(im.tobytes()))
