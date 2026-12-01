"""Tests reading the addon's signal strip from screenshots, at several JPEG
qualities, plus the tap delay in the fourth square.

    python tools/test_signals.py
"""
import random
import sys
import tempfile
from pathlib import Path

from PIL import Image

from service_stub import load_service

w = load_service()
COLORS = {"arm": (0, 0, 0), "start": (0, 255, 0), "stop": (255, 0, 0),
          "cancel": (0, 0, 255), "ping": (255, 255, 0), "run": (255, 255, 255)}


def scene():
    """A busy stand-in for a game screenshot."""
    rng = random.Random(7)
    im = Image.new("RGB", (1280, 800), (60, 50, 40))
    for _ in range(4000):
        x, y = rng.randrange(1280), rng.randrange(800)
        im.putpixel((x, y), tuple(rng.randrange(256) for _ in range(3)))
    return im


def main():
    out = Path(tempfile.mkdtemp())
    base, failed, total = scene(), 0, 0
    for cmd, color in COLORS.items():
        for delay in (0.0, 0.5, 1.37, 4.0):
            for quality in (30, 75, 95):
                v = min(255, int(delay * 50 + 0.5))
                im = base.copy()
                for i, c in enumerate([(255, 0, 255), (0, 255, 255), color, (v, v, v)]):
                    for x in range(i * 24, i * 24 + 24):
                        for y in range(24):
                            im.putpixel((x, y), c)
                path = out / "sig.jpg"
                im.save(path, quality=quality)
                got, d = w.read_signal(path)
                total += 1
                if got != cmd or abs(d - delay) > 0.12:
                    failed += 1
                    print(f"FAIL {cmd} delay {delay} q{quality} -> {got} {d:.2f}")
    base.save(out / "plain.jpg")
    if w.read_signal(out / "plain.jpg")[0] is not None:
        failed += 1
        print("FAIL an ordinary screenshot was read as a signal")
    print(f"{total - failed} of {total} signal reads right")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
