#!/bin/bash
#
# Install the thecalamityjoe87.hangar Omarchy shell plugin from this repo.
#
# Everything is deployed as a symlink back into this checkout, so the repo
# stays the single source of truth: edit here, commit here, and the live
# desktop follows. The one exception is shell.json, which is shared with the
# rest of the shell and so gets a merged entry rather than a link.
#
# Safe to re-run. Only files and entries Hangar owns are changed on its own:
# links into this checkout, the hypr.hangar require it adds, and its own
# shell.json entry. Anything else already in the way is left alone with a
# warning unless you pass --force, which moves it aside to a .bak file.
# Settings and imports from an older install (rdf.dock or
# thecalamityjoe87.dock) are only carried over with --migrate.
#
# Usage: ./install.sh [--migrate] [--replace-config] [--force] [--dry-run]
#
#   --migrate         copy settings from an older dock entry in shell.json,
#                     and drop this checkout's old hypr.dock require
#   --replace-config  reset Hangar's shell.json entry to this repo's defaults
#   --force           move files or links Hangar does not own out of the way
#   --dry-run         show the plan without changing anything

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
MIGRATE=false
FORCE=false
for arg in "$@"; do
  case "$arg" in
    --replace-config) REPLACE_CONFIG=true ;;
    --dry-run) DRY_RUN=true ;;
    --migrate) MIGRATE=true ;;
    --force) FORCE=true ;;
    -h | --help)
      sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^#\s\?//'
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

REPO_REAL="$(readlink -f "$REPO")"

# Copy $1 to $1.bak.$STAMP before its first edit in this run. Later edits in
# the same run keep that first copy, so the backup is always the original.
backup_once() {
  [[ -e "$1.bak.$STAMP" ]] || cp "$1" "$1.bak.$STAMP"
}

