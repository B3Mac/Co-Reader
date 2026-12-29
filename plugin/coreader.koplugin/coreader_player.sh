#!/bin/sh
# coreader_player.sh: audiobook player for a jailbroken Kindle, driven by the
# coreader KOReader plugin.
#
# ffmpeg decodes the audiobook into a FIFO and the Kindle's own GStreamer
# (gst-launch with mixersink) plays it to the Bluetooth headphones. atempo
# changes the speed without changing the pitch.
#
#   coreader_player.sh play <file> <start_seconds> <speed> [<book>]
#   coreader_player.sh pause | resume | stop
#   coreader_player.sh findaudio <book_stem>   print the audiobook named like the book
#   coreader_player.sh listen | unlisten       Bluetooth events into $BASE/bt
#   coreader_player.sh wifioff | wifion        Wi-Fi off with Bluetooth kept, and back
#   coreader_player.sh radios                  Wi-Fi and Bluetooth state
#   coreader_player.sh headphones              "connected" or "not connected"
#   coreader_player.sh sleep SECONDS           pause in SECONDS from now; 0: no timer
#   coreader_player.sh volume [0-100]          print the player's volume, or set it
#   coreader_player.sh eq ["a b c d e f"]       print the equalizer, or set it (-12 to 12 dB each)
#   coreader_player.sh keep                    keep volume and equalizer over a restart
#   coreader_player.sh bton | btoff            the Kindle's Bluetooth switch
#   coreader_player.sh btlist                  "state N", then a line for each device:
#                                              paired|found ADDRESS connected|- NAME
#   coreader_player.sh btscan 1|0              look for new headphones, or stop
#   coreader_player.sh btconnect | btdisconnect | btpair | btforget ADDRESS
#
# State lives in $BASE (tmpfs):
#   start     "<start_seconds> <speed>" of the running stream
#   book      the book the stream was started for (the plugin's book name)
#   status    playing | paused | stopped | ended | error
#   error     why, when status is error: ffmpeg_missing | audio_missing | part_missing |
#             no_gstreamer | no_headphones | no_volume | no_sound | ffmpeg_failed
#   volume    the player's volume, 0 (silent) to 100, read live by pcmgain
#   progress  "out_time_us=N": ffmpeg's latest output time (after atempo)
#
# play, pause, resume and stop run one at a time (lock directory $BASE/lock),
# so quick repeated taps cannot leave a second stream running, and the last
# play or stop given wins.
#
# busybox ash: no bash-isms, no pgrep.

BASE=${BASE:-/tmp/coreader}
AUDIO_ROOT=${AUDIO_ROOT:-/mnt/us}
FFMPEG_PATH=${FFMPEG_PATH:-/mnt/us/co-reader/bin/ffmpeg-armhf}
GST_PATH=${GST_PATH:-}       # gst-launch to use; found in /usr/bin when empty
STAGE=/var/tmp/coreader-bin
# the Bluetooth devices the Kindle reconnects to, as it keeps them
BT_LIST=${BT_LIST:-/var/local/system/bt_reconnect_list.conf}
BT_WAIT=${BT_WAIT:-8}        # seconds for Bluetooth, and then each device, to answer
SLEEP_DEF=${SLEEP_DEF:-900}  # seconds until the sleep timer pauses the audio
SOUND_WAIT=${SOUND_WAIT:-15} # seconds until the first sound has to be there
GAIN_PATH=${GAIN_PATH:-/mnt/us/co-reader/bin/pcmgain-armhf}   # the volume control
VOL_KEEP=${VOL_KEEP:-/mnt/us/co-reader/volume}   # the volume, kept over a restart
EQ_KEEP=${EQ_KEEP:-/mnt/us/co-reader/eq}   # the equalizer, likewise
VOL_FIRST=50                 # the volume when none was ever set
KINDLE_STEP=2                # the Kindle's own volume while this player plays

