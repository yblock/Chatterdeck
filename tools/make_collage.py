"""Builds docs/screenshots.png, the README collage, from full-screen Deck
screenshots of `/chatter demo` views in docs/raw/ (1280x800; not committed, since
they show the player's character and quest log). Each is cropped to the panel
and the mic button.

    1-choose.png   /chatter demo           4-review.png   /chatter demo review
    2-whisper.png  /chatter demo whisper   5-command.png  /chatter demo command
    3-listen.png   /chatter demo listen

    python tools/make_collage.py
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "docs" / "raw"
SHOTS = [
    ("1-choose.png", "Pick where it goes"),
    ("2-whisper.png", "Or whisper a friend\nor a recent ally"),
    ("3-listen.png", "Talk"),
    ("4-review.png", "Check it, then send"),
    ("5-command.png", "Say slash commands too"),
]


def gold(p):
    r, g, b = p[:3]
    return r > 140 and g > 100 and b < 120 and r - b > 70


def panel_top(im):
    """The panel's gold top edge, found by walking up its middle."""
    px = im.load()
    x = 150
    for y in range(740, 250, -1):
        if gold(px[x, y]) and not gold(px[x, y - 4]) and \
                all(sum(px[x, y + k][:3]) < 200 for k in (6, 8, 10)):
            return y - 3
    raise SystemExit("panel edge not found")


crops = []
for name, caption in SHOTS:
    im = Image.open(RAW / name).convert("RGB")
    crops.append((im.crop((0, panel_top(im) + 3, 320, 800)), caption))

PAD, GAP, CAP = 36, 28, 70
font = ImageFont.truetype("C:/Windows/Fonts/seguisb.ttf", 22)
tallest = max(c.height for c, _ in crops)
W = PAD * 2 + sum(c.width for c, _ in crops) + GAP * (len(crops) - 1)
H = PAD + tallest + CAP + PAD // 2
out = Image.new("RGB", (W, H), (22, 27, 34))
draw = ImageDraw.Draw(out)
x = PAD
for i, (c, caption) in enumerate(crops):
    y = PAD + tallest - c.height
    shadow = Image.new("L", (c.width + 24, c.height + 24), 0)
    ImageDraw.Draw(shadow).rounded_rectangle((12, 12, c.width + 12, c.height + 12), 10, fill=150)
    out.paste((0, 0, 0), (x - 12, y - 6), shadow.filter(ImageFilter.GaussianBlur(8)))
    mask = Image.new("L", c.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, c.width - 1, c.height - 1), 10, fill=255)
    out.paste(c, (x, y), mask)
    for j, line in enumerate(f"{i + 1}. {caption}".split("\n")):
        w = draw.textlength(line, font=font)
        draw.text((x + (c.width - w) / 2, PAD + tallest + 14 + j * 28), line, font=font,
                  fill=(230, 237, 243))
    x += c.width + GAP
out.save(ROOT / "docs" / "screenshots.png", optimize=True)
print("wrote docs/screenshots.png", out.size)

# One image per view for addon-site galleries, on the same dark background.
gallery = ROOT / "docs" / "gallery"
gallery.mkdir(exist_ok=True)
for (name, _), (c, _) in zip(SHOTS, crops):
    tile = Image.new("RGB", (c.width + 2 * PAD, c.height + 2 * PAD), (22, 27, 34))
    mask = Image.new("L", c.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, c.width - 1, c.height - 1), 10, fill=255)
    tile.paste(c, (PAD, PAD), mask)
    tile.save(gallery / name, optimize=True)
print("wrote docs/gallery/")
