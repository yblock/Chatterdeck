# Chatterdeck

*(Formerly WhisperDeck.)*

Voice-to-text chat for **WoW: Forever** on the **Steam Deck**. Tap the
microphone by the chat box, pick where your message goes (Say, Party, Guild, a
channel, or a whisper to an online friend or a recent ally), talk, check the
text, and send it.

![Chatterdeck on the Steam Deck: picking where a message goes, whispering a friend, talking, checking the text before sending, and running a slash command](docs/screenshots.png)

Everything runs on your Deck. The speech-to-text model is
[whisper.cpp](https://github.com/ggml-org/whisper.cpp), running offline in a
container with no network access: your voice never leaves the Deck.

## Install

1. Switch the Deck to **Desktop Mode**.
2. Download
   [**Chatterdeck-Installer.desktop**](https://github.com/yblock/Chatterdeck/releases/latest/download/Chatterdeck-Installer.desktop)
   and double-click it (choose **Continue** or **Execute** if asked).
3. When it says *Chatterdeck is installed*, go back to Game Mode and start (or
   fully restart) WoW: Forever.

Prefer a terminal? In Konsole:

```sh
bash <(curl -fsSL https://raw.githubusercontent.com/yblock/Chatterdeck/main/installer/install.sh)
```

The installer finds the game (internal storage or SD card), adds the addon,
downloads the voice service (about 300 MB), and starts it so it comes back after
every reboot. It needs no password and SteamOS updates don't undo it. Run it
again at any time to update.

## Use

- **Tap the mic button** left of the chat box. The microphone comes on.
- **Tap where it goes.** Game sound turns down and it listens right away.
- **Talk, then tap Done.** About two seconds later the text appears.
- **Tap Send**, or Retry, or fix the text first.

Slash commands work too: say *"slash reload"* or *"slash dance"*, then tap
**Run**. Names of your addons' commands are matched for you (*"slash bzm route
log"*). Commands the game protects (combat commands such as `/cast`, `/use`,
`/target`, plus `/logout`, `/quit`, guild management) and Lua commands (`/run`,
`/script`) are never run by voice.

In-game commands: `/chatter test` (check everything is connected), `/chatter sound`
(keep game sound on while you talk), `/chatter hide` and `/chatter show`.

## Settings

`~/.config/chatterdeck/chatterdeck.conf`, then
`systemctl --user restart chatterdeck`.

For better accuracy (about three times slower), install the larger model:

```sh
CD_MODEL=small.en bash <(curl -fsSL https://raw.githubusercontent.com/yblock/Chatterdeck/main/installer/install.sh)
```

## Uninstall

Download
[**Chatterdeck-Uninstaller.desktop**](https://github.com/yblock/Chatterdeck/releases/latest/download/Chatterdeck-Uninstaller.desktop)
and double-click it in Desktop Mode, or run `installer/uninstall.sh`. It removes
the service, the addon, and the settings, and puts the microphone back the way
it was.

## How it works

Addons can't use the microphone, files or the network, so the two halves talk
in a roundabout way:

- **Addon → service:** the addon shows a small strip of colored squares in the
  top-left corner and takes a screenshot. The service watches the Screenshots
  folder, reads the squares (start, stop, cancel, run...) and deletes those
  screenshots. Your own screenshots are left alone.
- **Service → addon:** the service types the transcription into the panel's
  text box through a virtual keyboard. Nothing reaches chat until you tap Send.

The microphone is only switched on between the mic button and Done (it's put
back to exactly how it was, muted or not), and game sound is lowered to 1% only
while you talk.

## Is this allowed?

Chatterdeck uses only the normal addon API, never reads or changes the game's
memory or files, and never acts without your tap: it's dictation, like any
speech-to-text tool. Protected game commands are blocked so it can't be used to
play the game by voice. This is not legal advice; Blizzard's End User License
Agreement and in-game policies have the final word.

## Building it yourself

The service image is built by GitHub Actions (`.github/workflows/image.yml`)
from `service/`. To build it on the Deck instead: `CD_BUILD=1 bash
installer/install.sh` from a clone of this repository (about 10 minutes).

## Tools

`tools/` holds what's used to build and check Chatterdeck on a PC:
`check_lua.py` (Lua syntax), `test_matcher.py` and `test_signals.py` (the
service's command matching and signal reading), `test_clips_on_deck.sh` (the
spoken clips in `tools/clips` through a running Deck), `make_icon.py`,
`make_collage.py` (README screenshots from `/chatter demo` views) and
`build_zip.py` (the addon zip for addon sites).

## Credits

- [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT) and OpenAI's
  Whisper models (MIT).
- Chatterdeck is MIT licensed; see [LICENSE](LICENSE).