STARTF=$BASE/start
BOOKF=$BASE/book
STATUSF=$BASE/status
ERRORF=$BASE/error
PROGF=$BASE/progress
PLAYLIST=$BASE/play.ffconcat
FIFO=$BASE/fifo
PFIFO=$BASE/progress.fifo
OFIFO=$BASE/out.fifo
VOLUMEF=$BASE/volume
EQF=$BASE/eq
LOCK=$BASE/lock
LATEST=$BASE/latest
FFPID=$BASE/ffmpeg.pid
GSTPID=$BASE/gst.pid
AWKPID=$BASE/awk.pid
GAINPID=$BASE/gain.pid
LPID=$BASE/listen.pid
SLEEPF=$BASE/sleep.at
SLEEPPID=$BASE/sleep.pid

mkdir -p "$BASE" 2>/dev/null

# While it plays the Kindle must not go to sleep: that would cut the sound. Nor
# may its Bluetooth, which drops the headphones 20 minutes after they connected
# unless the Kindle's own player has said that it is playing (acsbtfd,
# "btfdPowerSave"; seen cutting off a book in the middle). So it is said in that
# player's place. Once "stopped" is said the 20 minutes begin.
set_status() {
    echo "$1" > "$STATUSF"
    if [ "$1" = playing ]; then awake=1; said=Started; else awake=0; said=Stopped; fi
    lipc-set-prop com.lab126.powerd preventScreenSaver "$awake" >/dev/null 2>&1
    dbus-send --system /default "com.lab126.playermgr.playermgrPlayback$said" >/dev/null 2>&1
}

fail() {
    sleep_off
    echo "$1" > "$ERRORF"
    set_status error
    exit 1
}

pid_from() { cat "$1" 2>/dev/null; }

# busybox kill -0 "" succeeds, so an empty pid must be ruled out first
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null; }

nap() { usleep "$1" 2>/dev/null || sleep 1; }

# take the lock, waiting for the command that holds it; a lock whose holder
# has died is taken over, and after 15 s of waiting so is any lock
lock() {
    i=0
    while ! mkdir "$LOCK" 2>/dev/null; do
        holder=$(pid_from "$LOCK/pid")
        if [ -n "$holder" ] && ! alive "$holder"; then
            rm -rf "$LOCK"
            continue
        fi
        i=$((i + 1))
        if [ "$i" -gt 150 ]; then rm -rf "$LOCK"; continue; fi
        nap 100000
    done
    echo "$1" > "$LOCK/pid"
}

unlock() { rm -rf "$LOCK"; }

# the programs may sit on a vfat partition that will not execute them: then a
# copy in tmpfs is run instead
resolve() {
    [ -f "$1" ] || return 1
    if [ -x "$1" ]; then echo "$1"; return 0; fi
    mkdir -p "$STAGE" 2>/dev/null
    cp -f "$1" "$STAGE/$2" 2>/dev/null && chmod 755 "$STAGE/$2" 2>/dev/null
    [ -x "$STAGE/$2" ] && { echo "$STAGE/$2"; return 0; }
    return 1
}

find_gst() {
    if [ -n "$GST_PATH" ]; then
        [ -x "$GST_PATH" ] && { echo "$GST_PATH"; return 0; }
        return 1
    fi
    for g in /usr/bin/gst-launch-0.10 /usr/bin/gst-launch-1.0 /usr/bin/gst-launch; do
        [ -x "$g" ] && { echo "$g"; return 0; }
    done
    return 1
}

# GStreamer 0.10 takes the old raw-int caps; 1.0 takes audio/x-raw
caps_for() {
    case "$1" in
        *0.10*) echo "audio/x-raw-int, endianness=1234, signed=true, width=16, depth=16, rate=$2, channels=$3" ;;
        *) echo "audio/x-raw, format=S16LE, layout=interleaved, rate=$2, channels=$3" ;;
    esac
}

