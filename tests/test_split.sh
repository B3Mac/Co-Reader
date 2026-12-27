#!/bin/sh
# Tests for tools/split-audio.sh; needs ffmpeg. Run from the repository root.
set -u
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fails=0; count=0
check() { count=$((count + 1)); [ "$2" = "$3" ] || { fails=$((fails + 1)); echo "FAIL $1: got '$2', want '$3'" >&2; }; }
command -v ffmpeg >/dev/null || { echo "split: skipped, no ffmpeg"; exit 0; }
rms() { ffmpeg -nostdin -v info -safe 0 -ss "$2" -i "$1" -t 1 -af volumedetect -f null - 2>&1 | sed -n 's/.*mean_volume: \(-*[0-9]*\).*/\1/p'; }
for kind in "aac m4b m4a" "libmp3lame mp3 mp3"; do
    # shellcheck disable=SC2086
    set -- $kind
    # silence, except for a tone from second 24 to 27: across the cut at 25
    ffmpeg -nostdin -v error -y -f lavfi -i "sine=440:r=44100:d=62,volume='if(between(t,24,27),1,0)':eval=frame" -c:a "$1" "$TMP/My Book.$2" || { echo "split: no $1 encoder, skipped"; continue; }
    PART_SECONDS=25 sh tools/split-audio.sh "$TMP/My Book.$2" "$TMP/out-$2" >/dev/null; check "$2: runs" "$?" 0
    d="$TMP/out-$2/My Book"
    check "$2: files" "$(ls "$d" | tr '\n' ' ')" "My Book.ffconcat p000.$3 p001.$3 p002.$3 "
    total=$(awk '/^duration/ { s += $2 } END { printf "%d", s + 0.5 }' "$d/My Book.ffconcat")
    check "$2: length" "$total" 62
    check "$2: before, in and after the tone" "$([ "$(rms "$d/My Book.ffconcat" 21)" -lt -60 ] && [ "$(rms "$d/My Book.ffconcat" 24.2)" -gt -40 ] && [ "$(rms "$d/My Book.ffconcat" 25.7)" -gt -40 ] && [ "$(rms "$d/My Book.ffconcat" 28)" -lt -60 ] && echo ok)" ok
    PART_SECONDS=25 sh tools/split-audio.sh "$TMP/My Book.$2" "$TMP/out-$2" 2>/dev/null; check "$2: does not overwrite" "$?" 1
done
sh tools/split-audio.sh 2>/dev/null; check "no file given" "$?" 2
echo "split: $count checks, $fails failed"
[ "$fails" = 0 ]
