# Changelog

## 0.2.2

- Fixed: pressing Enter to send a message you had checked gave an "Interface
  action failed because of an AddOn" error, and the message was never sent.
- If the game ever refuses a message, the panel now stays open with your text
  and says so, instead of closing as if it had been sent.

## 0.2.1

- Chatterdeck is now on Wago Addons, and the Wago app recognizes it. Nothing else changed.

## 0.2.0

- **WhisperDeck is now Chatterdeck.** The old name was already taken on
  CurseForge by an unrelated addon, and both would have installed into the
  same folder.
- The command is now `/chatter` (or `/chatterdeck`); `/wd` is gone.
- The installer moves an old WhisperDeck install over: it removes the old
  service and addon folder (only this addon's, never the other WhisperDeck)
  and keeps your settings, command history and downloaded models.
- The GitHub repository is now github.com/yblock/Chatterdeck; the old address
  forwards there.

## 0.1.2

- Until the voice service has answered once, the channel picker says the
  addon needs it, with where to get it (for anyone who installs the addon by
  itself, for example from CurseForge).
- An icon for the game's addon list.

## 0.1.1

- The voice service is now downloaded ready-made (about 350 MB) instead of
  being built on the Deck, so installing takes a couple of minutes instead of
  about ten.
- The panel now always draws above the chat window. With the controller
  interface on, the chat box's text used to show through it.
- The panel's background is solid.
- If the service can't be downloaded, the installer keeps the one already on
  the Deck instead of building a new one.
- README: screenshots of each step.
- New tagline: voice-to-text chat for WoW: Forever on the Steam Deck.

## 0.1.0

- First release: the mic button by the chat box, picking where a message goes
  (Say, Yell, Party, Raid, Instance, Guild, numbered channels, or a whisper to
  an online friend or a recent ally), listening, checking the text, and
  sending it.
- Spoken slash commands ("slash reload"), matched to the commands your game
  and addons really have. Protected commands (combat, /logout, /quit, guild
  management) and Lua commands are never run by voice.
- Offline speech-to-text with whisper.cpp in a container, a one-file
  installer and an uninstaller.