# Ask mixersink what it accepts: a 44.1 kHz stream on a 48 kHz mixer plays at
# the wrong pitch. The answer does not change, so it is kept in $BASE.
pick_rate() {
    if [ -f "$BASE/rate" ] && [ -f "$BASE/ch" ]; then
        RATE=$(cat "$BASE/rate"); CH=$(cat "$BASE/ch"); return 0
    fi
    RATE=44100; CH=2
    case "$1" in
        *0.10*) GI=$(dirname "$1")/gst-inspect-0.10 ;;
        *) GI=$(dirname "$1")/gst-inspect-1.0 ;;
    esac
    if [ -x "$GI" ]; then
        t=$(timeout 8 "$GI" mixersink 2>/dev/null | tr -d ' ')
        case "$t" in *48000*) RATE=48000 ;; esac
        case "$t" in *channels=1*) CH=1 ;; esac
    fi
    echo "$RATE" > "$BASE/rate"; echo "$CH" > "$BASE/ch"
}

# BTstate: 0 Bluetooth off, 1 on with nothing connected, 2 headphones connected
bt_state() { lipc-get-prop com.lab126.btfd BTstate 2>/dev/null; }

# BTenable takes "ON:WHO". 6 is who the switch in the Kindle's settings is.
bt_switch() { lipc-set-prop -s com.lab126.btfd BTenable "$1:6" >/dev/null 2>&1; }

# The volume daemon is stopped while KOReader runs, and Bluetooth may be off;
# without them the stream plays and nothing is heard.
wake_audio() {
    killall -CONT awesome cvm volumd 2>/dev/null
    [ "$(bt_state)" != 0 ] || bt_switch 1
    sleep 1
}

# The Kindle drops the headphones after a few minutes without sound (its own
# Bluetooth power saving: "btfdPowerSave ... Disconnect BT on timeout") and
# does not bring them back by itself. They are asked for again by the
# addresses the Kindle keeps for reconnecting. Waiting stops early when a
# newer play or stop has been given.
superseded() { [ "$(pid_from "$LATEST")" != "$$" ]; }

# wait up to BT_WAIT seconds until BTstate is at least $1
bt_wait() {
    until=$(( $(date +%s) + BT_WAIT ))
    while [ "$(date +%s)" -le "$until" ]; do
        [ "$(bt_state)" -ge "$1" ] 2>/dev/null && return 0
        superseded && return 1
        nap 100000
    done
    return 1
}

connect_headphones() {
    [ "$(bt_state)" = 2 ] && return 0
    bt_wait 1 || return 1      # Bluetooth just switched on by wake_audio
    addrs=$(sed -n 's/^BT_RECONNECT_DEVICES=//p' "$BT_LIST" 2>/dev/null | tr ';' ' ')
    for a in $addrs; do
        lipc-set-prop -s com.lab126.btfd Connect "$a" >/dev/null 2>&1
        bt_wait 2 && return 0
        superseded && return 1
    done
    return 1
}

# The devices in the list $1 of btfd, one a line. $2 begins the lines, and $3
# picks those paired (1) or not (0).
bt_devices() {
    timeout 5 lipc-hash-prop -n com.lab126.btfd "$1" 2>/dev/null | awk -v kind="$2" -v want="$3" '
        function put() { if (addr != "" && paired == want) print kind, addr, conn ? "connected" : "-", name; addr = "" }
        /^Hash Index/ { put(); name = "?"; conn = 0; paired = 0 }
        / = / {
            key = $1; val = $0; sub(/^[^=]*= */, "", val)
            if (key == "bd_name") { gsub(/^"|"[ \t]*$/, "", val); if (val != "") name = val }
            if (key == "bd_address") { gsub(/"/, "", val); addr = val }
            if (key == "is_connected") conn = val ~ /1/
            if (key == "is_paired") paired = (val ~ /1/) ? 1 : 0
        }
        END { put() }'
}

bt_address() {
    case "$1" in *[!0-9A-Fa-f:]*) return 1 ;; ??:??:??:??:??:??) return 0 ;; esac
    return 1
}

