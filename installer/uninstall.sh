#!/bin/bash
# Removes Chatterdeck from a Steam Deck: the voice service, its container
# image, its settings and downloaded models, and the addon from every WoW:
# Forever folder it finds. The microphone is put back the way it was.
# The addon's saved settings inside the game's WTF folder are left alone.

set -uo pipefail
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
CONF_DIR="$HOME/.config/chatterdeck"
DATA_DIR="$HOME/.local/share/chatterdeck"
UNIT="$HOME/.config/systemd/user/chatterdeck.service"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()  { printf '    \033[32mok\033[0m  %s\n' "$*"; }

printf '\033[1mChatterdeck uninstaller\033[0m\n'

say "Stopping the voice service"
systemctl --user disable --now chatterdeck.service >/dev/null 2>&1
podman rm -f chatterdeck >/dev/null 2>&1
rm -f "$UNIT"
systemctl --user daemon-reload
ok "stopped"

# If the service was stopped in the middle of a recording, put the mic back.
STATE="$CONF_DIR/mic-state.txt"
if [ -f "$STATE" ] && command -v pactl >/dev/null; then
    mapfile -t lines < "$STATE"
    source="${lines[0]:-}"; mute="${lines[1]:-}"; volume="${lines[2]:-}"
    if [ -n "$source" ]; then
        # shellcheck disable=SC2086
        [ -n "$volume" ] && pactl set-source-volume "$source" $volume
        pactl set-source-mute "$source" "$([ "$mute" = yes ] && echo 1 || echo 0)"
        ok "microphone put back the way it was"
    fi
fi

say "Removing the service image and settings"
podman images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -i chatterdeck | while read -r image; do
    podman rmi -f "$image" >/dev/null 2>&1 && ok "$image"
done
rm -rf "$CONF_DIR" "$DATA_DIR"
ok "settings and models"

say "Removing the addon"
roots=("$HOME/.local/share/Steam/steamapps/compatdata" "$HOME/Games" "$HOME/.local/share/lutris" "$HOME/.var/app")
for media in /run/media/*/ /run/media/*/*/; do
    [ -d "${media}steamapps/compatdata" ] && roots+=("${media}steamapps/compatdata")
done
for root in "${roots[@]}"; do
    [ -d "$root" ] || continue
    find "$root" -maxdepth 10 -type d -path "*World of Warcraft/_forever_/Interface/AddOns/Chatterdeck" 2>/dev/null
done | sort -u | while read -r addon; do
    rm -rf "$addon" && ok "$addon"
done

printf '\n\033[1;32mChatterdeck is removed.\033[0m Restart WoW if it is running.\n'
