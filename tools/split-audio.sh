#!/bin/sh
# split-audio.sh: cut a long audiobook into half-hour parts for the Kindle.
#
#   tools/split-audio.sh AUDIOBOOK [OUT_DIR]
#
# A file of many hours has an index of millions of entries, and the Kindle runs
# out of memory reading it (seen with a 53-hour M4B). Parts are read one at a
# time. The sound is copied, not converted, so nothing is lost and it is quick.
#
# Makes OUT_DIR/NAME/ (default: next to the audiobook) with p000, p001, ... and
# NAME.ffconcat, the list the player opens. Copy the folder to audiobooks/ on
# the Kindle. p000 must always be there; of the others only those that are to
# be heard have to be. Needs ffmpeg.
set -eu
[ $# -ge 1 ] && [ -f "$1" ] || { echo "usage: split-audio.sh AUDIOBOOK [OUT_DIR]" >&2; exit 2; }
in=$1
name=$(basename "$in"); name=${name%.*}
out=${2:-$(dirname "$in")}/$name
seconds=${PART_SECONDS:-1800}

codec=$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$in" | head -n 1 | tr -d ', ')
case $codec in
    aac|alac) ext=m4a; format=ipod ;;
    mp3) ext=mp3; format=mp3 ;;
    opus|vorbis) ext=ogg; format=ogg ;;
    *) echo "split-audio.sh: cannot cut '$codec' sound without converting it" >&2; exit 1 ;;
esac
[ -e "$out/p000.$ext" ] && { echo "split-audio.sh: $out already has parts" >&2; exit 1; }
mkdir -p "$out"
list=$out/parts.csv
ffmpeg -nostdin -v error -i "$in" -map 0:a:0 -map_metadata -1 -map_chapters -1 -c copy \
    -f segment -segment_time "$seconds" -segment_format "$format" -reset_timestamps 1 \
    -segment_list "$list" -segment_list_type csv "$out/p%03d.$ext"
{
    echo "ffconcat version 1.0"
    awk -F, '{ printf "file %s\nduration %.6f\n", $1, $3 - $2 }' "$list"
} > "$out/$name.ffconcat"
rm -f "$list"
echo "$(grep -c '^file' "$out/$name.ffconcat") parts and the list are in $out"
