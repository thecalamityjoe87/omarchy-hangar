#!/bin/bash
#
# Install the thecalamityjoe87.hangar Omarchy shell plugin from this repo.
#
# Everything is deployed as a symlink back into this checkout, so the repo
# stays the single source of truth: edit here, commit here, and the live
# desktop follows. The one exception is shell.json, which is shared with the
# rest of the shell and so gets a merged entry rather than a link.
#
# Safe to re-run. Existing real files are backed up before being replaced,
# and an existing dock entry in shell.json is left alone unless you pass
# --replace-config.
#
# Usage: ./install.sh [--replace-config] [--dry-run]

set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CFG="$HOME/.config/omarchy/shell.json"
PLUGIN_DEST="$HOME/.config/omarchy/plugins/thecalamityjoe87.hangar"
BIN_DEST="$HOME/.local/bin/omarchy-hangar-config"
HYPR_DEST="$HOME/.config/hypr/hangar.lua"
HYPRLAND_LUA="$HOME/.config/hypr/hyprland.lua"
REQUIRE_LINE='pcall(require, "hypr.hangar") -- Hangar'
OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
STAMP="$(date +%s)"

REPLACE_CONFIG=false
DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --replace-config) REPLACE_CONFIG=true ;;
    --dry-run) DRY_RUN=true ;;
    -h | --help)
      sed -n '2,17p' "${BASH_SOURCE[0]}" | sed 's/^#\s\?//'
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

# ----------------------------------------------------------------- plumbing

info() { printf '\033[36m::\033[0m %s\n' "$1"; }
ok() { printf '\033[32m ✓\033[0m %s\n' "$1"; }
warn() { printf '\033[33m !\033[0m %s\n' "$1" >&2; }
die() {
  printf '\033[31m ✗\033[0m %s\n' "$1" >&2
  exit 1
}

run() {
  if $DRY_RUN; then
    printf '   would run: %s\n' "$*"
  else
    "$@"
  fi
}

