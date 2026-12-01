"""Slash command knowledge for Chatterdeck: which commands exist, the words
each addon's commands take, and the commands you've run before. Used to hint
the speech model and to snap a misheard command to the closest real one.

Sources:
- WTF/Account/*/SavedVariables/Chatterdeck.lua: every slash command the game
  knew at your last logout or /reload (the addon writes it).
- Interface/AddOns/*/*.lua: each addon's own commands (SLASH_X = "/x") and the
  words its command handler compares against (cmd == "route").
- history.txt in the config folder: commands you ran through Chatterdeck.
"""

import difflib
import glob
import os
import re
import time

SCAN_EVERY = 300          # seconds between rescans of the addon files
MAX_FILE = 1_500_000      # skip big data files (quest databases and such)
HISTORY_SIZE = 60

SLASH_DEF = re.compile(r"""SLASH_[A-Za-z0-9_]+["'\]]*\s*=\s*["']/([A-Za-z0-9_]+)["']""")
ACE_DEF = re.compile(r"""RegisterChatCommand\(\s*["']([A-Za-z0-9_]+)["']""")
COMPARED = re.compile(r"""==\s*["']([a-z][a-z0-9]{1,15})["']""")
TABLE_KEY = re.compile(r"""\[\s*["']([a-z][a-z0-9]{1,15})["']\s*\]\s*=\s*function""")
SAVED = re.compile(r"""\["(commands|addonCommands|blockedCommands)"\]\s*=\s*"([^"]*)\"""")

LETTER_NAMES = {
    "a": "a", "ay": "a", "b": "b", "bee": "b", "be": "b", "c": "c", "see": "c",
    "sea": "c", "d": "d", "dee": "d", "e": "e", "ee": "e", "f": "f", "ef": "f",
    "eff": "f", "g": "g", "gee": "g", "h": "h", "aitch": "h", "i": "i", "eye": "i",
    "j": "j", "jay": "j", "k": "k", "kay": "k", "l": "l", "el": "l", "ell": "l",
    "m": "m", "em": "m", "n": "n", "en": "n", "o": "o", "oh": "o", "p": "p",
    "pee": "p", "pea": "p", "q": "q", "cue": "q", "queue": "q", "r": "r",
    "are": "r", "ar": "r", "s": "s", "ess": "s", "t": "t", "tee": "t", "tea": "t",
    "u": "u", "you": "u", "v": "v", "vee": "v", "x": "x", "ex": "x", "y": "y",
    "why": "y", "z": "z", "zee": "z", "zed": "z",
}

# Always known, even before the addon has written its list.
BASICS = ("reload", "dance", "roll", "w", "whisper", "p", "party", "g", "guild",
          "s", "say", "y", "yell", "raid", "i", "invite", "inv", "leave", "afk",
          "dnd", "sit", "stand", "wave", "cheer", "target", "tar", "cast", "use",
          "focus", "follow", "who", "logout", "camp", "played", "readycheck",
          "macro", "e", "emote", "me", "bow", "thank", "hug", "lol", "train")

# Never typed by the service, even if the addon lets one through: the game's
# protected commands (combat, /logout, /quit, /duel, guild management) and the
# ones that run Lua. The addon adds the game's own exact list at logout.
BLOCKED = set("""
cast castrandom castsequence use userandom usetoy equip equipslot equipset
target tar targetexact targetenemy targetenemyplayer targetfriend
targetfriendplayer targetparty targetraid targetlasttarget targetlastenemy
targetlastfriend assist focus clearfocus cleartarget startattack stopattack
stopcasting stopspelltarget cancelaura cancelform cancelqueuedspell click
changeactionbar swapactionbar stopmacro worldmarker wm clearworldmarker cwm
petattack petfollow petstay petmoveto petpassive petdefensive
petdefensiveassist petaggressive petassist petdismiss petautocaston
petautocastoff petautocasttoggle maintank mt maintankoff mtoff mainassist ma
mainassistoff maoff duel yield forfeit concede ping logout camp quit exit
gdisband gleader gpromote gdemote guninvite gquit abandon run script dump
""".split())


def skeleton(word):
    """First letter plus the consonants, doubles collapsed: "bizzum" -> "bzm"."""
    word = re.sub(r"[^a-z]", "", word.lower())
    if not word:
        return ""
    out = word[0]
    for ch in word[1:]:
        if ch in "aeiouy" or ch == out[-1]:
            continue
        out += ch
    return out


