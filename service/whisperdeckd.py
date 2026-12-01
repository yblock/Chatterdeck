#!/usr/bin/env python3
"""WhisperDeck voice service.

Watches WoW's Screenshots folder for the addon's signal screenshots (a strip of
colored squares in the top-left corner), records the microphone between
"start" and "stop", transcribes with a local whisper.cpp server, and types the
words into the game through a virtual keyboard, ending with "~".

Runs inside the WhisperDeck container; see Containerfile and install.sh.
"""

import collections
import io
import os
import signal
import subprocess
import sys
import threading
import time
import unicodedata
import wave

import requests
from evdev import UInput, ecodes as e
from PIL import Image

from commands import Commands

WOW_DIR = os.environ.get("WOW_DIR", "/wow")
SHOT_DIR = os.path.join(WOW_DIR, "Screenshots")
WHISPER_URL = os.environ.get("WHISPER_URL", "http://127.0.0.1:8178/inference")
PROMPT = os.environ.get(
    "WHISPER_PROMPT",
    # Tested against other wordings (2026-12-01): mentioning slash commands
    # here made the model garble spelled names more, not less.
    "World of Warcraft chat. Party, raid, guild, dungeon, quest, heal, tank, "
    "summon, Stormwind, Ironforge, Orgrimmar, Stranglethorn, Hinterlands.",
)
POLL = 0.1
RATE = 16000
# Backstops in case the addon goes quiet (a /reload mid-recording): the addon
# itself stops listening after 20 s and turns the mic off after 20 s in the menu.
MAX_SECONDS = 60  # the mic is always turned off this long after it came on
MAX_CLIP = 25     # seconds kept after the tap; a chat line is 255 letters anyway
KEY_DELAY = 0.004
BLOCK_PX = 24
MARKER_EXTS = (".jpg", ".jpeg", ".png", ".tga", ".bmp")

COLORS = {
    "key1": (255, 0, 255),
    "key2": (0, 255, 255),
    "start": (0, 255, 0),
    "stop": (255, 0, 0),
    "cancel": (0, 0, 255),
    "ping": (255, 255, 0),
    "run": (255, 255, 255),
    "arm": (0, 0, 0),
}
COMMAND_NAMES = ("start", "stop", "cancel", "ping", "run", "arm")
# A fourth square's gray level says how long ago you tapped, in 1/50 s, so a
# recording can start from the tap even though the signal arrives later.
DELAY_UNIT = 1 / 50
TAP_MARGIN = 0.3   # seconds of audio kept from before the tap

# Things whisper says when it hears nothing.
NOISE = {
    "", "you", "thank you.", "thank you", "thanks for watching!",
    "thanks for watching.", "bye.", ".", "[blank_audio]", "(silence)",
}


def log(*args):
    print(time.strftime("%H:%M:%S"), *args, flush=True)


# --------------------------------------------------------------------------
# Signals
# --------------------------------------------------------------------------

def near(px, color, tol=90):
    return all(abs(a - b) <= tol for a, b in zip(px, color))


