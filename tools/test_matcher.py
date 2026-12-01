"""Tests turning heard text into commands, against a real WoW: Forever install.

    python tools/test_matcher.py "D:/World of Warcraft/_forever_"

Each case is (what the speech model wrote, what WhisperDeck should produce).
The game folder supplies the addons' commands; the cases expect Better Zone
Map's /bzm and Questie's /questie to be installed.
"""
import sys
import tempfile

from service_stub import load_service

CASES = [
    # spelled names, glued words, rhyming letters
    ("/bzm rootlog", "/bzm route log"),
    ("/bzemrootlog", "/bzm route log"),
    ("/bz emroot log", "/bzm route log"),
    ("/b z m route log", "/bzm route log"),
    ("/bee zee em route log", "/bzm route log"),
    ("/dzmroutelog", "/bzm route log"),
    ("/tzm rootlog", "/bzm route log"),
    ("Slash Questy.", "/questie"),
    ("Slash reload.", "/reload"),
    ("Slash W Bob, see you soon.", "/w Bob, see you soon"),
    ("Slashway 45-30.", "/way 45 30"),
    (", Flash Reload.", "/reload"),
    # words that sound like "slash" count only before a real command
    ("Lush reload.", "/reload"),
    ("Blush BZM route log.", "/bzm route log"),
    ("Flash heal on me.", "Flash heal on me."),
    ("Flash bang, nice one.", "Flash bang, nice one."),
    ("Slashing through them.", "Slashing through them."),
    ("Wash the dishes.", "Wash the dishes."),
    ("Heading to Ironforge now.", "Heading to Ironforge now."),
]


def main():
    game = sys.argv[1] if len(sys.argv) > 1 else "D:/World of Warcraft/_forever_"
    w = load_service()
    from commands import Commands
    w.COMMANDS = Commands(game, tempfile.mkdtemp())
    w.COMMANDS.refresh(force=True)
    w.log = lambda *a: None
    w.loud_enough = lambda pcm: True
    failed = 0
    for heard, want in CASES:
        w.ask_whisper = lambda pcm, prompt, h=heard: w.clean(h)
        got = w.transcribe(b"")[0]
        mark = "ok  " if got == want else "FAIL"
        failed += got != want
        print(f"{mark} {heard!r:32} -> {got!r}" + ("" if got == want else f"  (want {want!r})"))
    blocked = [c for c in ("/cast x", "/target y", "/run z", "/logout") if not w.COMMANDS.is_blocked(c)]
    if blocked:
        failed += 1
        print("FAIL not blocked:", blocked)
    print(f"\n{len(CASES) - failed} of {len(CASES)} passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