# connect to $1; whatever else is connected goes first
bt_connect() {
    [ "$(bt_state)" != 0 ] || bt_switch 1
    bt_until 1 || return 1
    bt_devices ListConnected on 1 | while read -r _on a _rest; do
        [ "$a" = "$1" ] || lipc-set-prop -s com.lab126.btfd Disconnect "$a" >/dev/null 2>&1
    done
    [ "$(bt_devices ListConnected on 1 | awk -v a="$1" '$2 == a { print 1 }')" = 1 ] ||
        lipc-set-prop -s com.lab126.btfd Connect "$1" >/dev/null 2>&1
}

# like bt_wait, for commands that no newer play can overtake
bt_until() {
    until=$(( $(date +%s) + BT_WAIT ))
    while [ "$(date +%s)" -le "$until" ]; do
        [ "$(bt_state)" -ge "$1" ] 2>/dev/null && return 0
        nap 200000
    done
    return 1
}

# Volume. The Kindle's own (audiomgrd speakerVolume) is no use as a control. It
# is set in steps of 10 % but read in percent, so setting 25 gives 80. And its
# percents are not loudness: by the table in libmixerCommon 10 % is -34.5 dB,
# 20 % -24, 30 % -14, 40 % -6, 50 % -1, and from 60 % on it goes ABOVE full
# volume (+4, +14 at 80 %, +24 at 100 %), 10 dB being twice as loud.
#
# So it stays at KINDLE_STEP, and pcmgain, which can only make sound quieter,
# does the volume below that: 100 is the Kindle's 20 %, 50 half as loud, which
# is the Kindle's 10 %, and 0 silent. Without pcmgain, or if the Kindle does not
# confirm the step, nothing plays.
kindle_volume() {
    p=$(lipc-get-prop com.lab126.audiomgrd speakerVolume 2>/dev/null)
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    echo "$p"
}

# The answer may lag a moment; anything louder than what was there before and
# than what is wanted is an error at once, and the Kindle is put to its lowest.
hold_kindle_volume() {
    want=$((KINDLE_STEP * 10))
    # its volume daemon starts with Bluetooth, a moment after it
    was=""
    for _try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        was=$(kindle_volume) && break
        nap 200000
    done
    [ -n "$was" ] || return 1
    [ "$was" = "$want" ] && return 0
    top=$want; [ "$was" -gt "$top" ] && top=$was
    lipc-set-prop com.lab126.audiomgrd speakerVolume "$KINDLE_STEP" >/dev/null 2>&1
    for _try in 1 2 3 4 5 6 7 8 9 10; do
        now=$(kindle_volume) || now=999
        [ "$now" = "$want" ] && return 0
        [ "$now" -gt "$top" ] && break
        nap 100000
    done
    lipc-set-prop com.lab126.audiomgrd speakerVolume 1 >/dev/null 2>&1
    return 1
}

# the volume now: what was set, else what was kept, else VOL_FIRST
volume_now() {
    for f in "$VOLUMEF" "$VOL_KEEP"; do
        v=$(cat "$f" 2>/dev/null)
        case "$v" in ''|*[!0-9]*|????*) continue ;; esac
        [ "$v" -le 100 ] && { echo "$v"; return; }
    done
    echo "$VOL_FIRST"
}

# six whole numbers from -12 to 12, for 100, 250, 630, 1600, 4000, 10000 Hz
eq_ok() {
    n=0
    for x in $1; do
        case "$x" in 0|[1-9]|-[1-9]|1[0-2]|-1[0-2]) n=$((n + 1)) ;; *) return 1 ;; esac
    done
    [ "$n" = 6 ]
}

eq_now() {
    for f in "$EQF" "$EQ_KEEP"; do
        v=$(cat "$f" 2>/dev/null)
        set -f; eq_ok "$v" && { echo "$v"; set +f; return; }; set +f
    done
    echo "0 0 0 0 0 0"
}

# written beside and moved into place, so that no half-written file is read
volume_set() {
    echo "$1" > "$VOLUMEF.$$" && mv -f "$VOLUMEF.$$" "$VOLUMEF"
    echo "$1" > "$VOL_KEEP" 2>/dev/null
}

