#!/usr/bin/env bash
# Print "<name>\t<path>" for one winning icon file per name, the way the
# Omarchy shell's own AppLibrary resolves app icons — which third-party
# plugins don't get handed. Without it the dock fell back to Qt's themed
# lookup, which can pick a vendor PNG over the icon set's own SVG (and
# hands back image:// URLs nothing can measure).
#
# Precedence: the current Omarchy icon set's rendered files, then the XDG
# icon dirs in order (user first), then /usr/share/pixmaps. Within a dir:
# SVG over PNG, Adwaita/AdwaitaLegacy/hicolor over other themes, the largest
# PNG. Contexts: apps and devices like the shell, plus places/status so the
# Trash resolves too, and mimetypes for the files in folder stacks.
dirs=("${HOME}/.local/state/omarchy/current/icons" "$HOME/.icons" "${XDG_DATA_HOME:-$HOME/.local/share}/icons")
IFS=":" read -ra xdg_dirs <<< "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
for d in "${xdg_dirs[@]}"; do [[ -n $d ]] && dirs+=("$d/icons"); done

{
  [[ -d ${dirs[0]} ]] && find "${dirs[0]}" -maxdepth 1 \( -name "*.svg" -o -name "*.png" \) 2>/dev/null
  echo
  for base in "${dirs[@]:1}"; do
    [[ -d $base ]] && find "$base" \( -path "*/apps/*" -o -path "*/devices/*" -o -path "*/places/*" -o -path "*/status/*" -o -path "*/mimetypes/*" \) \
      \( -name "*.svg" -o -name "*.png" \) -not -name "*-symbolic.*" 2>/dev/null
    echo
  done
  find /usr/share/pixmaps -maxdepth 1 \( -name "*.svg" -o -name "*.png" \) 2>/dev/null
} | awk '
!length { dir++; next }
{
  name = $0; sub(/^.*\//, "", name); sub(/\.[^.]+$/, "", name)
  if (!length(name)) next
  is_png = !/\.svg$/
  tier = ($0 ~ /\/(Adwaita|AdwaitaLegacy|hicolor)\//) ? 0 : ($0 ~ /\/HighContrast\//) ? 2 : 1
  sz = is_png && match($0, /\/[0-9]+x[0-9]+[@\/]/) ? substr($0, RSTART + 1) + 0 : 0
  if (!(name in best)) {
    order[++count] = name
    best[name] = $0; best_png[name] = is_png; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = sz
  } else if (!is_png) {
    if ((best_png[name] && dir <= best_dir[name]) || (dir == best_dir[name] && tier < best_tier[name])) {
      best[name] = $0; best_png[name] = 0; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = 0
    }
  } else if (best_png[name] && (dir < best_dir[name] || (dir == best_dir[name] && (tier < best_tier[name] || (tier == best_tier[name] && sz > best_sz[name]))))) {
    best[name] = $0; best_dir[name] = dir; best_tier[name] = tier; best_sz[name] = sz
  }
}
END { for (i = 1; i <= count; i++) printf "%s\t%s\n", order[i], best[order[i]] }'
