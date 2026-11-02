#!/usr/bin/env bash
# (Re)start the app dock: auto-hidden at the bottom of the leftmost monitor,
# shows pinned + running apps. Move the mouse to the bottom edge to reveal it.
# Right-click an app in the dock to pin/unpin it (stored in ~/.cache/nwg-dock-pinned).
#
# Called from hyprland.lua at startup and by load_theme.sh after a theme
# change (the dock doesn't live-reload its CSS).

DOCK_OUTPUT="DP-6"

# Seed some pinned apps the first time
PINNED="$HOME/.cache/nwg-dock-pinned"
if [[ ! -e "$PINNED" ]]; then
    mkdir -p "$(dirname "$PINNED")"
    printf '%s\n' kitty firefox org.kde.dolphin obsidian discord steam spotify > "$PINNED"
fi

pkill -x nwg-dock-hyprlan 2>/dev/null   # process name is truncated to 15 chars
pkill -x nwg-dock-hyprland 2>/dev/null
sleep 0.3

setsid nwg-dock-hyprland \
    -d \
    -o "$DOCK_OUTPUT" \
    -p bottom \
    -i 44 \
    -mb 10 \
    -hd 20 \
    -iw special \
    -c "wofi --show drun -I" \
    >/dev/null 2>&1 &