# Sleep timer. Every play and resume starts a new one, SLEEP_DEF seconds unless
# told otherwise, and at its end the audio is paused. $SLEEPF holds the end as
# uptime seconds (uptime does not jump when the clock is set); a small watcher
# waits for it, so the timer works whatever KOReader is doing.
uptime_s() { cut -d. -f1 /proc/uptime; }

sleep_off() {
    pid=$(pid_from "$SLEEPPID")
    rm -f "$SLEEPF" "$SLEEPPID"
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
    return 0
}

sleep_arm() {
    sleep_off
    case "$1" in ''|0|*[!0-9]*) return 0 ;; esac
    end=$(( $(uptime_s) + $1 ))
    echo "$end" > "$SLEEPF"
    (
        trap - EXIT
        read -r me _rest < /proc/self/stat
        while left=$(( end - $(uptime_s) )); [ "$left" -gt 0 ]; do
            [ "$left" -gt 5 ] && left=5
            sleep "$left"
            [ "$(pid_from "$SLEEPPID")" = "$me" ] || exit 0
        done
        lock "$me"
        if [ "$(pid_from "$SLEEPPID")" = "$me" ] && [ "$(cat "$STATUSF")" = playing ]; then
            rm -f "$SLEEPF" "$SLEEPPID"
            signal_stream STOP
            echo timer > "$BASE/paused_by"
            set_status paused
        fi
        unlock
    ) >/dev/null 2>&1 </dev/null &
    echo $! > "$SLEEPPID"
}

kill_stream() {
    killed=""
    for f in "$FFPID" "$GSTPID" "$GAINPID" "$AWKPID"; do
        pid=$(pid_from "$f")
        rm -f "$f"
        [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null && killed=1
    done
    rm -f "$FIFO" "$PFIFO" "$OFIFO"
    # give mixersink time to let go of its input before a new stream opens it
    [ -n "$killed" ] && sleep 1
    return 0
}

# A long audiobook is a list (.ffconcat) of parts, and not all of them have to be
# on the Kindle. Is the part there that holds second $2 of $1? Past the end, and
# in a book of one file, yes: there is nothing to miss.
part_there() {
    case "$1" in *.ffconcat) ;; *) return 0 ;; esac
    part=$(awk -v t="$2" '
        $1 == "file" { name = $0; sub(/^file[ \t]+/, "", name); gsub(/\047|\r/, "", name) }
        $1 == "duration" { end += $2; if (t + 0 < end) { print name; exit } }' "$1")
    [ -z "$part" ] || [ -f "$(dirname "$1")/$part" ]
}

# The list $1 from second $2 on, as a list of its own in $PLAYLIST. FFmpeg is not
# asked to find the place in the whole list: its concat demuxer rounds the time
# once up and once down, and where the two differ, for about half of all places,
# it cannot seek there and reads the book from its very beginning instead. At the
# start of a list, "inpoint" seeks inside the one part.
list_from() {
    awk -v t="$2" -v dir="$(cd "$(dirname "$1")" && pwd)" '
        function entry(name, from, len) {
            path = dir "/" name; gsub(/\047/, "\047\\\047\047", path)
            printf "file \047%s\047\n", path
            if (from > 0) printf "inpoint %.6f\n", from
            printf "duration %.6f\n", len
        }
        BEGIN { print "ffconcat version 1.0" }
        $1 == "file" { name = $0; sub(/^file[ \t]+/, "", name); gsub(/\047|\r/, "", name) }
        $1 == "duration" {
            len = $2 + 0
            if (on) entry(name, 0, len)
            else if (t + 0 < end + len) { on = 1; from = t - end; entry(name, from, len - from) }
            end += len
        }
        # past the end: the last moment of the book
        END { if (!on && name != "") entry(name, len > 1 ? len - 1 : 0, len > 1 ? 1 : len) }' "$1" > "$PLAYLIST"
}

signal_stream() {
    for f in "$FFPID" "$GSTPID"; do
        pid=$(pid_from "$f")
        [ -n "$pid" ] && kill "-$1" "$pid" 2>/dev/null
    done
    return 0
}

