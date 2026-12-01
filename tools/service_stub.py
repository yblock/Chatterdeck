"""Imports the voice service on a PC: stands in for evdev (Linux only), so the
tests can call its functions without a Steam Deck."""
import sys
import types
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_service():
    if "evdev" not in sys.modules:
        evdev = types.ModuleType("evdev")
        evdev.UInput = object
        codes = types.SimpleNamespace()
        names = ["KEY_SPACE", "KEY_MINUS", "KEY_EQUAL", "KEY_LEFTBRACE", "KEY_RIGHTBRACE",
                 "KEY_SEMICOLON", "KEY_APOSTROPHE", "KEY_GRAVE", "KEY_BACKSLASH", "KEY_COMMA",
                 "KEY_DOT", "KEY_SLASH", "KEY_LEFTSHIFT", "KEY_ENTER", "EV_KEY"]
        names += [f"KEY_{c}" for c in "1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZ"]
        for i, name in enumerate(names):
            setattr(codes, name, i + 1)
        evdev.ecodes = codes
        sys.modules["evdev"] = evdev
    sys.path.insert(0, str(ROOT / "service"))
    import chatterdeckd
    return chatterdeckd
