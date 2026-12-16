#!/usr/bin/env bash
# Usage: KO_ARCHIVE=/path/to/koreader-linux-ARCH-VERSION.tar.xz scripts/preview.sh [face] [actions]
set -euo pipefail
cd "$(dirname "$0")/.."
face=${1:-modular}
case "$face" in modular|date|dock|stack|rex|offline|sleep|empty|desk) ;; *) echo "Unknown face" >&2; exit 1;; esac
: "${KO_ARCHIVE:?Point KO_ARCHIVE at a KOReader Linux release tar.xz for the Docker host architecture}"
work=$(mktemp -d "$HOME/.kc-preview.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export COPYFILE_DISABLE=1
tar -xf "$KO_ARCHIVE" -C "$work"
ko="$work/lib/koreader"
plugin="$ko/plugins/complications.koplugin"
mkdir -p "$plugin" "$work/docs/Complications/Stack" "$work/home" dist
for file in complications.koplugin/{main,_meta,kc_*}.lua; do cp "$file" "$plugin/"; done
cp -R complications.koplugin/fonts "$plugin/"
cp -R scripts/preview/kdshot.koplugin "$ko/plugins/"
echo 'return {root="/emu/docs/Complications",sleep_calendar=true,home_tap=true}' > "$plugin/config.lua"
echo 'return {color_rendering=false,coverbrowser_initial_default_setup_done=true,language="en",start_with="filemanager"}' > "$ko/settings.reader.lua"
touch "$ko/update_once.marker"
seed=$(python3 scripts/samples.py "$work/docs/Complications" "$face")
docker run --rm --network none -v "$work:/emu" -e HOME=/emu/home -e TZ=UTC -e SDL_VIDEODRIVER=dummy \
    -e EMULATE_READER_W=1236 -e EMULATE_READER_H=1648 -e EMULATE_READER_DPI=300 \
    -e KD_SHOT=/emu/shot.png -e KD_SETTLE=2 -e KD_SEED="$seed" -e KD_ACTIONS="${2:-}" -e KC_START="$(if [[ $face == desk ]]; then echo dock; else echo "$face"; fi)" \
    "${KO_IMAGE:-debian:trixie-slim}" sh -c 'cd /emu/lib/koreader && timeout 40 ./reader.lua /emu/docs' > "$work/log" 2>&1 || { tail -50 "$work/log"; exit 1; }
if grep -E 'ERROR|WARN.*(omplications|plugin)|home paint:|stack traceback' "$work/log"; then exit 1; fi
if [[ "$face" == sleep ]]; then cp "$work/docs/Complications/.sleep/calendar.png" dist/sleep.png
else cp "$work/shot.png" "${KO_OUTPUT:-dist/$face.png}"; fi
echo "${KO_OUTPUT:-dist/$face.png}"