# The newest play or stop is the one that counts: a play that was overtaken
# while it waited for the lock does nothing (quick taps on "back 30 seconds"
# end at the last one, without playing the ones in between).
case "$1" in
play|stop) echo $$ > "$LATEST" ;;
esac
case "$1" in
play|pause|resume|stop|sleep)
    lock $$
    trap unlock EXIT
    ;;
esac

case "$1" in
play)
    FILE="$2"; START="${3:-0}"; SPEED="${4:-1.0}"; BOOK="${5:-}"
    SLEEP="${6:-$SLEEP_DEF}"
    # skipping about while it plays ("keep") leaves the running timer alone
    if [ "${7:-}" = keep ] && [ "$(cat "$STATUSF" 2>/dev/null)" = playing ]; then
        KEEP=1
    else
        KEEP=""
    fi
    [ "$(pid_from "$LATEST")" = "$$" ] || exit 0
    kill_stream
    rm -f "$PROGF" "$ERRORF"
    set_status stopped
    # first, so that a failure below is reported to the book that played
    printf '%s\n' "$BOOK" > "$BOOKF"
    FFMPEG=$(resolve "$FFMPEG_PATH" ffmpeg) || fail ffmpeg_missing
    [ -f "$FILE" ] || fail audio_missing
    part_there "$FILE" "$START" || fail part_missing
    GST=$(find_gst) || fail no_gstreamer
    GAIN=$(resolve "$GAIN_PATH" pcmgain) || fail no_volume
    wake_audio
    connect_headphones || { superseded && exit 0; fail no_headphones; }
    pick_rate "$GST"
    hold_kindle_volume || fail no_volume
    [ -f "$VOLUMEF" ] || volume_set "$(volume_now)"
    [ -f "$EQF" ] || eq_now > "$EQF"
    case "$FILE" in *.ffconcat) list_from "$FILE" "$START" ;; esac
    mkfifo "$FIFO" "$PFIFO" "$OFIFO" 2>/dev/null
    "$GST" -q fdsrc fd=0 '!' "$(caps_for "$GST" "$RATE" "$CH")" '!' mixersink \
        < "$OFIFO" >/dev/null 2>&1 &
    gst=$!
    echo "$gst" > "$GSTPID"
    "$GAIN" "$VOLUMEF" "$CH" "$RATE" "$EQF" < "$FIFO" > "$OFIFO" 2>/dev/null &
    echo $! > "$GAINPID"
    # ffmpeg's progress report grows for as long as it plays; only the latest
    # output time is kept
    awk -v out="$PROGF" '/^out_time_us=/ { print > out; close(out) }' \
        < "$PFIFO" >/dev/null 2>&1 &
    echo $! > "$AWKPID"
    echo "$START $SPEED" > "$STARTF"
    rm -f "$BASE/paused_by"
    set_status playing
    [ -n "$KEEP" ] || sleep_arm "$SLEEP"
    # No -re: mixersink's queue is ~93 ms, so real-time pacing starves it on
    # any disk stall; the FIFO paces ffmpeg instead and absorbs the stalls.
    # The watcher records how the stream ended once the last sample has been
    # played, unless a newer command has replaced this stream (the pid file
    # then names another process or none).
    (
        trap - EXIT
        case "$FILE" in
        *.ffconcat) set -- -f concat -safe 0 -i "$PLAYLIST" ;;
        *) set -- -ss "$START" -i "$FILE" ;;
        esac
        "$FFMPEG" -nostdin -y -v error -progress "$PFIFO" -stats_period 0.2 \
            -threads 2 -filter_threads 1 "$@" \
            -filter:a "atempo=$SPEED" -f s16le -ar "$RATE" -ac "$CH" "$FIFO" \
            >/dev/null 2>&1 &
        me=$!
        echo "$me" > "$FFPID"
        wait "$me"
        rc=$?
        gst=$(pid_from "$GSTPID")
        while [ "$rc" = 0 ] && alive "$gst"; do nap 200000; done
        lock "$(sh -c 'echo $PPID')"
        if [ "$(pid_from "$FFPID")" = "$me" ]; then
            sleep_off
            # a missing part ends the sound the way the end of the book does
            heard=$(sed -n 's/^out_time_us=\([0-9]*\)$/\1/p' "$PROGF" 2>/dev/null | tail -n 1)
            heard=$(awk -v a="$START" -v s="$SPEED" -v o="${heard:-0}" 'BEGIN { printf "%.2f", a + s * o / 1000000 + 0.5 }')
            if [ "$rc" = 0 ] && ! part_there "$FILE" "$heard"; then
                echo part_missing > "$ERRORF"
                set_status error
            elif [ "$rc" = 0 ]; then
                set_status ended
            else
                echo ffmpeg_failed > "$ERRORF"
                set_status error
            fi
            rm -f "$FFPID" "$GSTPID" "$GAINPID" "$AWKPID" "$FIFO" "$PFIFO" "$OFIFO"
        fi
        unlock
    ) >/dev/null 2>&1 &
    # silence without an end is the worst of errors: say so instead
    (
        trap - EXIT
        n=0
        while [ "$n" -lt "$SOUND_WAIT" ]; do
            sleep 1
            n=$((n + 1))
            [ "$(pid_from "$GSTPID")" = "$gst" ] || exit 0
            grep -q '=[0-9]*[1-9]' "$PROGF" 2>/dev/null && exit 0
        done
        lock "$(sh -c 'echo $PPID')"
        if [ "$(pid_from "$GSTPID")" = "$gst" ] && [ "$(cat "$STATUSF")" = playing ]; then
            sleep_off
            kill_stream
            echo no_sound > "$ERRORF"
            set_status error
        fi
        unlock
    ) >/dev/null 2>&1 </dev/null &
    ;;