# Spoken letter names that rhyme get mixed up: "bee/dee/pee/tee/vee/zee",
# "em/en", "ef/es/ex", "ay/jay/kay", "eye/why", "cue/you/double-you".
RHYMES = {}
for _group in ("bcdegptvz", "mn", "fsx", "ajk", "iy", "quw"):
    for _ch in _group:
        RHYMES[_ch] = _group[0]


def rhyme_key(word):
    return "".join(RHYMES.get(ch, ch) for ch in word)


def spelled(name):
    """Names said letter by letter, like "bzm", "rxp" or "dj": no vowels.
    Names with a vowel ("camp", "inv") are said as words."""
    return len(name) <= 5 and not any(ch in "aeiouy" for ch in name)


def score(heard, real):
    heard, real = heard.lower(), real.lower()
    if heard == real:
        return 1.0
    plain = difflib.SequenceMatcher(None, heard, real).ratio()
    sh, sr = skeleton(heard), skeleton(real)
    sound = 0.0
    if len(sh) >= 2 and len(sr) >= 2:
        sound = 0.95 * difflib.SequenceMatcher(None, sh, sr).ratio()
    letters = 0.0
    if spelled(real) and len(real) >= 3 and len(heard) == len(real):
        # "dzm" for "bzm": same letters once rhyming ones count as one.
        letters = 0.9 * difflib.SequenceMatcher(None, rhyme_key(heard), rhyme_key(real)).ratio()
    return max(plain, sound, letters)


