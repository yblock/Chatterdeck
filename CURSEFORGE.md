# Chatterdeck — CurseForge text

CurseForge hosts the addon only (`python tools/build_zip.py` → `dist/Chatterdeck-<version>.zip`).
The voice service is installed on the Deck from GitHub; the page says so up front.

- Category: Chat & Communication. License: MIT. Game version: WoW: Forever (1.60.1).
- Logo: `docs/icon.png` (400x400).
- Source: https://github.com/yblock/Chatterdeck · Issues: https://github.com/yblock/Chatterdeck/issues

## Media images (gallery order; title, then description)

Files are in `docs/gallery/` (made by `tools/make_collage.py`). The README collage is `docs/screenshots.png`.

1. **Pick where it goes** (1-choose.png): Tap the mic by the chat box and pick Say, Yell, Party, Guild, a channel, or a whisper.
2. **Whisper a friend or a recent ally** (2-whisper.png): Friends who are online and the people from Blizzard's Recent Allies list, one tap each.
3. **Talk** (3-listen.png): It listens as soon as you pick. Game sound turns down while you speak.
4. **Check it, then send** (4-review.png): The words appear in about two seconds. Fix anything, then Send, or Retry.
5. **Slash commands too** (5-command.png): Say "slash" and a command. Your addons' commands are matched for you, and Run types it into chat for you.

## Summary (short field)

Voice-to-text chat for the Steam Deck: tap the mic by the chat box, talk, check the text, and send it to any channel, friend or recent ally. Needs the free Chatterdeck voice service on your Deck.

## Description

**Chatterdeck** lets you talk instead of type in WoW: Forever on the **Steam Deck**. Tap the microphone button by the chat box, pick where your message goes, say it, check the text, and send it.

### Before you install: this needs the voice service

The speech-to-text runs on your Steam Deck, outside the game: addons can't use the microphone. **This download is only the addon.** Install the voice service once, in Desktop Mode, with the one-click installer from GitHub:

**https://github.com/yblock/Chatterdeck**

The installer also installs this addon, so on a Deck you don't need this CurseForge download at all; it's here for addon managers and updates. Until the service has answered once, the addon's panel reminds you where to get it.

Chatterdeck is made for SteamOS. It doesn't work on Windows.

### What it does

- **Every channel:** Say, Yell, Party, Raid, Instance, Guild, and your numbered channels.
- **Whispers:** friends who are online (game and Battle.net) and the players from Blizzard's **Recent Allies** list.
- **Instant:** the mic comes on when you tap the button, so you can talk as soon as you pick a channel.
- **You stay in control:** nothing is sent until you tap Send. Fix the text first if it misheard you.
- **Slash commands:** say *"slash reload"* or *"slash dance"* and tap Run. Your addons' commands are matched for you, so *"slash B Z M route log"* comes out as `/bzm route log`.
- **Quiet while you talk:** game sound turns down to 1% and comes back when you're done, without restarting the music.
- **Built for touch:** big buttons, no hover tooltips.

### Private and offline

The speech model ([whisper.cpp](https://github.com/ggml-org/whisper.cpp)) runs on your Deck in a container with no network access. Your voice never leaves the Deck. The microphone is only switched on between the mic button and Done, then put back exactly as it was.

### Safe by design

Chatterdeck only uses the normal addon interface and never reads or changes the game. It types what you said, like any dictation tool, and every message or command needs your tap. Protected game commands (combat commands such as `/cast`, `/use` and `/target`, plus `/logout`, `/quit` and guild management) and Lua commands are never run by voice.

### Commands

- `/chatter test`: check that the addon and the voice service are connected
- `/chatter sound`: keep game sound on while you talk (it turns down by default)
- `/chatter hide`, `/chatter show`: hide or show the mic button

### Questions and bugs

Open an issue on GitHub: https://github.com/yblock/Chatterdeck/issues