pause)
    sleep_off
    signal_stream STOP
    set_status paused
    ;;
resume)
    signal_stream CONT
    rm -f "$BASE/paused_by"
    set_status playing
    sleep_arm "${2:-$SLEEP_DEF}"
    ;;
stop)
    sleep_off
    kill_stream
    rm -f "$ERRORF"
    set_status stopped
    ;;
findaudio)
    # the audiobook whose file name, without extension, is the book's name
    want=$(printf '%s' "$2" | tr 'A-Z' 'a-z')
    [ -n "$want" ] || exit 1
    find "$AUDIO_ROOT" -maxdepth 4 -type f \( -iname '*.m4b' -o -iname '*.m4a' \
        -o -iname '*.ffconcat' -o -iname '*.mp3' -o -iname '*.ogg' -o -iname '*.opus' \) 2>/dev/null |
    while IFS= read -r f; do
        name=$(basename "$f" | tr 'A-Z' 'a-z')
        if [ "${name%.*}" = "$want" ]; then echo "$f"; break; fi
    done
    ;;
listen)
    # one lipc listener for the headphone buttons (AVRCP) and the other
    # Bluetooth events; the plugin reads the new lines of $BASE/bt
    alive "$(pid_from "$LPID")" && exit 0
    : > "$BASE/bt"
    lipc-wait-event -m com.lab126.btfd '*' >> "$BASE/bt" 2>/dev/null </dev/null &
    echo $! > "$LPID"
    ;;
unlisten)
    pid=$(pid_from "$LPID")
    [ -n "$pid" ] && kill "$pid" 2>/dev/null
    rm -f "$LPID"
    ;;
wifioff)
    # KOReader's Wi-Fi switch sets com.lab126.cmd wirelessEnable 0, the switch
    # for every radio, which takes Bluetooth down too; wifid enable 0 alone is
    # undone by the connection manager within seconds. Telling the connection
    # manager to keep the wifi interface disabled holds Wi-Fi off while the
    # radio switch stays on, so Bluetooth stays up. Checked on a Paperwhite 5,
    # firmware 5.19.2: Wi-Fi stays off, headphones reconnect in about 2 s.
    echo "{ wifi = (1), wan = (0) }" | lipc-hash-prop com.lab126.cmd disableInterfaces >/dev/null 2>&1
    lipc-set-prop -i com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
    ;;
