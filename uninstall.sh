#!/bin/bash
#
# Remove everything install.sh put in place.
#
# Only symlinks that point back into this checkout are removed, so a plugin
# directory or configurator you installed some other way is left alone. The
# hyprland.lua require is removed only if it is Hangar's own hypr.hangar line
# and ~/.config/hypr/hangar.lua was Hangar's link; any other import, such as
# another dock's hypr.dock, is never touched. Your Hangar settings in
# shell.json are kept unless you pass --purge-config.
#
# Usage: ./uninstall.sh [--purge-config]

set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CFG="$HOME/.config/omarchy/shell.json"
HYPRLAND_LUA="$HOME/.config/hypr/hyprland.lua"
STAMP="$(date +%s)"

PURGE_CONFIG=false
for arg in "$@"; do
  case "$arg" in
    --purge-config) PURGE_CONFIG=true ;;
    -h | --help)
      sed -n '2,12p' "${BASH_SOURCE[0]}" | sed 's/^#\s\?//'
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

ok() { printf '\033[32m ✓\033[0m %s\n' "$1"; }
warn() { printf '\033[33m !\033[0m %s\n' "$1" >&2; }

REPO_REAL="$(readlink -f "$REPO")"

# True when $1 is a symlink into this checkout (dangling ones included). A
# sibling directory that merely shares the prefix does not count.
owned() {
  [[ -L $1 ]] || return 1
  local target
  target="$(readlink -m "$1")"
  [[ $target == "$REPO_REAL" || $target == "$REPO_REAL"/* ]]
}

# Returns 0 when $1 is gone afterwards (removed, or never there).
unlink_ours() {
  local dest=$1
  if owned "$dest"; then
    rm -f "$dest"
    ok "removed ${dest/#$HOME/\~}"
  elif [[ -e $dest || -L $dest ]]; then
    warn "${dest/#$HOME/\~} is not a link into this repo — left in place."
    return 1
  fi
}

unlink_ours "$HOME/.config/omarchy/plugins/thecalamityjoe87.hangar" || true
unlink_ours "$HOME/.local/bin/omarchy-hangar-config" || true
HYPR_GONE=true
unlink_ours "$HOME/.config/hypr/hangar.lua" || HYPR_GONE=false

# Only Hangar's own require goes, and only once its hangar.lua link is gone:
# if something else now provides ~/.config/hypr/hangar.lua, the import may be
# serving it. The comment line is dropped only when it is the installer's.
HANGAR_REQUIRE='^pcall\(require, "hypr\.hangar"\)( -- Hangar)?$'
if [[ -f $HYPRLAND_LUA ]] && grep -qE "$HANGAR_REQUIRE" "$HYPRLAND_LUA"; then
  if $HYPR_GONE; then
    cp "$HYPRLAND_LUA" "$HYPRLAND_LUA.bak.$STAMP"
    sed -i -E '/^-- Blur and layer rules for Hangar \(added by its install\.sh\)\.$/d' "$HYPRLAND_LUA"
    sed -i -E "/$HANGAR_REQUIRE/d" "$HYPRLAND_LUA"
    ok "removed the hypr.hangar require (backup: hyprland.lua.bak.$STAMP)"
  else
    warn "kept the hypr.hangar require: ~/.config/hypr/hangar.lua is not Hangar's link."
  fi
fi

# The entry goes through the configurator, which removes it with the
# shell's own setPluginEnabled while the shell runs, so the shell stays the
# only writer of shell.json; with no shell running it edits the file itself.
if $PURGE_CONFIG && [[ -f $CFG ]]; then
  cp "$CFG" "$CFG.bak.$STAMP"
  if "$REPO/bin/omarchy-hangar-config" remove-entry >/dev/null; then
    ok "removed the dock entry from shell.json (backup: shell.json.bak.$STAMP)"
  else
    warn "could not remove the dock entry — shell.json left unchanged."
  fi
elif [[ -f $CFG ]]; then
  ok "kept your dock settings in shell.json (pass --purge-config to drop them)"
fi

command -v omarchy-shell >/dev/null 2>&1 && { omarchy-shell -q shell rescanPlugins || true; }
if command -v hyprctl >/dev/null 2>&1 && [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
  hyprctl reload >/dev/null || true
fi

echo
echo "Uninstalled. This checkout is untouched — ./install.sh puts it all back."
