#!/bin/bash
# Bring a minimized window back instead of showing special:minimized.
#
# Omarchy minimizes by moving a window to the special workspace
# "minimized". Focusing it there (a dock click, an app raising itself, the
# shell restarting) makes Hyprland open that whole workspace as an overlay,
# which has no floating mode, so everything tiles and can't be minimized.
# Like omarchy.dock's restore, move the focused window back to the
# monitor's real workspace and close the overlay.
#
# Usage: restore-minimized.sh <monitor-name>
set -u
mon=${1:-}
[[ $mon =~ ^[A-Za-z0-9._-]+$ ]] || exit 1

sleep 0.05   # let focus settle on the window that opened the overlay
read -r addr wsname < <(hyprctl activewindow -j | jq -r '"\(.address // "") \(.workspace.name // "")"')
ws=$(hyprctl monitors -j | jq -r --arg m "$mon" '.[] | select(.name == $m) | .activeWorkspace.id')
[[ $ws =~ ^[0-9]+$ ]] || exit 0

if [[ $wsname == special:minimized && $addr =~ ^0x[0-9a-fA-F]+$ ]]; then
  w="address:$addr"
  hyprctl dispatch "hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"1\", window = \"$w\" })" >/dev/null
  hyprctl dispatch "hl.dsp.window.move({ workspace = \"$ws\", follow = false, window = \"$w\" })" >/dev/null
  hyprctl dispatch "hl.dsp.focus({ window = \"$w\" })" >/dev/null
  hyprctl dispatch "hl.dsp.window.alter_zorder({ mode = \"top\", window = \"$w\" })" >/dev/null
  (sleep 0.4; hyprctl dispatch "hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"unset\", window = \"$w\" })" >/dev/null) &
fi

# Whatever else is still minimized stays hidden.
if hyprctl monitors -j | jq -e --arg m "$mon" '.[] | select(.name == $m) | .specialWorkspace.name == "special:minimized"' >/dev/null; then
  hyprctl dispatch 'hl.dsp.workspace.toggle_special("minimized")' >/dev/null
fi