wifion)
    echo "{ wifi = (0), wan = (0) }" | lipc-hash-prop com.lab126.cmd disableInterfaces >/dev/null 2>&1
    lipc-set-prop -i com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1
    lipc-set-prop -i com.lab126.wifid enable 1 >/dev/null 2>&1
    ;;
headphones)
    if [ "$(bt_state)" = 2 ]; then echo connected; else echo "not connected"; fi
    ;;
sleep)
    [ "$(cat "$STATUSF" 2>/dev/null)" = playing ] && sleep_arm "${2:-$SLEEP_DEF}"
    ;;
volume)
    case "${2:-}" in
    '') ;;
    *[!0-9]*|????*) echo "volume: 0 to 100" >&2; exit 2 ;;
    *) v=$2; [ "$v" -gt 100 ] && v=100
        volume_set "$v" ;;
    esac
    volume_now
    ;;
eq)
    if [ -n "${2:-}" ]; then
        set -f
        eq_ok "$2" || { echo "eq: six whole numbers from -12 to 12" >&2; exit 2; }
        echo "$2" > "$EQF.$$" && mv -f "$EQF.$$" "$EQF"
        echo "$2" > "$EQ_KEEP" 2>/dev/null
    fi
    eq_now
    ;;
keep)
    volume_now > "$BASE/keep.$$" && cat "$BASE/keep.$$" > "$VOL_KEEP" 2>/dev/null
    eq_now > "$BASE/keep.$$" && cat "$BASE/keep.$$" > "$EQ_KEEP" 2>/dev/null
    rm -f "$BASE/keep.$$"
    ;;
bton) bt_switch 1 ;;
btoff) bt_switch 0 ;;
btscan) lipc-set-prop -i com.lab126.btfd DiscoverA2DP "$([ "${2:-1}" = 0 ] && echo 0 || echo 1)" >/dev/null 2>&1 ;;
btlist)
    st=$(bt_state)
    echo "state ${st:-?}"
    case "$st" in 1|2)
        bt_devices ListPaired paired 1
        bt_devices ListDiscovered found 0 ;;
    esac
    ;;
btconnect|btdisconnect|btpair|btforget)
    bt_address "${2:-}" || { echo "$1: an address like 00:11:22:33:44:55" >&2; exit 2; }
    case "$1" in
    btconnect) bt_connect "$2" ;;
    btdisconnect) lipc-set-prop -s com.lab126.btfd Disconnect "$2" >/dev/null 2>&1 ;;
    btforget) lipc-set-prop -s com.lab126.btfd Unbond "$2" >/dev/null 2>&1 ;;
    btpair)
        lipc-set-prop -i com.lab126.btfd DiscoverA2DP 0 >/dev/null 2>&1
        lipc-set-prop -s com.lab126.btfd Bond "$2" >/dev/null 2>&1
        # once paired it is connected to
        until=$(( $(date +%s) + 25 ))
        while [ "$(date +%s)" -le "$until" ]; do
            sleep 1
            [ -n "$(bt_devices ListPaired paired 1 | awk -v a="$2" '$2 == a { print 1 }')" ] || continue
            sleep 2
            bt_connect "$2"
            break
        done ;;
    esac
    ;;
radios)
    echo "wifi=$(lipc-get-prop com.lab126.wifid enable 2>/dev/null) cm=$(lipc-get-prop com.lab126.wifid cmState 2>/dev/null) bt=$(bt_state)"
    ;;
*)
    echo "usage: coreader_player.sh play|pause|resume|stop|findaudio|listen|unlisten|wifioff|wifion|radios|headphones|sleep|volume|eq|keep|bton|btoff|btlist|btscan|btconnect|btdisconnect|btpair|btforget ..." >&2
    exit 2
    ;;
esac