def patch_color(img, cx, cy, r=5):
    total = [0, 0, 0]
    n = 0
    for x in range(cx - r, cx + r + 1):
        for y in range(cy - r, cy + r + 1):
            p = img.getpixel((x, y))
            for i in range(3):
                total[i] += p[i]
            n += 1
    return tuple(t // n for t in total)


def read_signal(path):
    """Returns (command, seconds since the tap) for a signal screenshot, or
    (None, 0) for any other image."""
    with Image.open(path) as im:
        im = im.convert("RGB")
        if im.width < BLOCK_PX * 4 or im.height < BLOCK_PX:
            return None, 0.0
        half = BLOCK_PX // 2
        a = patch_color(im, half, half)
        b = patch_color(im, BLOCK_PX + half, half)
        c = patch_color(im, 2 * BLOCK_PX + half, half)
        d = patch_color(im, 3 * BLOCK_PX + half, half)
    if not (near(a, COLORS["key1"]) and near(b, COLORS["key2"])):
        return None, 0.0
    for cmd in COMMAND_NAMES:
        if near(c, COLORS[cmd]):
            return cmd, (sum(d) / 3) * DELAY_UNIT
    return None, 0.0


class Watcher:
    """Finds new files in the Screenshots folder."""

    def __init__(self):
        self.seen = {}
        os.makedirs(SHOT_DIR, exist_ok=True)
        for name in os.listdir(SHOT_DIR):
            self.seen[name] = self.stat(name)

    def stat(self, name):
        try:
            st = os.stat(os.path.join(SHOT_DIR, name))
            return (st.st_mtime_ns, st.st_size)
        except FileNotFoundError:
            return None

    def new_files(self):
        found = []
        try:
            names = os.listdir(SHOT_DIR)
        except FileNotFoundError:
            os.makedirs(SHOT_DIR, exist_ok=True)
            return found
        for name in names:
            if not name.lower().endswith(MARKER_EXTS):
                continue
            st = self.stat(name)
            if st is None or self.seen.get(name) == st:
                continue
            found.append((st[0], name))
        found.sort()
        return [name for _, name in found]

    def take(self, name):
        """Reads a new file once it has stopped growing. Returns (command, when
        you tapped, as a wall-clock time), or (None, 0) for other images."""
        path = os.path.join(SHOT_DIR, name)
        last = None
        for _ in range(30):
            st = self.stat(name)
            if st is None:
                return None, 0.0
            if st == last and st[1] > 0:
                cmd, delay = None, 0.0
                try:
                    cmd, delay = read_signal(path)
                except Exception:
                    time.sleep(0.05)
                    try:
                        cmd, delay = read_signal(path)
                    except Exception as err:
                        log("could not read", name, err)
                self.seen[name] = st
                if cmd:
                    try:
                        os.remove(path)
                    except OSError:
                        pass
                    self.seen.pop(name, None)
                # The file is written right after the screenshot is taken.
                return cmd, st[0] / 1e9 - delay
            last = st
            time.sleep(0.04)
        self.seen[name] = self.stat(name)
        return None, 0.0


# --------------------------------------------------------------------------
# Recording
# --------------------------------------------------------------------------

CHUNK = 3200                 # bytes: 0.1 s of 16 kHz 16-bit mono
BUFFER_SECONDS = 10          # kept while armed, before a channel is picked


class Recorder:
    """"arm" (mic button) turns the mic on and keeps the last few seconds in
    memory; "start" (channel picked) marks where the recording begins, which
    can be a moment in the past: the tap time the signal carries."""

    def __init__(self):
        self.proc = None
        self.chunks = collections.deque()   # (time the chunk ended, bytes)
        self.lock = threading.Lock()
        self.thread = None
        self.started = 0.0
        self.clip_from = None

    def arm(self):
        if self.proc:
            return
        self.started = time.time()
        self.clip_from = None
        MIC.open()
        self.proc = subprocess.Popen(
            ["parec", "--raw", "--format=s16le", f"--rate={RATE}", "--channels=1",
             "--latency-msec=50"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )
        with self.lock:
            self.chunks.clear()
        self.thread = threading.Thread(target=self._read, args=(self.proc,), daemon=True)
        self.thread.start()
        log("mic on")

    def start(self, tapped):
        self.arm()
        self.clip_from = tapped - TAP_MARGIN
        log(f"recording from {time.time() - tapped:.2f} s ago")

    def _read(self, proc):
        while True:
            chunk = proc.stdout.read(CHUNK)
            if not chunk:
                break
            now = time.time()
            with self.lock:
                if proc is not self.proc:
                    break
                self.chunks.append((now, chunk))
                if self.clip_from is None:
                    while self.chunks and self.chunks[0][0] < now - BUFFER_SECONDS:
                        self.chunks.popleft()
                elif now - self.clip_from > MAX_CLIP:
                    break      # enough for any chat line; the rest is dropped

    @property
    def active(self):
        return self.proc is not None

    def stop(self):
        if not self.proc:
            return b""
        time.sleep(0.15)  # the last syllable is still in the pipe
        proc = self.proc
        proc.send_signal(signal.SIGTERM)
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()
        if self.thread:
            self.thread.join(timeout=1)
        with self.lock:
            self.proc = None
            since = self.clip_from if self.clip_from is not None else 0.0
            data = b"".join(c for ended, c in self.chunks if ended >= since)
            self.chunks.clear()
        MIC.close()
        log(f"recorded {len(data) / (RATE * 2):.1f} s")
        return data

    def discard(self):
        with self.lock:
            if self.proc:
                self.proc.kill()
                self.proc = None
            self.chunks.clear()
        MIC.close()


class MicGate:
    """Unmutes the microphone only while recording, then puts back exactly the
    mute and volume it had (the user keeps the Deck's mic muted otherwise)."""

    STATE = os.path.join(os.environ.get("STATE_DIR", "/config"), "mic-state.txt")

    def __init__(self):
        self.saved = None
        self.recover()

    def pactl(self, *args):
        return subprocess.run(["pactl", *args], capture_output=True, text=True,
                              timeout=5).stdout.strip()

    def open(self):
        if self.saved:
            return
        try:
            source = self.pactl("get-default-source")
            mute = self.pactl("get-source-mute", source).split()[-1]  # "Mute: yes"
            vol = self.pactl("get-source-volume", source)
            raw = [part.split("/")[0].split(":")[-1].strip()
                   for part in vol.splitlines()[0].split(",")]
            raw = [r for r in raw if r.isdigit()]
            self.saved = (source, mute, raw)
            with open(self.STATE, "w") as f:
                f.write("\n".join([source, mute, " ".join(raw)]))
            self.pactl("set-source-mute", source, "0")
            self.pactl("set-source-volume", source, "100%")
            log(f"mic on (was mute={mute}, volume={raw})")
        except Exception as err:
            log("could not unmute the mic:", err)

    def close(self):
        if not self.saved:
            return
        source, mute, raw = self.saved
        self.saved = None
        self.restore(source, mute, raw)

    def restore(self, source, mute, raw):
        try:
            if raw:
                self.pactl("set-source-volume", source, *raw)
            self.pactl("set-source-mute", source, "1" if mute == "yes" else "0")
            log(f"mic back to mute={mute}, volume={raw}")
            os.remove(self.STATE)
        except FileNotFoundError:
            pass
        except Exception as err:
            log("could not restore the mic:", err)

    def recover(self):
        """Puts the mic back if the service stopped while recording."""
        try:
            with open(self.STATE) as f:
                lines = f.read().splitlines()
        except FileNotFoundError:
            return
        if len(lines) >= 2:
            self.restore(lines[0], lines[1], lines[2].split() if len(lines) > 2 else [])


MIC = None
COMMANDS = None


def to_wav(pcm):
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm)
    return out.getvalue()


def loud_enough(pcm):
    """Skips clips that are only silence (whisper invents words for those)."""
    import array
    samples = array.array("h", pcm)
    if len(samples) < RATE // 4:
        return False
    window = RATE // 10
    best = 0.0
    for i in range(0, len(samples) - window, window):
        seg = samples[i:i + window]
        rms = (sum(s * s for s in seg) / len(seg)) ** 0.5
        best = max(best, rms)
    log(f"loudest moment: {best:.0f} (silence is under 500)")
    return best > 500


def ask_whisper(pcm, prompt):
    t0 = time.time()
    resp = requests.post(
        WHISPER_URL,
        files={"file": ("speech.wav", to_wav(pcm), "audio/wav")},
        data={"temperature": "0.0", "response_format": "json", "prompt": prompt},
        timeout=60,
    )
    resp.raise_for_status()
    text = " ".join(resp.json().get("text", "").split())
    log(f"transcribed in {time.time() - t0:.2f} s: {text!r}")
    return clean(text)


def transcribe(pcm):
    """Returns (text, words): words is what you said, when the text is a
    command that was only guessed from a word that sounds like "slash"."""
    if not loud_enough(pcm):
        log("only silence")
        return "", None
    text = ask_whisper(pcm, PROMPT)
    command, sure = spoken_command(text)
    if command:
        # Snap it to the closest real command ("/bzemrootlog" -> "/bzm route
        # log"). A second pass with the command list as a hint was tried and
        # dropped: on the Deck, with the game running, it took 10-17 s.
        if not COMMANDS.scanned:
            COMMANDS.refresh(force=True)
        fixed = COMMANDS.fix(command, must_match=not sure)
        if fixed:
            if fixed != text:
                log(f"matched {text!r} -> {fixed!r}")
            return fixed[:255], (None if sure else text[:255])
        if sure:
            return command[:255], None
    return text, None


def clean(text):
    import re
    text = re.sub(r"\[[^\]]*\]|\([^)]*\)|\*[^*]*\*", " ", text)
    text = " ".join(text.split())
    if text.lower() in NOISE:
        return ""
    return text[:255]


# How the speech model writes "slash". Sure: "slash" or "/". Guessed: "slash"
# glued to the command ("Slashway"), or a short first word that rhymes with
# slash (lush, flash, blush, splash, crash, rush, slosh, ...). A guess only
# counts when the next word closely matches a real command, so "Flash heal on
# me" stays a message, and the addon then also offers your words as a message.
SURE_SLASH = r"slash\b|/"
GLUED_SLASH = r"slash(?!ing|ed|er|es)(?=[a-z])"
SLASH_RHYME = r"[b-df-hj-np-tv-z]{0,3}[aeiou]sh(?:ed)?"


def spoken_command(text):
    """ "Slash reload." -> ("/reload", True); "Lush reload." -> ("/reload", False);
    anything else -> (None, False)."""
    import re
    patterns = (
        (r"(?:" + SURE_SLASH + r")[\s,.\-]*", True),
        (GLUED_SLASH, False),
        (SLASH_RHYME + r"[\s,.\-]+", False),
    )
    for pattern, sure in patterns:
        # Leading punctuation is noise (", Flash Reload." was seen in game).
        m = re.match(r"^[\s,.;:!?\-]*" + pattern + r"([A-Za-z0-9]+)[\s,.!?\-]*(.*)$", text, re.I)
        if m:
            command, rest = m.group(1).lower(), m.group(2).strip()
            rest = re.sub(r"[.!]+$", "", rest).strip()
            return "/" + command + (" " + rest if rest else ""), sure
    return None, False


# --------------------------------------------------------------------------
# Typing
# --------------------------------------------------------------------------

PLAIN = {
    " ": e.KEY_SPACE, "-": e.KEY_MINUS, "=": e.KEY_EQUAL, "[": e.KEY_LEFTBRACE,
    "]": e.KEY_RIGHTBRACE, ";": e.KEY_SEMICOLON, "'": e.KEY_APOSTROPHE,
    "`": e.KEY_GRAVE, "\\": e.KEY_BACKSLASH, ",": e.KEY_COMMA, ".": e.KEY_DOT,
    "/": e.KEY_SLASH,
}
SHIFTED = {
    "!": e.KEY_1, "@": e.KEY_2, "#": e.KEY_3, "$": e.KEY_4, "%": e.KEY_5,
    "^": e.KEY_6, "&": e.KEY_7, "*": e.KEY_8, "(": e.KEY_9, ")": e.KEY_0,
    "_": e.KEY_MINUS, "+": e.KEY_EQUAL, "{": e.KEY_LEFTBRACE, "}": e.KEY_RIGHTBRACE,
    ":": e.KEY_SEMICOLON, '"': e.KEY_APOSTROPHE, "~": e.KEY_GRAVE, "<": e.KEY_COMMA,
    ">": e.KEY_DOT, "?": e.KEY_SLASH,
}
for _i, _c in enumerate("1234567890"):
    PLAIN[_c] = getattr(e, f"KEY_{_c}")
for _c in "abcdefghijklmnopqrstuvwxyz":
    PLAIN[_c] = getattr(e, f"KEY_{_c.upper()}")
    SHIFTED[_c.upper()] = getattr(e, f"KEY_{_c.upper()}")

REPLACE = {
    "‘": "'", "’": "'", "“": '"', "”": '"', "–": "-",
    "—": "-", "…": "...", "|": "/",
    "~": "-",  # the end-of-message mark; never part of the words
    "^": "",   # separates a guessed command from your words
}


def ascii_only(text):
    text = "".join(REPLACE.get(ch, ch) for ch in text)
    text = unicodedata.normalize("NFKD", text)
    return "".join(ch for ch in text if ch in PLAIN or ch in SHIFTED)


class Keyboard:
    def __init__(self):
        keys = set(PLAIN.values()) | set(SHIFTED.values()) | {e.KEY_LEFTSHIFT, e.KEY_ENTER}
        self.ui = UInput({e.EV_KEY: sorted(keys)}, name="WhisperDeck keyboard")
        time.sleep(1.0)  # give the compositor time to pick the new device up

    def tap(self, code, shift=False):
        if shift:
            self.ui.write(e.EV_KEY, e.KEY_LEFTSHIFT, 1)
            self.ui.syn()
        self.ui.write(e.EV_KEY, code, 1)
        self.ui.syn()
        time.sleep(KEY_DELAY)
        self.ui.write(e.EV_KEY, code, 0)
        self.ui.syn()
        if shift:
            self.ui.write(e.EV_KEY, e.KEY_LEFTSHIFT, 0)
            self.ui.syn()
        time.sleep(KEY_DELAY)

    def run_command(self, text):
        """Types a slash command into the game's own chat box: "/" opens it
        (the game's default key for that), then the rest, then Enter. These are
        real key presses, so the game runs the command as if you typed it."""
        text = ascii_only(text).lstrip("/")
        self.tap(e.KEY_SLASH)
        time.sleep(0.3)
        for ch in text:
            if ch in PLAIN:
                self.tap(PLAIN[ch])
            else:
                self.tap(SHIFTED[ch], shift=True)
        time.sleep(0.1)
        self.tap(e.KEY_ENTER)

    def type_line(self, text, words=None):
        # Ends with "~" rather than Enter: when the addon's box lets go of the
        # keyboard, a leftover Enter would open the game's chat box, while "~"
        # does nothing there. A guessed command carries your words after "^".
        line = ascii_only(text) + ("^" + ascii_only(words) if words else "") + "~"
        for ch in line:
            if ch in PLAIN:
                self.tap(PLAIN[ch])
            else:
                self.tap(SHIFTED[ch], shift=True)


# --------------------------------------------------------------------------
# Main loop
# --------------------------------------------------------------------------

def wait_for_whisper():
    base = WHISPER_URL.rsplit("/", 1)[0]
    for _ in range(600):
        try:
            requests.get(base + "/", timeout=1)
            return
        except requests.RequestException:
            time.sleep(0.5)
    log("whisper server did not start")
    sys.exit(1)


def main():
    global MIC, COMMANDS
    COMMANDS = Commands(WOW_DIR, os.environ.get("STATE_DIR", "/config"))
    log("WhisperDeck service starting; watching", SHOT_DIR)
    MIC = MicGate()
    COMMANDS.refresh(force=True)
    log(f"knows {len(COMMANDS.known)} slash commands, {len(COMMANDS.addon)} from addons")

    def shutdown(*_):
        MIC.close()
        sys.exit(0)

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    wait_for_whisper()
    kb = Keyboard()
    rec = Recorder()
    watcher = Watcher()
    lock = threading.Lock()
    job = {"id": 0, "pending": False, "heard": ""}

    def run_transcription(job_id, pcm):
        try:
            text, words = transcribe(pcm)
        except Exception as err:
            log("transcription failed:", err)
            text, words = "", None
        with lock:
            if job["id"] != job_id:
                log("dropped (canceled)")
                return
            job["pending"] = False
            job["heard"] = text
            kb.type_line(text, words)

    log("ready")
    while True:
        for name in watcher.new_files():
            cmd, tapped = watcher.take(name)
            if not cmd:
                continue
            log("signal:", cmd)
            with lock:
                if cmd == "arm":
                    rec.arm()
                    # Rescan addon commands meanwhile (skipped if recent).
                    threading.Thread(target=COMMANDS.refresh, daemon=True).start()
                elif cmd == "start":
                    job["id"] += 1
                    job["pending"] = False
                    rec.start(tapped)
                elif cmd == "stop":
                    pcm = rec.stop()
                    job["id"] += 1
                    job["pending"] = True
                    threading.Thread(target=run_transcription, args=(job["id"], pcm),
                                     daemon=True).start()
                elif cmd == "cancel":
                    rec.discard()
                    job["id"] += 1
                    if job["pending"]:
                        # The addon is holding the keyboard for us; release it.
                        job["pending"] = False
                        kb.type_line("")
                elif cmd == "run":
                    if COMMANDS.is_blocked(job["heard"]):
                        log("refused a protected command", job["heard"].split(" ")[0])
                        job["heard"] = ""
                    elif job["heard"].startswith("/"):
                        time.sleep(0.2)
                        log("running", job["heard"].split(" ")[0])
                        kb.run_command(job["heard"])
                        COMMANDS.remember(job["heard"])
                        job["heard"] = ""
                elif cmd == "ping":
                    kb.type_line("WhisperDeck voice service is ready.")
        if rec.active and time.time() - rec.started > MAX_SECONDS:
            with lock:
                log(f"no stop after {MAX_SECONDS} s: mic off")
                rec.discard()
        time.sleep(POLL)


if __name__ == "__main__":
    main()