class Commands:
    def __init__(self, wow_dir, config_dir):
        self.wow_dir = wow_dir
        self.history_path = os.path.join(config_dir, "history.txt")
        self.scanned = 0.0
        self.known = set(BASICS)       # command names without the slash
        self.addon = set()             # commands that come from addons
        self.blocked = set(BLOCKED)    # commands the service never types
        self.words = {}                # command -> words its addon compares against
        self.history = []              # full commands, newest first
        self.load_history()

    # ------------------------------------------------------------- loading

    def load_history(self):
        try:
            with open(self.history_path) as f:
                self.history = [line.strip() for line in f if line.strip()]
        except FileNotFoundError:
            self.history = []

    def remember(self, command):
        command = command.strip()
        if not command.startswith("/"):
            return
        self.history = [command] + [h for h in self.history if h != command]
        self.history = self.history[:HISTORY_SIZE]
        try:
            with open(self.history_path, "w") as f:
                f.write("\n".join(self.history) + "\n")
        except OSError:
            pass

    def refresh(self, force=False):
        if not force and time.time() - self.scanned < SCAN_EVERY:
            return
        self.scanned = time.time()
        known, addon, words, blocked = set(BASICS), set(), {}, set(BLOCKED)
        for path in glob.glob(os.path.join(self.wow_dir, "WTF", "Account", "*",
                                           "SavedVariables", "Chatterdeck.lua")):
            try:
                text = open(path, encoding="utf-8", errors="replace").read()
            except OSError:
                continue
            for kind, names in SAVED.findall(text):
                for name in names.split():
                    name = name.lstrip("/").lower()
                    known.add(name)
                    if kind == "blockedCommands":
                        blocked.add(name)
                        continue
                    if kind == "addonCommands":
                        addon.add(name)
        addons_dir = os.path.join(self.wow_dir, "Interface", "AddOns")
        for folder in sorted(glob.glob(os.path.join(addons_dir, "*"))):
            defined, vocab = set(), set()
            for path in glob.glob(os.path.join(folder, "**", "*.lua"), recursive=True):
                try:
                    if os.path.getsize(path) > MAX_FILE:
                        continue
                    text = open(path, encoding="utf-8", errors="replace").read()
                except OSError:
                    continue
                defined.update(n.lower() for n in SLASH_DEF.findall(text))
                defined.update(n.lower() for n in ACE_DEF.findall(text))
                vocab.update(COMPARED.findall(text))
                vocab.update(TABLE_KEY.findall(text))
            for name in defined:
                known.add(name)
                addon.add(name)
                words[name] = vocab
        self.known, self.addon, self.words, self.blocked = known, addon, words, blocked

    # ------------------------------------------------------------- hinting

    def prompt(self):
        """Text that primes the speech model with your commands, written the
        way it should write them back."""
        parts = list(self.history[:12])
        for name in sorted(self.addon, key=len)[:60]:
            parts.append("/" + name)
        parts += ["/reload", "/dance", "/roll 100"]
        out, total = [], 0
        for p in parts:
            if total + len(p) > 700:
                break
            out.append(p + ".")
            total += len(p) + 2
        return " ".join(out)

    # ------------------------------------------------------------- matching

    def fix(self, text, must_match=False):
        """Snaps "/bzmrootlog" or "/bee zee em route log" to "/bzm route log".
        With must_match, returns None when no real command is close."""
        if not text.startswith("/"):
            return None if must_match else text
        tokens = text[1:].split()
        if not tokens:
            return None if must_match else text
        # After a look-alike of "slash" ("flash"), only a very close match counts.
        found = self.match_command(tokens, 0.88 if must_match else 0.8)
        if not found:
            return None if must_match else text
        command, args = found
        # "45-30" -> "45 30" (map coordinates said as two numbers)
        args = " ".join(re.sub(r"(?<=\d)-(?=\d)", " ", a) for a in args).split()
        args = self.fix_args(command, args)
        fixed = "/" + command + (" " + " ".join(args) if args else "")
        return self.from_history(fixed)

    def match_command(self, tokens, needed=0.8):
        # strict: after a look-alike of "slash" ("flash bang"), where the words
        # may not be a command at all. Only whole words may match then.
        strict = needed > 0.8
        first = re.sub(r"[^a-z0-9]", "", tokens[0].lower())
        rest = tokens[1:]
        if first in self.known:
            return first, rest
        # Glued to its words: "bzmroute" -> "bzm" + "route".
        for cut in range(len(first) - 1, 2 if strict else 1, -1):
            if first[:cut] in self.known:
                return first[:cut], [first[cut:]] + rest
        # Spelled out: "B Z M", "bee zee em", "W.D."
        for k in range(min(4, len(tokens)), 1, -1):
            letters = []
            for t in tokens[:k]:
                t = re.sub(r"[^a-z]", "", t.lower())
                letters.append(LETTER_NAMES.get(t, t if len(t) == 1 else None))
            if None not in letters and "".join(letters) in self.known:
                return "".join(letters), tokens[k:]
        # Closest by spelling and sound, allowing it to be glued to a word, and
        # allowing the name to be split over two words ("bz emroot").
        tries = [(first, rest)]
        if rest and not strict:
            tries.append((first + re.sub(r"[^a-z0-9]", "", rest[0].lower()), rest[1:]))
        best, best_score = None, 0.0
        for word, after in tries:
            for name in self.known:
                cuts = {len(word)} if strict else \
                    {len(name) - 1, len(name), len(name) + 1, len(name) + 2, len(word)}
                for cut in cuts:
                    if cut < 2 or cut > len(word):
                        continue
                    s = score(word[:cut], name)
                    if cut < len(word):
                        s -= 0.02      # prefer explaining the whole word
                    if s > best_score:
                        best, best_score = (name, word, cut, after), s
        if best and best_score >= needed:
            name, word, cut, after = best
            leftover = word[cut:]
            return name, ([leftover] if leftover else []) + after
        return None

    def fix_args(self, command, args):
        vocab = self.words.get(command)
        if not vocab:
            return args
        out = []
        for arg in args:
            word = arg.lower().strip(".,!?")
            if not word.isalpha() or word in vocab:
                out.append(word if word in vocab else arg)
                continue
            near = self.closest(word, vocab)
            if near:
                out.append(near)
                continue
            split = None
            for cut in range(2, len(word) - 1):
                a, b = self.closest(word[:cut], vocab), self.closest(word[cut:], vocab)
                if a and b:
                    split = a + " " + b
                    break
            out.append(split or arg)
        return out

    @staticmethod
    def closest(word, vocab):
        if word in vocab:
            return word
        best, best_score = None, 0.0
        for v in vocab:
            s = score(word, v)
            if s > best_score:
                best, best_score = v, s
        return best if best_score >= 0.8 else None

    def from_history(self, command):
        """Commands you've run before win when they're a close match."""
        squash = lambda c: re.sub(r"[^a-z0-9]", "", c.lower())
        c = squash(command)
        best, best_score = None, 0.0
        for h in self.history:
            if h.split()[0].lower() != command.split()[0].lower():
                continue
            s = difflib.SequenceMatcher(None, c, squash(h)).ratio()
            if s > best_score:
                best, best_score = h, s
        return best if best and best_score >= 0.88 else command

    def is_blocked(self, command):
        word = command.lstrip("/").split(" ")[0].lower() if command else ""
        return word in self.blocked
