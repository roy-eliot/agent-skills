#!/usr/bin/env bash
# Portable image helper for ticket attachments and evidence screenshots (macOS or Linux).
# usage: img.sh frames <in.gif> <out_dir> [every_seconds=3]   # one PNG every N seconds, max 1400px
#        img.sh shrink <in.png> <out.png> [max_px=1400]       # downscale before viewing or uploading
# Backends, first available wins: ffmpeg, ImageMagick, python3+Pillow, macOS (swift ImageIO / sips).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
have() { command -v "$1" >/dev/null 2>&1; }
# -E plus dropping sys.path[0] keeps the cwd and PYTHON* vars out of imports but, unlike -I, still sees a user-site Pillow.
py() { python3 -E "$@"; }
pil() { py -c 'import sys; del sys.path[0]; import PIL' >/dev/null 2>&1; }
darwin() { [ "$(uname)" = Darwin ]; }
die() { echo "img.sh: $*" >&2; exit 1; }
# Fit inside max x max, never enlarge (sips -Z alone would upscale small images).
fit_sips() { # fit_sips <in> <out> <max>
  local dims w h
  dims=$(sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/ {print $2}')
  w=${dims%%$'\n'*} h=${dims##*$'\n'}
  if [ "$w" -gt "$3" ] || [ "$h" -gt "$3" ]; then sips -Z "$3" "$1" --out "$2" >/dev/null
  elif [ "$1" != "$2" ]; then cp "$1" "$2"; fi
}
fit_ff() { echo "scale='min($1,iw)':'min($1,ih)':force_original_aspect_ratio=decrease"; }

cmd=${1:-}; shift || true
case $cmd in
frames)
  [ $# -ge 2 ] || die "usage: img.sh frames <in.gif> <out_dir> [every_seconds]"
  in=$1 out=$2 every=${3:-3} max=1400
  mkdir -p "$out"
  rm -f "$out"/f[0-9][0-9][0-9][0-9]_*.png  # drop frames from an earlier run so intervals don't mix
  if have ffmpeg; then
    ffmpeg -loglevel error -y -i "$in" -vf "fps=1/$every,$(fit_ff $max)" "$out/f%04d.png"
    k=0  # rename to the f<idx>_<t>s.png scheme the other backends use
    for f in "$out"/f[0-9][0-9][0-9][0-9].png; do
      [ -e "$f" ] || continue
      mv "$f" "$out/$(awk -v k=$k -v e="$every" 'BEGIN { printf "f%04d_%06.1fs.png", k, k * e }')"
      k=$((k + 1))
    done
    # fps sampling can skip the final frame; -update 1 keeps overwriting one file, so the last frame wins.
    ffmpeg -loglevel error -y -i "$in" -vf "$(fit_ff $max)" -update 1 "$out/f9999_end.png"
    echo "saved=$((k + 1)) (times are approximate; f9999_end.png is the last frame)"
  elif pil; then
    py - "$in" "$out" "$every" "$max" <<'PY'
import sys
del sys.path[0]
from PIL import Image, ImageSequence
src, out, every, mx = sys.argv[1], sys.argv[2], float(sys.argv[3]), int(sys.argv[4])
t = nxt = 0.0; saved = 0; i = -1; last = None
for i, fr in enumerate(ImageSequence.Iterator(Image.open(src))):
    if t >= nxt:
        f = fr.convert("RGB"); f.thumbnail((mx, mx)); f.save(f"{out}/f{i:04d}_{t:06.1f}s.png")
        saved += 1; nxt = t + every; last = i
    else:
        tail_t = t
    d = fr.info.get("duration") or 0
    t += (d if d >= 20 else 100) / 1000  # browsers treat <20ms delays as 100ms
if last != i and i >= 0:  # always keep the final frame: it usually shows the end state
    f = fr.convert("RGB"); f.thumbnail((mx, mx)); f.save(f"{out}/f{i:04d}_{tail_t:06.1f}s.png"); saved += 1  # fr is still on the last frame
print(f"frames={i + 1} duration={t:.1f}s saved={saved}")
PY
  elif darwin && have swift; then
    swift "$here/gif_frames.swift" "$in" "$out" "$every"
    for f in "$out"/*.png; do [ -e "$f" ] && fit_sips "$f" "$f" "$max"; done
  else
    die "need ffmpeg, python3 + Pillow (pip install pillow), or macOS swift"
  fi
  ;;
shrink)
  [ $# -ge 2 ] || die "usage: img.sh shrink <in.png> <out.png> [max_px]"
  in=$1 out=$2 max=${3:-1400}
  if darwin && have sips; then fit_sips "$in" "$out" "$max"
  elif have magick; then magick "$in" -resize "${max}x${max}>" "$out"
  elif have convert; then convert "$in" -resize "${max}x${max}>" "$out"
  elif have ffmpeg; then ffmpeg -loglevel error -y -i "$in" -vf "$(fit_ff "$max")" -frames:v 1 "$out"
  elif pil; then py -c 'import sys; del sys.path[0]; from PIL import Image; m=int(sys.argv[3]); i=Image.open(sys.argv[1]); i.thumbnail((m, m)); i.save(sys.argv[2])' "$in" "$out" "$max"
  else die "need sips (macOS), ImageMagick, ffmpeg, or python3 + Pillow"
  fi
  echo "saved $out"
  ;;
*) die "usage: img.sh frames <in.gif> <out_dir> [every_seconds] | shrink <in.png> <out.png> [max_px]" ;;
esac
