#!/bin/sh
# coreader_get.sh: brings a book from an Audiobookshelf server to the Kindle.
#
#   coreader_get.sh run JOB [OWNER]   do what the file JOB says, until it is done;
#                                     OWNER: a process to end with
#   coreader_get.sh stop              stop; run JOB again goes on from there
#
# JOB is a file "download.txt" in the folder the audiobook goes to. Its lines:
#   item ID               the book on the server
#   name NAME             what everything is called on the Kindle: NAME.epub, ...
#   at SECONDS            where the listener is: that part comes first
#   epub INO BYTES        a file of the book on the server, by its number
#   words txt|bin INO BYTES
#   audio INO BYTES SECONDS EXT      one line for each file, in order
# When all of it is there the file is renamed to "from-audiobookshelf.txt".
#
# A long M4B comes in parts of half an hour, each asked for by itself (cut/m4bcut.c
# says why), so the book can be listened to while the rest is on its way, and a lost
# connection costs one part at most. NAME.ffconcat lists the parts from the beginning.
#
# State, in $BASE/get/state, as lines NAME=VALUE:
#   phase   working | waiting (no connection; goes on by itself) | done | stopped | error
#   why     offline | denied | tls | setup | none | space | write | error
#   done, total   bytes; file: what is being written now, its size comes on top of done
#   job     the JOB
#
# busybox ash: no bash-isms, and no whole numbers above 2^31, so awk adds up.

BASE=${BASE:-/tmp/coreader}
ROOT=${ROOT:-/mnt/us}
CUT_PATH=${CUT_PATH:-$ROOT/co-reader/bin/m4bcut-armhf}
STAGE=${STAGE:-/var/tmp/coreader-bin}
ABS=$(dirname "$0")/coreader_abs.sh
BOOKS=${BOOKS:-$ROOT/Books}
SYNC_DIR=${SYNC_DIR:-$ROOT/koreader/settings/coreader}
PART_SECONDS=${PART_SECONDS:-1800}
CUT_FROM=${CUT_FROM:-2700}    # seconds: a shorter file stays in one piece
SPARE_KB=${SPARE_KB:-150000}  # left free on the Kindle
RETRY=${RETRY:-"3 5 10 20 40 60"}
G=$BASE/get
mkdir -p "$G" 2>/dev/null

alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }

