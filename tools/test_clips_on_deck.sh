#!/bin/bash
# Runs the spoken test clips through the voice service running on a Steam Deck
# and prints what it made of each, with the time it took.
#   bash tools/test_clips_on_deck.sh deck@<your-deck-address>
set -euo pipefail
HOST="${1:?usage: test_clips_on_deck.sh deck@<your-deck-address>}"
cd "$(dirname "$0")"
tar -cf - clips | ssh "$HOST" 'rm -rf /tmp/chatter-clips && mkdir /tmp/chatter-clips && tar -C /tmp/chatter-clips -xf - &&
podman cp /tmp/chatter-clips/clips chatterdeck:/tmp/ &&
podman exec -w /app chatterdeck python3 -c "
import glob, os, time, wave
import chatterdeckd as w
from commands import Commands
w.COMMANDS = Commands(\"/wow\", \"/tmp\"); w.COMMANDS.refresh(force=True)
w.log = lambda *a: None
for f in sorted(glob.glob(\"/tmp/clips/*.wav\")):
    t = time.time(); text, said = w.transcribe(wave.open(f).readframes(10**7))
    print(f\"{os.path.basename(f):12} {text!r:28} {time.time() - t:.2f} s\")
"'