# True when $1 is a symlink into this checkout (dangling ones included), so
# Hangar put it there. A sibling directory that merely shares the prefix,
# such as ...hangar-old, does not count.
owned() {
  [[ -L $1 ]] || return 1
  local target
  target="$(readlink -m "$1")"
  [[ $target == "$REPO_REAL" || $target == "$REPO_REAL"/* ]]
}

# Point $2 at $1. Something already there that resolves to $1 (including
# this checkout itself, when it was cloned straight into the plugins
# folder) is left untouched; a stale link into this checkout is replaced.
# Anything else belongs to someone else: it is kept, with a warning, unless
# --force moves it aside to a .bak file. Returns 1 when it skipped.
link() {
  local src=$1 dest=$2

  if [[ -e $dest || -L $dest ]] && [[ "$(readlink -m "$dest")" == "$(readlink -f "$src")" ]]; then
    ok "${dest/#$HOME/\~} already in place"
    return 0
  fi

  if owned "$dest"; then
    run rm -f "$dest"
  elif [[ -e $dest || -L $dest ]]; then
    if ! $FORCE; then
      warn "${dest/#$HOME/\~} exists and is not Hangar's; left in place (pass --force to move it aside)."
      return 1
    fi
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
link "$REPO" "$PLUGIN_DEST" ||
  die "the plugin folder is taken by something else; Hangar was not installed."

# Earlier ids and file names: rdf.dock (Robin Fuller's original, before
# 2.5.0) and thecalamityjoe87.dock (before 2.7.0, when the fork became
# Hangar). Only links into this checkout are removed: a copy of the original
# dock installed on its own keeps its links. The old hypr/dock.lua link is
# what proves a hypr.dock require is Hangar's, so it stays until --migrate
# removes the two together (dangling, it is harmless).
OLD_HYPR_OWNED=false
owned "$HOME/.config/hypr/dock.lua" && OLD_HYPR_OWNED=true
OLD_DESTS=(
  "$HOME/.config/omarchy/plugins/rdf.dock"
  "$HOME/.config/omarchy/plugins/thecalamityjoe87.dock"
  "$HOME/.local/bin/omarchy-dock-config"
)
$MIGRATE && OLD_DESTS+=("$HOME/.config/hypr/dock.lua")
for OLD_DEST in "${OLD_DESTS[@]}"; do
  if owned "$OLD_DEST"; then
    run rm -f "$OLD_DEST"
    ok "removed the old ${OLD_DEST/#$HOME/\~} link"
  fi
done
link "$REPO/bin/omarchy-hangar-config" "$BIN_DEST" || true
HYPR_LINKED=true
link "$REPO/hypr/hangar.lua" "$HYPR_DEST" || HYPR_LINKED=false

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

# A hypr.dock require is only Hangar's to remove when ~/.config/hypr/dock.lua
# was a link into this checkout; otherwise it belongs to another dock. Even
# then it is only removed with --migrate. Left behind it is harmless: pcall
# swallows the missing module.
if [[ -f $HYPRLAND_LUA ]] && grep -qE '^pcall\(require, "hypr\.dock"\)' "$HYPRLAND_LUA"; then
  if ! $OLD_HYPR_OWNED; then
    ok "left the hypr.dock require in hyprland.lua alone (it is not Hangar's)"
  elif ! $MIGRATE; then
    warn "hyprland.lua still requires this checkout's old hypr.dock; pass --migrate to remove it."
  elif $DRY_RUN; then
    printf '   would remove the old hypr.dock require from hyprland.lua\n'
  else
    backup_once "$HYPRLAND_LUA"
    sed -i -E '/^-- Blur and layer rules for the dock \(see the OmarchyDock repo\)\.$/d; /^pcall\(require, "hypr\.dock"\)( -- OmarchyDock)?$/d' "$HYPRLAND_LUA"
    ok "removed the old hypr.dock require (backup: hyprland.lua.bak.$STAMP)"
  fi
fi

if ! $HYPR_LINKED; then
  warn "skipped the hypr.hangar require: ~/.config/hypr/hangar.lua is not Hangar's."
elif [[ ! -f $HYPRLAND_LUA ]]; then
  warn "$HYPRLAND_LUA not found — add '$REQUIRE_LINE' to your Hyprland config by hand."
elif grep -qF 'require, "hypr.hangar")' "$HYPRLAND_LUA"; then
  ok "hyprland.lua already requires hypr.hangar"
elif $DRY_RUN; then
  printf '   would append to hyprland.lua: %s\n' "$REQUIRE_LINE"
else
  backup_once "$HYPRLAND_LUA"
  printf '\n-- Blur and layer rules for Hangar (added by its install.sh).\n%s\n' \
    "$REQUIRE_LINE" >>"$HYPRLAND_LUA"
  ok "appended require to hyprland.lua (backup: hyprland.lua.bak.$STAMP)"
fi

# --------------------------------------------------------------- shell.json
#
# shell.json belongs to the whole shell, so Hangar's entry is never written
# into it here. bin/omarchy-hangar-config replace-entry does it: while the
# shell runs, through the shell's own settings writer (it creates the entry
# with enablePlugin and saves it with the dock's saveEntry IPC, which calls
# updateEntryInline), so the shell stays the file's only writer. With no
# shell running it writes the file atomically itself.

info "Seeding the dock entry in shell.json"
CONFIGURATOR="$REPO/bin/omarchy-hangar-config"
# up, down or unknown: a shell that is running but not answering is
# unknown, and then shell.json is not touched at all.
SHELL_STATE=$("$CONFIGURATOR" shell-state)
SHELL_UP=false
[[ $SHELL_STATE == up ]] && SHELL_UP=true
if [[ $SHELL_STATE == unknown ]] && ! $DRY_RUN; then
  die "the shell is running but not answering, so shell.json was left as it is. Run ./install.sh again in a moment."
fi

CREATED_CFG=false
if [[ ! -f $CFG ]]; then
  CREATED_CFG=true
  if $DRY_RUN; then
    printf '   would create %s\n' "$CFG"
  elif $SHELL_UP; then
    : # the shell writes the file itself when it creates Hangar's entry
  else
    # Known down (unknown stopped above), but a shell starting now may
    # create the file too. Build it aside and publish it with link(2),
    # which fails rather than replace a file that appeared meanwhile.
    mkdir -p "$(dirname -- "$CFG")"
    NEW_CFG=$(mktemp "$CFG.XXXXXX")
    if [[ -f "$OMARCHY_PATH/config/omarchy/shell.json" ]]; then
      cat "$OMARCHY_PATH/config/omarchy/shell.json" >"$NEW_CFG"
    else
      echo '{"plugins":[]}' >"$NEW_CFG"
    fi
    # mktemp creates 0600; give it the mode a plain new file would get.
    chmod "$(printf '%o' $((0666 & ~$(umask))))" "$NEW_CFG"
    if ln -- "$NEW_CFG" "$CFG" 2>/dev/null; then
      ok "created shell.json from defaults"
    elif [[ -e $CFG ]]; then
      CREATED_CFG=false
      ok "shell.json appeared meanwhile; keeping it"
    else
      rm -f -- "$NEW_CFG"
      die "could not create $CFG"
    fi
    rm -f -- "$NEW_CFG"
  fi
fi

# The shell has to know the plugin before its entry is written.
if $SHELL_UP && ! $DRY_RUN; then
  omarchy-shell -q shell rescanPlugins || true
fi

# Store $1 as Hangar's whole entry, backing shell.json up first.
save_entry() {
  [[ -f $CFG ]] && ! $CREATED_CFG && backup_once "$CFG"
  "$CONFIGURATOR" replace-entry "$1" >/dev/null
}

backup_note() { $CREATED_CFG || printf ' (backup: shell.json.bak.%s)' "$STAMP"; }

# Settings from an older id are carried over only with --migrate, and are
# copied, not moved: rdf.dock is Robin Fuller's original plugin and may
# still be installed on its own, and an old entry left behind is harmless.
OLD_ID=""
for id in thecalamityjoe87.dock rdf.dock; do
  if [[ -f $CFG ]] && jq -e --arg old "$id" '.plugins[]? | select(.id==$old)' "$CFG" >/dev/null 2>&1; then
    OLD_ID=$id
    break
  fi
done
HAS_ENTRY=false
[[ -f $CFG ]] && jq -e '.plugins[]? | select(.id=="thecalamityjoe87.hangar")' "$CFG" >/dev/null 2>&1 && HAS_ENTRY=true

if [[ -n $OLD_ID ]] && ! $HAS_ENTRY && $MIGRATE; then
  if $DRY_RUN; then
    printf '   would copy the %s entry in shell.json to thecalamityjoe87.hangar\n' "$OLD_ID"
  elif save_entry "$(jq -c --arg old "$OLD_ID" 'first(.plugins[] | select(.id == $old))' "$CFG")"; then
    ok "copied your $OLD_ID settings to thecalamityjoe87.hangar$(backup_note)"
  else
    warn "could not copy the $OLD_ID settings — Hangar's entry is unchanged."
  fi
elif [[ -n $OLD_ID ]] && ! $HAS_ENTRY && ! $REPLACE_CONFIG; then
  warn "shell.json has settings under $OLD_ID. Re-run with --migrate to copy them to Hangar, or with --replace-config to start from defaults."
elif $HAS_ENTRY && ! $REPLACE_CONFIG; then
  ok "kept your existing dock entry (pass --replace-config to reset it to defaults)"
elif $DRY_RUN; then
  printf '   would seed the thecalamityjoe87.hangar entry in shell.json with defaults\n'
elif save_entry "$(jq -c . "$REPO/config/shell.dock.json")"; then
  if $HAS_ENTRY; then
    ok "replaced the dock entry with this repo's defaults$(backup_note)"
  else
    ok "seeded the default dock entry$(backup_note)"
  fi
else
  die "could not write Hangar's entry — see the message above."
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
