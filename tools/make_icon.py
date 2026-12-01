"""Draws the WhisperDeck icon: docs/icon.png (400 px, for addon sites) and
WhisperDeck/Media/icon.tga (64 px, for the game's addon list).

    python tools/make_icon.py
"""
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
S = 1024

img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
d.rounded_rectangle((40, 40, S - 40, S - 40), 190, fill=(22, 27, 38, 255))
d.rounded_rectangle((40, 40, S - 40, S - 40), 190, outline=(201, 160, 74, 255), width=22)
gold, light, blue = (232, 190, 92, 255), (255, 226, 150, 255), (120, 200, 255, 255)
cx = S // 2
d.rounded_rectangle((cx - 120, 220, cx + 120, 600), 120, fill=gold)           # capsule
d.rounded_rectangle((cx - 80, 260, cx - 30, 520), 25, fill=light)             # shine
for y in (330, 390, 450):                                                       # grille
    d.line((cx - 10, y, cx + 90, y), fill=(150, 112, 40, 255), width=14)
d.arc((cx - 200, 380, cx + 200, 700), 0, 180, fill=gold, width=40)            # cradle
d.rectangle((cx - 20, 700, cx + 20, 790), fill=gold)                            # stem
d.rounded_rectangle((cx - 130, 780, cx + 130, 820), 20, fill=gold)            # base
for r, width in ((300, 30), (380, 26)):                                         # sound
    d.arc((cx - r, 410 - r, cx + r, 410 + r), -40, 40, fill=blue, width=width)
    d.arc((cx - r, 410 - r, cx + r, 410 + r), 140, 220, fill=blue, width=width)

img.resize((400, 400), Image.LANCZOS).save(ROOT / "docs" / "icon.png")
(ROOT / "WhisperDeck" / "Media").mkdir(exist_ok=True)
img.resize((64, 64), Image.LANCZOS).save(ROOT / "WhisperDeck" / "Media" / "icon.tga")
print("wrote docs/icon.png and WhisperDeck/Media/icon.tga")