# Ends all that this process has started, and what that has started. First who belongs to whom
# is written down, and only then is anybody looked for: every helper used for looking is a
# child as well, and on a slow machine one that looks for itself never comes to an end.
end_children() {
    for s in /proc/[0-9]*/stat; do
        { read -r line < "$s"; } 2>/dev/null || continue
        set -- ${line##*) }
        echo "${line%% *} $2"
    done > "$G/tree"
    for child in $(awk -v root=$$ '{ p[$1] = $2 }
        END { for (i in p) { q = i; for (n = 0; n < 40 && (q in p); n++) { q = p[q]; if (q == root) { print i; break } } } }' "$G/tree"); do
        kill -TERM "$child" 2>/dev/null
    done
    rm -f "$G/tree"
}

if [ "$1" = stop ]; then
    pid=$(cat "$G/pid" 2>/dev/null)
    alive "$pid" || exit 0
    kill -TERM "$pid"
    i=0; while [ -f "$G/pid" ] && alive "$pid" && [ $i -lt 50 ]; do i=$((i + 1)); usleep 100000 2>/dev/null || sleep 1; done
    exit 0
fi
[ "$1" = run ] && [ -f "$2" ] || { echo "usage: coreader_get.sh run JOB [OWNER] | stop" >&2; exit 2; }

JOB=$2; OWNER=$3
DIR=$(cd "$(dirname "$JOB")" && pwd); JOB=$DIR/$(basename "$JOB")
old=$(cat "$G/pid" 2>/dev/null)
[ "$old" != "$$" ] && alive "$old" && exit 3
echo $$ > "$G/pid"

field() { sed -n "s/^$1 //p" "$JOB" | tr -d '\r' | head -n 1; }
add() { awk -v a="${1:-0}" -v b="${2:-0}" 'BEGIN { printf "%.0f", a + b }'; }
bytes_of() { if [ -f "$1" ]; then wc -c < "$1" | tr -d ' '; else echo 0; fi; }

DONE=0; TOTAL=0; FILE=
say() {
    printf 'phase=%s\nwhy=%s\ndone=%s\ntotal=%s\nfile=%s\njob=%s\n' "$1" "$2" "$DONE" "$TOTAL" "$FILE" "$JOB" > "$G/state.new"
    mv -f "$G/state.new" "$G/state"
}
awake() { lipc-set-prop com.lab126.powerd preventScreenSaver "$1" >/dev/null 2>&1; }
finish() {
    trap '' TERM INT HUP
    end_children
    [ "$(cat "$BASE/status" 2>/dev/null)" = playing ] || awake 0
    rm -f "$G/pipe" "$G/head" "$G/pid"
    say "$1" "$2"
    exit 0
}
trap 'finish stopped' TERM INT HUP

NAME=$(field name); ITEM=$(field item); AT=$(field at)
case "$NAME" in ''|*/*|.*) finish error setup ;; esac
case "$ITEM" in ''|*[!A-Za-z0-9_-]*) finish error setup ;; esac
TOTAL=$(awk '$1 == "epub" { t += $3 } $1 == "words" { t += $4 } $1 == "audio" { t += $3 } END { printf "%.0f", t }' "$JOB")
say working

# not to go to sleep in the middle, and not to outlive KOReader: once that is gone the
# Kindle may hand its storage to a computer
(
    n=0
    while alive $$ && { [ -z "$OWNER" ] || alive "$OWNER"; }; do
        [ $((n % 10)) = 0 ] && grep -q '^phase=working' "$G/state" && awake 1
        n=$((n + 1)); sleep 3
    done
    kill -TERM $$ 2>/dev/null
) &

why() {
    case "$1" in 20) echo offline ;; 21) echo denied ;; 22) echo tls ;; 23) echo setup ;; 24) echo none ;; 26) echo write ;; *) echo error ;; esac
}
# runs what it is given until it no longer fails for want of a connection
try() {
    turns=$RETRY
    while :; do
        "$@" & wait $!; rc=$?
        [ $rc = 0 ] && return 0
        [ $rc = 20 ] || finish error "$(why $rc)"
        say waiting offline
        # without a connection it may as well sleep
        [ "$(cat "$BASE/status" 2>/dev/null)" = playing ] || awake 0
        set_aside=${turns%% *}; [ "$turns" = "$set_aside" ] || turns=${turns#* }
        sleep "$set_aside" & wait $!
        say working
    done
}
# bytes $2 to $3 of file $1 into $4
piece() { sh "$ABS" bytes "/api/items/$ITEM/file/$1/download" "$2" "$3" > "$4"; }
# file $1 of $2 bytes into $3, from where it was left
rest() {
    have=$(bytes_of "$3")
    [ "$(awk -v a="$have" -v b="$2" 'BEGIN { print (a > b) }')" = 1 ] && { rm -f "$3"; have=0; }
    [ "$have" = "$2" ] && return 0
    sh "$ABS" bytes "/api/items/$ITEM/file/$1/download" "$have" "$(add "$2" -1)" >> "$3" || return
    [ "$(bytes_of "$3")" = "$2" ] || return 26
}
# part $4 of the audiobook: bytes $2 to $3 of file $1, with the table of contents $5, into $6
cut_part() {
    rm -f "$G/pipe"; mkfifo "$G/pipe" || return 26
    "$CUT" part "$5" "$PART_SECONDS" "$4" "$6" < "$G/pipe" 2>/dev/null &
    cutter=$!
    sh "$ABS" bytes "/api/items/$ITEM/file/$1/download" "$2" "$3" > "$G/pipe"; rc=$?
    wait $cutter; made=$?
    [ $rc = 0 ] || [ $rc = 26 ] || return $rc
    [ $made = 0 ] || return 26
}

room_for() {
    free=$(df -k "$DIR" 2>/dev/null | tail -n 1 | awk '{ print $(NF - 2) }')
    awk -v f="${free:-0}" -v need="$1" -v spare="$SPARE_KB" 'BEGIN { exit !(f > need / 1024 + spare) }'
}

# the program may sit on a partition that does not execute it
CUT=$CUT_PATH
if [ -f "$CUT" ] && [ ! -x "$CUT" ]; then
    mkdir -p "$STAGE"; cp -f "$CUT" "$STAGE/m4bcut" && chmod 755 "$STAGE/m4bcut" && CUT=$STAGE/m4bcut
fi

here=$(find "$DIR" -type f -name 'p*' -exec wc -c {} \; 2>/dev/null | awk '{ s += $1 } END { printf "%.0f", s }')
room_for "$(awk -v t="$TOTAL" -v h="${here:-0}" 'BEGIN { d = t - h; printf "%.0f", (d > 0 ? d : 0) }')" || finish error space

# ------------------------------------------------------------------ the book and its timing file

mkdir -p "$BOOKS" "$SYNC_DIR"
small() { # INO BYTES WHERE
    if [ "$(bytes_of "$3")" != "$2" ]; then
        FILE=$3.part; say working
        try rest "$1" "$2" "$3.part"
        mv -f "$3.part" "$3" || finish error write
    fi
    DONE=$(add "$DONE" "$2"); FILE=; say working
}
set -- $(field epub)
# a book of this name that is there already is the listener's own, and stays
if [ $# = 2 ]; then
    if [ -f "$BOOKS/$NAME.epub" ]; then DONE=$(add "$DONE" "$2"); else small "$1" "$2" "$BOOKS/$NAME.epub"; fi
fi
for kind in txt bin; do
    set -- $(sed -n "s/^words $kind //p" "$JOB")
    [ $# = 2 ] && small "$1" "$2" "$SYNC_DIR/$NAME.words.$kind"
done

# ------------------------------------------------------------------ what the parts are

# parts.txt, a line for each: INO cut|whole K FROM BYTES SECONDS FILE CONTENTS
if [ ! -f "$DIR/parts.txt" ] && grep -q '^audio ' "$JOB"; then
    : > "$DIR/parts.new"
    count=0; no=0
    grep '^audio ' "$JOB" | tr -d '\r' > "$G/audio"
    while read -r _audio ino size seconds ext <&3; do
        contents=
        case "$ext" in m4b|m4a|mp4)
            if [ -x "$CUT" ] && awk -v s="$seconds" -v c="$CUT_FROM" 'BEGIN { exit !(s > c) }'; then
                at=0; boxes=0
                while [ $boxes -lt 60 ] && awk -v a="$at" -v s="$size" 'BEGIN { exit !(a + 8 < s) }'; do
                    try piece "$ino" "$at" "$(add "$at" 15)" "$G/head"
                    set -- $("$CUT" head < "$G/head" 2>/dev/null)
                    [ $# = 2 ] && [ "$2" != 0 ] || break
                    if [ "$1" = moov ]; then
                        FILE=$DIR/contents.$no.part; say working
                        try piece "$ino" "$at" "$(awk -v a="$at" -v n="$2" 'BEGIN { printf "%.0f", a + n - 1 }')" "$DIR/contents.$no.part"
                        mv -f "$DIR/contents.$no.part" "$DIR/contents.$no" && contents=$DIR/contents.$no
                        FILE=
                        break
                    fi
                    at=$(add "$at" "$2"); boxes=$((boxes + 1))
                done
            fi ;;
        esac
        if [ -n "$contents" ] && "$CUT" plan "$contents" "$PART_SECONDS" > "$G/plan" 2>/dev/null; then
            awk -v ino="$ino" -v n="$count" -v c="contents.$no" '{ printf "%s cut %d %s %s %s p%03d.m4a %s\n", ino, NR - 1, $1, $2, $3, n + NR - 1, c }' "$G/plan" >> "$DIR/parts.new"
            count=$((count + $(wc -l < "$G/plan")))
        else
            rm -f "$DIR/contents.$no"
            printf '%s whole 0 0 %s %s p%03d.%s -\n' "$ino" "$size" "$seconds" "$count" "$ext" >> "$DIR/parts.new"
            count=$((count + 1))
        fi
        no=$((no + 1))
    done 3< "$G/audio"
    { echo "ffconcat version 1.0"; awk '{ printf "file %s\nduration %s\n", $7, $6 }' "$DIR/parts.new"; } > "$DIR/list.new" &&
        mv -f "$DIR/list.new" "$DIR/$NAME.ffconcat" && mv -f "$DIR/parts.new" "$DIR/parts.txt" || finish error write
fi

# ------------------------------------------------------------------ the parts

if [ -f "$DIR/parts.txt" ]; then
    # the first, which the player always needs; then from where the listener is to the end; then the rest
    awk -v t="${AT:-0}" '{ from[NR] = end; end += $6; line[NR] = $0 }
        END { k = 1; for (i = 1; i <= NR; i++) if (from[i] <= t) k = i
              print line[1]; for (i = k; i <= NR; i++) if (i > 1) print line[i]; for (i = 2; i < k; i++) print line[i] }' "$DIR/parts.txt" > "$G/order"
    # what the tables of contents add or spare is not worth a wrong percentage
    TOTAL=$(awk -v d="$DONE" '{ d += $5 } END { printf "%.0f", d }' "$DIR/parts.txt")
    while read -r ino how k from bytes _seconds file contents <&3; do
        if [ ! -s "$DIR/$file" ]; then
            FILE=$DIR/$file.part; say working
            if [ "$how" = cut ]; then
                try cut_part "$ino" "$from" "$(awk -v a="$from" -v n="$bytes" 'BEGIN { printf "%.0f", a + n - 1 }')" "$k" "$DIR/$contents" "$DIR/$file.part"
            else
                try rest "$ino" "$bytes" "$DIR/$file.part"
            fi
            mv -f "$DIR/$file.part" "$DIR/$file" || finish error write
        fi
        DONE=$(add "$DONE" "$bytes"); FILE=; say working
    done 3< "$G/order"
fi
rm -f "$DIR"/contents.* "$DIR/parts.txt"
mv -f "$JOB" "$DIR/from-audiobookshelf.txt" || finish error write
sync
finish done
