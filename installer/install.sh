#!/bin/bash
# Chatterdeck installer for the Steam Deck (SteamOS).
#
# Installs the WoW addon and the voice service, and starts the service so it
# comes back after every reboot. Run it again at any time to update.
#
#   bash install.sh                  install or update
#   CD_MODEL=small.en bash install.sh   also use the slower, more accurate model
#   CD_GAME_DIR=/path/to/_forever_ bash install.sh   pick the game folder
#   CD_BUILD=1 bash install.sh       build the service here instead of downloading
#
# Nothing here needs root, and SteamOS updates don't undo any of it.

set -uo pipefail

REPO="${CD_REPO:-yblock/Chatterdeck}"
REF="${CD_REF:-main}"
IMAGE="${CD_IMAGE:-ghcr.io/${REPO,,}:latest}"
CONF_DIR="$HOME/.config/chatterdeck"
DATA_DIR="$HOME/.local/share/chatterdeck"
UNIT_DIR="$HOME/.config/systemd/user"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32mok\033[0m  %s\n' "$*"; }
warn() { printf '    \033[33m!!\033[0m  %s\n' "$*"; }
die()  { printf '\n\033[1;31mChatterdeck was not installed: %s\033[0m\n' "$*"; exit 1; }
ask()  { local answer; read -r -p "$1" answer </dev/tty; printf '%s' "$answer"; }

printf '\033[1mChatterdeck installer\033[0m: voice-to-text chat for WoW: Forever on the Steam Deck.\n'

[ "$(id -u)" -ne 0 ] || die "run this as your normal user (deck), not with sudo."
command -v podman >/dev/null || die "podman is missing. It comes with SteamOS 3.5 and later: update SteamOS first."
command -v systemctl >/dev/null || die "systemd is missing; this installer is made for SteamOS."
command -v curl >/dev/null || die "curl is missing."

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------- the game

say "Looking for WoW: Forever"
find_games() {
    local roots=("$HOME/.local/share/Steam/steamapps/compatdata" "$HOME/Games"
                 "$HOME/.local/share/lutris" "$HOME/.var/app")
    local media
    for media in /run/media/*/ /run/media/*/*/; do
        [ -d "${media}steamapps/compatdata" ] && roots+=("${media}steamapps/compatdata")
    done
    local root
    for root in "${roots[@]}"; do
        [ -d "$root" ] || continue
        find "$root" -maxdepth 8 -type d -path "*World of Warcraft/_forever_" 2>/dev/null
    done | while read -r dir; do realpath "$dir"; done | sort -u
}

if [ -n "${CD_GAME_DIR:-}" ]; then
    [ -d "$CD_GAME_DIR" ] || die "CD_GAME_DIR is not a folder: $CD_GAME_DIR"
    GAMES=("$CD_GAME_DIR")
else
    mapfile -t GAMES < <(find_games)
fi
if [ "${#GAMES[@]}" -eq 0 ]; then
    die "WoW: Forever wasn't found. Install it through Battle.net and start it once, then run this again.
If it's somewhere unusual, run: CD_GAME_DIR=\"/path/to/World of Warcraft/_forever_\" bash install.sh"
fi
if [ "${#GAMES[@]}" -gt 1 ]; then
    echo "    WoW: Forever is installed in more than one place:"
    for i in "${!GAMES[@]}"; do echo "      $((i + 1))) ${GAMES[$i]}"; done
    pick="$(ask "    Which one do you play? [1-${#GAMES[@]}] ")"
    [[ "$pick" =~ ^[0-9]+$ ]] && [ "$pick" -ge 1 ] && [ "$pick" -le "${#GAMES[@]}" ] || die "no game folder picked."
    GAME="${GAMES[$((pick - 1))]}"
else
    GAME="${GAMES[0]}"
fi
ok "$GAME"

# ---------------------------------------------------------------- old name

# Chatterdeck was called WhisperDeck until 0.2.0. An install under the old
# name is moved over: its service stopped and removed, its settings and models
# kept. Its addon folder is removed only if it's ours: an unrelated addon by
# another author is also called WhisperDeck.
OLD_UNIT="$UNIT_DIR/whisperdeck.service"
OLD_CONF="$HOME/.config/whisperdeck"
OLD_DATA="$HOME/.local/share/whisperdeck"
if [ -f "$OLD_UNIT" ] || [ -d "$OLD_CONF" ]; then
    say "Moving over from WhisperDeck, this addon's old name"
    # Stopping it puts the microphone back if it was in the middle of a recording.
    systemctl --user disable --now whisperdeck.service >/dev/null 2>&1
    podman rm -f whisperdeck >/dev/null 2>&1
    rm -f "$OLD_UNIT"
    systemctl --user daemon-reload
    systemctl --user reset-failed whisperdeck.service >/dev/null 2>&1
    mkdir -p "$CONF_DIR" "$DATA_DIR/models"
    [ -f "$OLD_CONF/mic-state.txt" ] && mv "$OLD_CONF/mic-state.txt" "$CONF_DIR/"
    [ -f "$OLD_CONF/history.txt" ] && [ ! -f "$CONF_DIR/history.txt" ] && mv "$OLD_CONF/history.txt" "$CONF_DIR/"
    [ -f "$OLD_CONF/whisperdeck.conf" ] && [ ! -f "$CONF_DIR/chatterdeck.conf" ] \
        && mv "$OLD_CONF/whisperdeck.conf" "$CONF_DIR/chatterdeck.conf"
    if [ -d "$OLD_DATA/models" ]; then
        mv -n "$OLD_DATA"/models/* "$DATA_DIR/models/" 2>/dev/null
    fi
    rm -rf "$OLD_CONF" "$OLD_DATA"
    podman images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -i whisperdeck | while read -r image; do
        podman rmi -f "$image" >/dev/null 2>&1
    done
    ok "old service removed; your settings, command history and models kept"
fi
OLD_ADDON="$GAME/Interface/AddOns/WhisperDeck"
if [ -f "$OLD_ADDON/WhisperDeck.toc" ] && grep -q "^## Author: BorkMcGork" "$OLD_ADDON/WhisperDeck.toc" \
        && grep -qi "voice service" "$OLD_ADDON/WhisperDeck.toc"; then
    rm -rf "$OLD_ADDON"
    ok "old WhisperDeck addon folder removed (Chatterdeck replaces it)"
fi

# ---------------------------------------------------------------- the files

say "Getting Chatterdeck"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
if [ -n "$HERE" ] && [ -f "$HERE/../Chatterdeck/Chatterdeck.toc" ] && [ -d "$HERE/../service" ]; then
    SRC="$(cd "$HERE/.." && pwd)"
    ok "using the files next to this installer"
else
    curl -fsSL "https://github.com/$REPO/archive/$REF.tar.gz" | tar -xz -C "$WORK" \
        || die "couldn't download Chatterdeck from GitHub. Check the Deck's internet connection."
    SRC="$(find "$WORK" -mindepth 1 -maxdepth 1 -type d | head -1)"
    ok "downloaded from github.com/$REPO"
fi
[ -f "$SRC/Chatterdeck/Chatterdeck.toc" ] || die "the download didn't contain the addon."

# ---------------------------------------------------------------- the addon

say "Installing the addon"
ADDONS="$GAME/Interface/AddOns"
mkdir -p "$ADDONS"
rm -rf "$ADDONS/Chatterdeck"
cp -r "$SRC/Chatterdeck" "$ADDONS/" || die "couldn't copy the addon into $ADDONS"
ok "$ADDONS/Chatterdeck"

# ---------------------------------------------------------------- the service

say "Getting the voice service (about 300 MB the first time)"
if [ "${CD_BUILD:-0}" = "1" ]; then
    IMAGE="localhost/chatterdeck:latest"
    podman build -t "$IMAGE" "$SRC/service" || die "the service didn't build."
    ok "built here"
elif podman pull "$IMAGE"; then
    ok "$IMAGE"
elif podman image exists "$IMAGE"; then
    warn "couldn't check for a newer service; keeping the one already on this Deck"
else
    warn "couldn't download the service; building it here instead (about 10 minutes)"
    IMAGE="localhost/chatterdeck:latest"
    podman build -t "$IMAGE" "$SRC/service" || die "the service didn't build either."
    ok "built here"
fi

mkdir -p "$CONF_DIR" "$DATA_DIR/models" "$UNIT_DIR"
CONF="$CONF_DIR/chatterdeck.conf"
if [ ! -f "$CONF" ]; then
    cat > "$CONF" <<'EOF'
# Chatterdeck settings. After a change: systemctl --user restart chatterdeck
# base.en is quick. small.en is more accurate but about three times slower;
# get it by running the installer with CD_MODEL=small.en.
WHISPER_MODEL=base.en
WHISPER_THREADS=4
EOF
fi

if [ "${CD_MODEL:-}" = "small.en" ]; then
    say "Getting the more accurate speech model (about 470 MB)"
    if [ ! -f "$DATA_DIR/models/ggml-small.en.bin" ]; then
        curl -fL --progress-bar -o "$DATA_DIR/models/ggml-small.en.bin.part" \
            "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin" \
            && mv "$DATA_DIR/models/ggml-small.en.bin.part" "$DATA_DIR/models/ggml-small.en.bin" \
            || die "couldn't download the model."
    fi
    sed -i 's/^WHISPER_MODEL=.*/WHISPER_MODEL=small.en/' "$CONF"
    ok "small.en"
fi

# run.sh holds what this install found; the .conf holds your choices.
{
    echo '#!/bin/bash'
    echo '# Written by the Chatterdeck installer; run the installer again to change it.'
    printf 'WOW_DIR=%q\n' "$GAME"
    printf 'IMAGE=%q\n' "$IMAGE"
    cat <<'EOF'
set -a
. "$HOME/.config/chatterdeck/chatterdeck.conf"
set +a
exec /usr/bin/podman run --rm --name chatterdeck --replace \
    --userns=keep-id \
    --network=none \
    --log-driver=none \
    --device /dev/uinput \
    -v "/run/user/$(id -u)/pulse/native:/run/pulse/native" \
    -e PULSE_SERVER=unix:/run/pulse/native \
    -v "$WOW_DIR:/wow" \
    -v "$HOME/.config/chatterdeck:/config" \
    -v "$HOME/.local/share/chatterdeck/models:/extra-models:ro" \
    -e WHISPER_MODEL -e WHISPER_THREADS \
    "$IMAGE"
EOF
} > "$CONF_DIR/run.sh"
chmod +x "$CONF_DIR/run.sh"

cat > "$UNIT_DIR/chatterdeck.service" <<'EOF'
[Unit]
Description=Chatterdeck voice-to-chat service for WoW: Forever
After=pipewire-pulse.service

[Service]
ExecStart=%h/.config/chatterdeck/run.sh
ExecStop=/usr/bin/podman stop -t 5 chatterdeck
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target
EOF

say "Starting the voice service"
STARTED="$(date '+%Y-%m-%d %H:%M:%S')"
systemctl --user daemon-reload
systemctl --user enable chatterdeck.service >/dev/null 2>&1
systemctl --user restart chatterdeck.service || die "the service didn't start. See: journalctl --user -u chatterdeck"

READY=0
for _ in $(seq 1 90); do
    if journalctl --user -u chatterdeck --since "$STARTED" --no-pager 2>/dev/null | grep -q " ready$"; then
        READY=1; break
    fi
    sleep 1
done
[ "$READY" = 1 ] && ok "running, and comes back after every reboot" \
    || warn "the service hasn't said it's ready yet. See: journalctl --user -u chatterdeck -f"

# ---------------------------------------------------------------- checks

say "Checking the Deck"
if [ -w /dev/uinput ]; then ok "virtual keyboard allowed"
else warn "the virtual keyboard isn't allowed for this user (/dev/uinput). In Game Mode it usually is; try running this from Game Mode's desktop or reboot."; fi
if command -v pactl >/dev/null && pactl list short sources 2>/dev/null | grep -qi "input"; then ok "microphone found"
else warn "no microphone found"; fi
if pgrep -x Wow.exe >/dev/null 2>&1; then
    warn "WoW is running: exit it fully and start it again to load the addon (a /reload isn't enough for a new addon)."
fi

printf '\n\033[1;32mChatterdeck is installed.\033[0m\n'
cat <<'EOF'

In the game, tap the microphone button left of the chat box, pick where to
send it, and talk. Type /chatter test once to check that everything is connected.

  Settings:   ~/.config/chatterdeck/chatterdeck.conf
  Logs:       journalctl --user -u chatterdeck -f
  Uninstall:  the Chatterdeck uninstaller, or bash uninstall.sh
EOF
