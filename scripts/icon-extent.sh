#!/usr/bin/env bash
# Print how much of its canvas each icon's artwork fills, for the dock's
# automatic icon sizing: one "<path>\t<fill>" line per argument, where fill
# is the painted bounding box's longer side over the canvas's longer side
# (0–1). Transparent padding, which varies wildly between icon sets, is what
# makes one icon look bigger than another at the same box size; the dock
# scales each icon so its artwork, not its canvas, lands at a common size.
#
# Near-transparent pixels (soft shadows, anti-aliasing haze) are ignored so a
# faint glow doesn't count as artwork. Unreadable files print nothing.
for f in "$@"; do
  [[ -f $f ]] || continue
  if [[ $f == *.svg || $f == *.svgz ]]; then
    in=(-background none -density 192 "$f" -resize 256x256)
  else
    in=(-background none "$f")
  fi
  read -r w h W H < <(magick "${in[@]}" -alpha extract -threshold 12% \
    -trim -format "%w %h %W %H\n" info: 2>/dev/null) || continue
  [[ -n $W && $W -gt 0 ]] || continue
  awk -v f="$f" -v w="$w" -v h="$h" -v W="$W" -v H="$H" 'BEGIN {
    a = (w > h ? w : h); c = (W > H ? W : H)
    printf "%s\t%.4f\n", f, a / c
  }'
done