# Point $2 at $1, moving anything real that is already there out of the way.
# A link that already resolves to the right place is left untouched so the
# script stays quiet on re-runs.
link() {
  local src=$1 dest=$2

  if [[ -L $dest ]]; then
    if [[ "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
      ok "${dest/#$HOME/\~} already linked"
      return
    fi
    run rm -f "$dest"
  elif [[ -e $dest ]]; then
    run mv "$dest" "$dest.bak.$STAMP"
    warn "moved existing ${dest##*/} aside to ${dest##*/}.bak.$STAMP"
  fi

  run mkdir -p "$(dirname -- "$dest")"
  run ln -sfn "$src" "$dest"
  ok "${dest/#$HOME/\~} → ${src/#$HOME/\~}"
}

# ------------------------------------------------------------ prerequisites

command -v jq >/dev/null 2>&1 || die "jq is required but not installed."
command -v gum >/dev/null 2>&1 || warn "gum is not installed — omarchy-hangar-config needs it (omarchy pkg add gum)."
command -v inotifywait >/dev/null 2>&1 || warn "inotify-tools is not installed — scripts/dev-watch.sh needs it."
[[ -d $OMARCHY_PATH ]] || warn "$OMARCHY_PATH not found — is this an Omarchy system?"

# ------------------------------------------------------------------- files

info "Linking plugin, configurator, and Hyprland settings"
link "$REPO" "$PLUGIN_DEST"
# Earlier ids and file names: rdf.dock (Robin Fuller's original, before
# 2.5.0) and thecalamityjoe87.dock (before 2.7.0, when the fork became
# Hangar). Drop old links that point into this checkout, or the shell would
# load the dock twice and stale links would linger.
for OLD_DEST in \
  "$HOME/.config/omarchy/plugins/rdf.dock" \
  "$HOME/.config/omarchy/plugins/thecalamityjoe87.dock" \
  "$HOME/.local/bin/omarchy-dock-config" \
  "$HOME/.config/hypr/dock.lua"; do
  if [[ -L $OLD_DEST && "$(readlink -m "$OLD_DEST")" == "$(readlink -f "$REPO")"* ]]; then
    run rm -f "$OLD_DEST"
    ok "removed the old ${OLD_DEST/#$HOME/\~} link"
  fi
done
link "$REPO/bin/omarchy-hangar-config" "$BIN_DEST"
link "$REPO/hypr/hangar.lua" "$HYPR_DEST"

case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) warn "~/.local/bin is not on PATH — omarchy-hangar-config will not be callable by name." ;;
esac

# ------------------------------------------------------- hyprland.lua wiring
#
# pcall keeps a missing hangar.lua from taking the whole Hyprland config down
# with it, so removing this checkout degrades to "no blur" rather than "no
# window manager config".

info "Wiring hypr/hangar.lua into hyprland.lua"
if [[ ! -f $HYPRLAND_LUA ]]; then
  warn "$HYPRLAND_LUA not found — add '$REQUIRE_LINE' to your Hyprland config by hand."
elif grep -qF 'require, "hypr.hangar")' "$HYPRLAND_LUA"; then
  ok "hyprland.lua already requires hypr.hangar"
elif grep -qF 'require, "hypr.dock")' "$HYPRLAND_LUA"; then
  # Installed before 2.7.0, when the file was hypr/dock.lua.
  if $DRY_RUN; then
    printf '   would point the hypr.dock require in hyprland.lua at hypr.hangar\n'
  else
    cp "$HYPRLAND_LUA" "$HYPRLAND_LUA.bak.$STAMP"
    sed -i 's/require, "hypr\.dock")/require, "hypr.hangar")/' "$HYPRLAND_LUA"
    ok "pointed the hypr.dock require at hypr.hangar (backup: hyprland.lua.bak.$STAMP)"
  fi
elif $DRY_RUN; then
  printf '   would append to hyprland.lua: %s\n' "$REQUIRE_LINE"
else
  cp "$HYPRLAND_LUA" "$HYPRLAND_LUA.bak.$STAMP"
  printf '\n-- Blur and layer rules for the dock (see the Hangar repo).\n%s\n' \
    "$REQUIRE_LINE" >>"$HYPRLAND_LUA"
  ok "appended require to hyprland.lua (backup: hyprland.lua.bak.$STAMP)"
fi

# --------------------------------------------------------------- shell.json
#
# shell.json belongs to the whole shell, not just the dock, so it is merged
# rather than linked. The write is staged in a temp file and only swapped in
# once jq confirms the result still parses and still holds a dock entry: a
# broken shell.json costs the entire bar, not just this plugin.

info "Seeding the dock entry in shell.json"
CREATED_CFG=false
if [[ ! -f $CFG ]]; then
  if $DRY_RUN; then
    printf '   would create %s from Omarchy defaults\n' "$CFG"
  else
    CREATED_CFG=true
    mkdir -p "$(dirname -- "$CFG")"
    if [[ -f "$OMARCHY_PATH/config/omarchy/shell.json" ]]; then
      cp "$OMARCHY_PATH/config/omarchy/shell.json" "$CFG"
    else
      echo '{"plugins":[]}' >"$CFG"
    fi
    ok "created shell.json from defaults"
  fi
fi

# Carry settings over from an older id (rdf.dock, then thecalamityjoe87.dock),
# unless an entry under the new id already exists.
for OLD_ID in thecalamityjoe87.dock rdf.dock; do
  if [[ -f $CFG ]] && ! $DRY_RUN &&
    jq -e --arg old "$OLD_ID" '.plugins[]? | select(.id==$old)' "$CFG" >/dev/null 2>&1 &&
    ! jq -e '.plugins[]? | select(.id=="thecalamityjoe87.hangar")' "$CFG" >/dev/null 2>&1; then
    tmp=$(mktemp "$CFG.XXXXXX") || die "could not stage a shell.json update."
    if jq --arg old "$OLD_ID" '.plugins |= map(if .id == $old then .id = "thecalamityjoe87.hangar" else . end)' \
      "$CFG" >"$tmp" 2>/dev/null && jq -e . "$tmp" >/dev/null 2>&1; then
      cp "$CFG" "$CFG.bak.$STAMP"
      mv "$tmp" "$CFG"
      ok "renamed the $OLD_ID entry in shell.json to thecalamityjoe87.hangar (backup: shell.json.bak.$STAMP)"
    else
      rm -f "$tmp"
      warn "could not rename the $OLD_ID entry in shell.json — rename its id by hand."
    fi
  fi
done

seed_config() {
  local tmp
  tmp=$(mktemp "$CFG.XXXXXX") || die "could not stage a shell.json update."

  if ! jq --slurpfile dock "$REPO/config/shell.dock.json" \
    '.plugins = ((.plugins // []) | map(select(.id != "thecalamityjoe87.hangar")) + $dock)' \
    "$CFG" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    die "failed to merge the dock entry — shell.json is unchanged."
  fi

  if ! jq -e '.plugins[] | select(.id=="thecalamityjoe87.hangar") | .id' "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    die "merge dropped the dock entry — shell.json is unchanged."
  fi

  # Nothing to preserve when this run created the file a moment ago.
  $CREATED_CFG || cp "$CFG" "$CFG.bak.$STAMP"
  mv "$tmp" "$CFG"
}

backup_note() { $CREATED_CFG || printf ' (backup: shell.json.bak.%s)' "$STAMP"; }

if $DRY_RUN; then
  printf '   would seed or keep the thecalamityjoe87.hangar entry in shell.json\n'
elif jq -e '.plugins[]? | select(.id=="thecalamityjoe87.hangar")' "$CFG" >/dev/null 2>&1; then
  if $REPLACE_CONFIG; then
    seed_config
    ok "replaced the dock entry with this repo's defaults$(backup_note)"
  else
    ok "kept your existing dock entry (pass --replace-config to reset it to defaults)"
  fi
else
  seed_config
  ok "seeded the default dock entry$(backup_note)"
fi

# ------------------------------------------------------------------- reload

if ! $DRY_RUN; then
  info "Reloading"
  if command -v omarchy-shell >/dev/null 2>&1; then
    omarchy-shell -q shell rescanPlugins && ok "shell rescanned plugins" ||
      warn "could not reach the shell — run 'omarchy restart shell' when it is up."
  fi
  if command -v hyprctl >/dev/null 2>&1 && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
    hyprctl reload >/dev/null && ok "hyprland reloaded"
    errors=$(hyprctl configerrors 2>/dev/null)
    [[ $errors == "no errors" || -z $errors ]] || warn "hyprctl configerrors: $errors"
  fi
fi

cat <<EOF

Done. Hover the bottom edge of the screen to reveal Hangar.

  Configure it:  omarchy-hangar-config      (or right-click the dock)
  Live editing:  ./scripts/dev-watch.sh   (reloads the shell as you edit)
  Remove it:     ./uninstall.sh
EOF
