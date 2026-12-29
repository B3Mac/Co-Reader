#!/bin/sh
# Tests for coreader_player.sh that run off the Kindle (no lipc, no GStreamer).
# Run from the repository root: sh tests/test_player.sh
set -u
PLAYER="$(pwd)/plugin/coreader.koplugin/coreader_player.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fails=0; count=0

check() {
    count=$((count + 1))
    if [ "$2" != "$3" ]; then
        fails=$((fails + 1))
        echo "FAIL $1: got '$2', want '$3'" >&2
    fi
}

SH=${TEST_SH:-sh}
run() { BASE="$TMP/state" AUDIO_ROOT="$TMP/books" $SH "$PLAYER" "$@"; }

sh -n "$PLAYER"; check "syntax" "$?" 0

mkdir -p "$TMP/books/audiobooks/Some Dir" "$TMP/state"
: > "$TMP/books/audiobooks/Some Dir/My Book.M4B"
: > "$TMP/books/audiobooks/My Book Two.mp3"
: > "$TMP/books/audiobooks/other.m4b"

check "findaudio name with spaces, any case" "$(run findaudio "my book")" "$TMP/books/audiobooks/Some Dir/My Book.M4B"
check "findaudio exact name only" "$(run findaudio "My Book T")" ""
check "findaudio no match" "$(run findaudio "absent")" ""
check "findaudio empty stem fails" "$(run findaudio ""; echo $?)" 1

FFMPEG_PATH=/nonexistent run play "$TMP/books/audiobooks/other.m4b" 0 1.0 "Book -n"
check "play without ffmpeg: status" "$(cat "$TMP/state/status")" error
check "an error is recorded for the book played" "$(cat "$TMP/state/book")" "Book -n"
check "play without ffmpeg: reason" "$(cat "$TMP/state/error")" ffmpeg_missing

FFMPEG_PATH=/bin/echo run play "$TMP/books/nothing.m4b" 0 1.0
check "play missing audio: reason" "$(cat "$TMP/state/error")" audio_missing

if [ ! -x /usr/bin/gst-launch-0.10 ] && [ ! -x /usr/bin/gst-launch-1.0 ] && [ ! -x /usr/bin/gst-launch ]; then
    FFMPEG_PATH=/bin/echo run play "$TMP/books/audiobooks/other.m4b" 0 1.0
    check "play without gstreamer: reason" "$(cat "$TMP/state/error")" no_gstreamer
fi

run stop
check "stop: status" "$(cat "$TMP/state/status")" stopped
check "stop clears the error" "$(run stop; cat "$TMP/state/status")" stopped

run bogus 2>/dev/null; check "unknown command exit code" "$?" 2

# listen starts one Bluetooth listener and keeps it; unlisten stops it
mkdir -p "$TMP/bin"
cat > "$TMP/bin/lipc-wait-event" <<'EOS'
#!/bin/sh
echo "BTavrcpCommand 0"
exec sleep 30
EOS
chmod 755 "$TMP/bin/lipc-wait-event"
lrun() { PATH="$TMP/bin:$PATH" run "$@"; }
rm -f "$TMP/state/listen.pid"
lrun listen; sleep 1
lpid=$(cat "$TMP/state/listen.pid" 2>/dev/null)
check "listen without a pid file starts a listener" "$(kill -0 "${lpid:-x}" 2>/dev/null && echo up)" up
check "listener writes Bluetooth events" "$(cat "$TMP/state/bt")" "BTavrcpCommand 0"
lrun listen
check "second listen keeps the listener" "$(cat "$TMP/state/listen.pid")" "$lpid"
lrun unlisten; sleep 0.2
# in a container nothing may collect the ended process: a zombie is down too
case "$(ps -o stat= -p "${lpid:-0}" 2>/dev/null)" in ''|Z*) lstate=down ;; *) lstate=up ;; esac
check "unlisten stops it" "$lstate" down

# Headphones: the Kindle drops them after a few idle minutes and does not
# bring them back; the player asks for them again by the addresses the Kindle
# keeps for reconnecting. Stand-ins for lipc: BTstate is read from a file,
# BTenable takes it from 0 (off) to 1, and Connect to the known address makes
# it 2 (connected); any other address never answers.
cat > "$TMP/bin/lipc-get-prop" <<EOS
#!/bin/sh
[ "\$2" = BTstate ] && cat "$TMP/btstate"
[ "\$2" = speakerVolume ] && cat "$TMP/vol"
EOS
cat > "$TMP/bin/lipc-set-prop" <<EOS
#!/bin/sh
echo "\$*" >> "$TMP/lipc.log"
[ "\$3 \$4" = "BTenable 1:6" ] && [ "\$(cat "$TMP/btstate")" = 0 ] && echo 1 > "$TMP/btstate"
[ "\$3 \$4" = "BTenable 0:6" ] && echo 0 > "$TMP/btstate"
[ "\$3" = Disconnect ] && echo 1 > "$TMP/btstate"
[ "\$3" = Bond ] && echo 1 > "$TMP/bonded"
[ "\$3" = Connect ] && [ "\$4" = "AA:BB:CC:6A:37:11" ] && echo 2 > "$TMP/btstate"
exit 0
EOS
chmod 755 "$TMP/bin/lipc-get-prop" "$TMP/bin/lipc-set-prop"
printf '[BT_RECONNECT_LIST]\nBT_RECONNECT_DEVICES=AA:BB:CC:6A:37:11;\n' > "$TMP/reconnect.conf"
printf '[BT_RECONNECT_LIST]\nBT_RECONNECT_DEVICES=11:22:33:44:55:66;\n' > "$TMP/silent.conf"
hrun() { BT_LIST="$TMP/reconnect.conf" lrun "$@"; }
echo 2 > "$TMP/btstate"
check "headphones connected" "$(hrun headphones)" connected
echo 1 > "$TMP/btstate"
check "headphones dropped" "$(hrun headphones)" "not connected"
echo 2 > "$TMP/btstate"

# The Bluetooth tab: the Kindle's lists as lipc-hash-prop prints them
cat > "$TMP/bin/lipc-hash-prop" <<EOS
#!/bin/sh
c=0; [ "\$(cat "$TMP/btstate")" = 2 ] && c=1
mine() { printf 'Hash Index: 0\n\tbd_name = "My "Best" Buds 3"\n\tbd_address = "AA:BB:CC:6A:37:11"\n\tis_connected = (%s)\n\tis_paired = (1)\n\n' "\$c"; }
new() { printf 'Hash Index: 1\n\tbd_name = "New = Ones"\n\tbd_address = "11:22:33:44:55:66"\n\tis_connected = (0)\n\tis_paired = (%s)\n\n' "\$1"; }
case "\$3" in
ListPaired) mine; [ -f "$TMP/bonded" ] && new 1 ;;
ListConnected) [ "\$c" = 1 ] && mine ;;
ListDiscovered) mine; new "\$([ -f "$TMP/bonded" ] && echo 1 || echo 0)" ;;
esac
exit 0
EOS
cat > "$TMP/bin/dbus-send" <<EOS
#!/bin/sh
echo "\$*" >> "$TMP/dbus.log"
EOS
chmod 755 "$TMP/bin/lipc-hash-prop" "$TMP/bin/dbus-send"
check "devices, connected" "$(hrun btlist | tr '\n' '|')" \
    'state 2|paired AA:BB:CC:6A:37:11 connected My "Best" Buds 3|found 11:22:33:44:55:66 - New = Ones|'
hrun btdisconnect AA:BB:CC:6A:37:11
check "devices, not connected" "$(hrun btlist | sed -n 1,2p | tr '\n' '|')" 'state 1|paired AA:BB:CC:6A:37:11 - My "Best" Buds 3|'
hrun btoff; check "Bluetooth off" "$(hrun btlist | tr '\n' '|')" "state 0|"
hrun btconnect AA:BB:CC:6A:37:11; check "connecting switches it on" "$(hrun btlist | head -1)" "state 2"
hrun btoff; hrun bton; check "Bluetooth on" "$(hrun btlist | head -1)" "state 1"
: > "$TMP/lipc.log"
for bad in "" "AA:BB" 'AA:BB:CC:6A:37:1$' "AA:BB:CC:6A:37:11 x" "-s"; do
    hrun btconnect "$bad" 2>/dev/null; check "address '$bad' refused" "$? $(grep -c . "$TMP/lipc.log")" "2 0"
done
echo 2 > "$TMP/btstate"; hrun btpair 11:22:33:44:55:66
check "pairing: the old ones go, then the new ones" "$(sed -n 's/.*btfd //p' "$TMP/lipc.log" | tr '\n' '|')" \
    "DiscoverA2DP 0|Bond 11:22:33:44:55:66|Disconnect AA:BB:CC:6A:37:11|Connect 11:22:33:44:55:66|"
rm -f "$TMP/bonded"; echo 2 > "$TMP/btstate"

# Volume. The stand-in for the Kindle's own behaves as it does: set in steps,
# read in percent, capped at 80. The slider must never write to it.
cat > "$TMP/bin/lipc-set-prop" <<EOS
#!/bin/sh
echo "\$*" >> "$TMP/lipc.log"
[ "\$3 \$4" = "BTenable 1:6" ] && [ "\$(cat "$TMP/btstate")" = 0 ] && echo 1 > "$TMP/btstate"
[ "\$3 \$4" = "BTenable 0:6" ] && echo 0 > "$TMP/btstate"
[ "\$3" = Disconnect ] && echo 1 > "$TMP/btstate"
[ "\$3" = Bond ] && echo 1 > "$TMP/bonded"
[ "\$3" = Connect ] && [ "\$4" = "AA:BB:CC:6A:37:11" ] && echo 2 > "$TMP/btstate"
if [ "\$2" = speakerVolume ]; then
    v=\$3; [ -f "$TMP/volbad" ] && [ "\$v" != 1 ] && v=8
    [ "\$v" -gt 8 ] && v=8
    [ -f "$TMP/vollag" ] && { (sleep 0.25; echo \$((v * 10)) > "$TMP/vol") & exit 0; }
    echo \$((v * 10)) > "$TMP/vol"
fi
exit 0
EOS
vrun() { PATH="$TMP/bin:$PATH" VOL_KEEP="$TMP/kept" EQ_KEEP="$TMP/kepteq" run "$@"; }
vols() { sed -n 's/.*speakerVolume //p' "$TMP/lipc.log" | tr '\n' ' '; }
echo 10 > "$TMP/vol"; : > "$TMP/lipc.log"
check "first volume" "$(vrun volume)" 50
check "volume set" "$(vrun volume 35) $(cat "$TMP/state/volume") $(cat "$TMP/kept")" "35 35 35"
check "volume to silent" "$(vrun volume 0) $(vrun volume)" "0 0"
check "volume to the top" "$(vrun volume 100)" 100
check "volume past the top" "$(vrun volume 250)" 100
for bad in 1000 abc -5 5x "1 2"; do
    vrun volume "$bad" 2>/dev/null; check "volume '$bad' refused" "$? $(cat "$TMP/state/volume")" "2 100"
done
vrun volume 40 >/dev/null; rm "$TMP/state/volume"
check "volume kept over a restart" "$(vrun volume)" 40
echo 900 > "$TMP/kept"; check "a broken kept volume is not used" "$(vrun volume)" 50
check "equalizer starts flat" "$(vrun eq)" "0 0 0 0 0 0"
check "equalizer set" "$(vrun eq "4 3 0 -1 -3 -12") / $(cat "$TMP/state/eq")" "4 3 0 -1 -3 -12 / 4 3 0 -1 -3 -12"
for bad in "1 2 3" "13 0 0 0 0 0" "0 0 0 0 0 0 0" "a b c d e f" "* 0 0 0 0 0" "01 0 0 0 0 0"; do
    vrun eq "$bad" 2>/dev/null; check "equalizer '$bad' refused" "$? $(cat "$TMP/state/eq")" "2 4 3 0 -1 -3 -12"
done
echo "1 1 1 1 1 1" > "$TMP/state/eq"; echo 45 > "$TMP/state/volume"; vrun keep; rm "$TMP/state/eq" "$TMP/state/volume"
check "volume and equalizer kept" "$(vrun volume) $(vrun eq)" "45 1 1 1 1 1 1"
vrun eq "0 0 0 0 0 0" >/dev/null
check "the slider never touches the Kindle's volume" "$(vols)" ""

# The play path with real ffmpeg and a stand-in for gst-launch that reads the
# FIFO at the rate a 44.1 kHz stereo sink would.
FF=$(command -v ffmpeg)
if [ -n "$FF" ]; then
    GST="$TMP/gst-launch-1.0"
    cat > "$GST" <<'EOS'
#!/bin/sh
while :; do
    n=$(dd bs=17640 count=1 iflag=fullblock 2>/dev/null | wc -c)
    [ "$n" -gt 0 ] || exit 0
    sleep 0.1
done
EOS
    chmod 755 "$GST"
    "$FF" -v error -y -f lavfi -i "anullsrc=r=44100:cl=stereo" -t 30 -c:a aac "$TMP/long.m4a"
    "$FF" -v error -y -f lavfi -i "anullsrc=r=44100:cl=stereo" -t 1 -c:a aac "$TMP/short.m4a"
    GAINP=$(pwd)/gain/pcmgain-host
    left() { ps -ax -o command 2>/dev/null | grep -F "$TMP" | grep -v grep | grep -c pcmgain; }
    prun() {
        PATH="$TMP/bin:$PATH" GAIN_PATH="${GAINP2:-$GAINP}" VOL_KEEP="$TMP/kept" EQ_KEEP="$TMP/kepteq" BT_LIST="${BT_LIST:-$TMP/reconnect.conf}" BASE="$TMP/state" \
            FFMPEG_PATH="$FF" GST_PATH="$GST" $SH "$PLAYER" "$@"
    }
    ours() { ps -ax -o command 2>/dev/null | grep -F "$TMP" | grep -v grep | grep -c -E 'ffmpeg|gst-launch'; }

    # quick taps: each play starts in the background, as the plugin runs it
    prun play "$TMP/long.m4a" 0 1.0 &
    sleep 0.3; prun play "$TMP/long.m4a" 5 1.0 &
    sleep 0.3; prun play "$TMP/long.m4a" 10 0.8 "Some Book" &
    sleep 7
    check "overlapping plays leave one stream (ffmpeg + gst)" "$(ours)" 2
    check "the last play wins" "$(cat "$TMP/state/start")" "10 0.8"
    check "play records the book its audio is for" "$(cat "$TMP/state/book" 2>/dev/null)" "Some Book"
    prun pause; prun resume
    check "pause and resume keep the book" "$(cat "$TMP/state/book" 2>/dev/null)" "Some Book"
    prun stop
    sleep 1
    check "overlapping plays then stop leave no stream" "$(ours)" 0
    check "overlapping plays then stop: status" "$(cat "$TMP/state/status")" stopped

    prun play "$TMP/long.m4a" 0 1.0
    sleep 2
    check "progress keeps only the last value" "$(wc -l < "$TMP/state/progress" | tr -d ' ')" 1
    check "progress is the output time" "$(grep -c '^out_time_us=[0-9]*$' "$TMP/state/progress")" 1
    prun pause
    a=$(cat "$TMP/state/progress"); sleep 1; b=$(cat "$TMP/state/progress")
    check "pause freezes the position" "$a" "$b"
    prun resume
    check "resume: status" "$(cat "$TMP/state/status")" playing
    prun stop

    # play brings dropped headphones back before it starts
    echo 1 > "$TMP/btstate"; : > "$TMP/lipc.log"
    prun play "$TMP/long.m4a" 0 1.0
    check "play reconnects the headphones" "$(cat "$TMP/btstate") $(cat "$TMP/state/status")" "2 playing"
    check "play asks for the known headphones once" "$(grep -c 'Connect AA:BB:CC:6A:37:11' "$TMP/lipc.log")" 1
    prun stop
    : > "$TMP/lipc.log"
    prun play "$TMP/long.m4a" 0 1.0
    check "play with headphones connected asks for nothing" "$(grep -c Connect "$TMP/lipc.log")" 0
    prun stop
    # with Bluetooth off, play switches it on and then asks for them
    echo 0 > "$TMP/btstate"
    prun play "$TMP/long.m4a" 0 1.0
    check "play with Bluetooth off connects" "$(cat "$TMP/btstate") $(cat "$TMP/state/status")" "2 playing"
    prun stop
    # and stops with a reason when none answers
    for list in none silent; do
        echo 1 > "$TMP/btstate"
        BT_WAIT=1 BT_LIST="$TMP/$list.conf" prun play "$TMP/long.m4a" 0 1.0
        check "play without headphones ($list): reason" \
            "$(cat "$TMP/state/status") $(cat "$TMP/state/error" 2>/dev/null)" "error no_headphones"
        check "play without headphones ($list): no stream" "$(ours)" 0
    done
    # a stop given while play waits for them wins
    echo 1 > "$TMP/btstate"
    BT_WAIT=6 BT_LIST="$TMP/silent.conf" prun play "$TMP/long.m4a" 0 1.0 &
    p=$!
    sleep 1; t0=$(date +%s); prun stop; t1=$(date +%s); wait "$p"
    check "stop during the wait: play gives way" "$? $(cat "$TMP/state/error" 2>/dev/null)" "0 "
    check "stop during the wait: stop does not wait it out" "$(( t1 - t0 < 4 ))" 1
    check "stop during the wait: status" "$(cat "$TMP/state/status")" stopped
    check "stop during the wait: no stream" "$(ours)" 0
    echo 2 > "$TMP/btstate"

    # the Kindle's own volume is held at 20 % whatever it was, up or down
    for was in 80 10 0 20; do
        : > "$TMP/lipc.log"; echo "$was" > "$TMP/vol"
        prun play "$TMP/long.m4a" 0 1.0
        w="2 "; [ "$was" = 20 ] && w=""
        check "Kindle volume from $was" "$(cat "$TMP/state/status") $(cat "$TMP/vol") $(vols)" "playing 20 $w"
        prun stop
    done
    check "stop leaves no volume control running" "$(left)" 0
    echo 10 > "$TMP/vol"; : > "$TMP/vollag"; : > "$TMP/lipc.log"
    prun play "$TMP/long.m4a" 0 1.0
    check "a slow answer is waited for" "$(cat "$TMP/state/status") $(vols)" "playing 2 "
    prun stop; rm "$TMP/vollag"
    # and nothing plays when it cannot be trusted
    echo 10 > "$TMP/vol"; : > "$TMP/volbad"; : > "$TMP/lipc.log"
    prun play "$TMP/long.m4a" 0 1.0
    check "a wrong answer: nothing plays, lowest volume" \
        "$(cat "$TMP/state/status") $(cat "$TMP/state/error") $(vols)$(cat "$TMP/vol") $(ours)" "error no_volume 2 1 10 0"
    rm "$TMP/volbad"
    GAINP2=/nonexistent prun play "$TMP/long.m4a" 0 1.0
    check "without the volume control nothing plays" "$(cat "$TMP/state/status") $(cat "$TMP/state/error") $(ours)" "error no_volume 0"

    # what reaches the headphones follows the volume, live
    "$FF" -v error -y -f lavfi -i "sine=frequency=440:sample_rate=44100,volume=6,aformat=channel_layouts=stereo" -t 30 -c:a aac "$TMP/tone.m4a"
    cat > "$TMP/gst-record" <<EOS
#!/bin/sh
exec "$TMP/sink" "$TMP/heard.raw"
EOS
    cat > "$TMP/sink" <<'EOS'
#!/usr/bin/env python3
import sys, time
out = open(sys.argv[1], "wb"); n = 0; t0 = time.time()
while True:
    b = sys.stdin.buffer.read1(4096)
    if not b: break
    out.write(b); out.flush(); n += len(b)
    w = n / 176400 - (time.time() - t0)
    if w > 0: time.sleep(w)
EOS
    chmod 755 "$TMP/sink" "$TMP/gst-record"
    vrun volume 100 >/dev/null
    PATH="$TMP/bin:$PATH" GAIN_PATH="$GAINP" VOL_KEEP="$TMP/kept" EQ_KEEP="$TMP/kepteq" BT_LIST="$TMP/reconnect.conf" BASE="$TMP/state" \
        FFMPEG_PATH="$FF" GST_PATH="$TMP/gst-record" $SH "$PLAYER" play "$TMP/tone.m4a" 0 1.0
    sleep 3; vrun volume 50 >/dev/null; sleep 1.5; vrun volume 0 >/dev/null; sleep 1.5; prun stop
    check "heard: full, half as loud, silence" "$(python3 - "$TMP/heard.raw" <<'EOS'
import array, sys, math
a = array.array("h"); d = open(sys.argv[1], "rb").read(); a.frombytes(d[:len(d) // 2 * 2])
w = 8820  # 0.1 s of stereo
r = [math.sqrt(sum(x * x for x in a[i:i + w]) / w) for i in range(0, len(a) - w, w)]
full = max(r)
db = [20 * math.log10(x / full) if x else None for x in r]
half = sum(1 for x in db if x is not None and abs(x + 10) < 0.4)
print("silent start" if db[0] is None else "loud start", "half" if half >= 8 else half, "silence" if db[-5:] == [None] * 5 else db[-5:])
EOS
)" "silent start half silence"

    # The place in a book of parts. FFmpeg's own way of finding it fails for about
    # half of all places, so many are tried, each heard within the time a listener
    # would give it. The parts say where they are by their loudness.
    mkdir "$TMP/it's parts"
    for i in 0 1 2 3; do
        "$FF" -v error -y -f lavfi -i "sine=frequency=440:sample_rate=22050,volume=6,volume=-$((i * 12))dB" -t 60.01 -c:a aac "$TMP/it's parts/p00$i.m4a"
    done
    { echo "ffconcat version 1.0"; for i in 0 1 2 3; do printf 'file p00%s.m4a\nduration 60.010884\n' "$i"; done; } > "$TMP/it's parts/L.ffconcat"
    sed -n '/^list_from() {/,/^}/p' "$PLAYER" > "$TMP/list_from.sh"
    PLAYLIST="$TMP/pl.ffconcat"; bad=0
    for t in 0 0.5 30.33 59.9 60.010884 60.02 61 75.123 90 119.8 120.03 121.7 150.01 179.5 200.2 239.9; do
        PLAYLIST="$PLAYLIST" $SH -c '. "$1"; list_from "$2" "$3"' x "$TMP/list_from.sh" "$TMP/it's parts/L.ffconcat" "$t"
        "$FF" -nostdin -v error -f concat -safe 0 -i "$PLAYLIST" -t 0.1 -f s16le -ac 1 - > "$TMP/s.raw" 2> "$TMP/s.err"
        python3 - "$TMP/s.raw" "$t" <<'EOS' || { bad=$((bad + 1)); echo "place $t: $(head -c 200 "$TMP/s.err")" >&2; }
import array, math, sys
a = array.array("h"); a.frombytes(open(sys.argv[1], "rb").read()); a = a[len(a) // 2:]
db = 20 * math.log10(max(abs(x) for x in a) / 32768) if len(a) else -99
part = min(3, int(float(sys.argv[2]) / 60.010884))
top = 20 * math.log10(6 / 8)
sys.exit(0 if len(a) > 500 and abs(db - top + 12 * part) < 2 else print(sys.argv[2], "heard", round(db, 1), "part", part, len(a)) or 1)
EOS
    done
    check "every place in a book of parts is found" "$bad" 0
    PLAYLIST="$PLAYLIST" $SH -c '. "$1"; list_from "$2" 999' x "$TMP/list_from.sh" "$TMP/it's parts/L.ffconcat"
    check "past the end: the last moment" "$(grep -c '^file' "$PLAYLIST") $(sed -n 's/^duration //p' "$PLAYLIST")" "1 1.000000"
    # and in the player, on into the next part
    prun play "$TMP/it's parts/L.ffconcat" 58.5 1.0; sleep 4
    check "from one part into the next" "$(cat "$TMP/state/status") $(( $(sed 's/out_time_us=//' "$TMP/state/progress") > 2000000 ))" "playing 1"
    prun stop
    # a decoder that gives nothing is an error, not silence without an end
    printf '#!/bin/sh\nexec sleep 60\n' > "$TMP/mute-ffmpeg"; chmod 755 "$TMP/mute-ffmpeg"
    PATH="$TMP/bin:$PATH" GAIN_PATH="$GAINP" VOL_KEEP="$TMP/kept" EQ_KEEP="$TMP/kepteq" BT_LIST="$TMP/reconnect.conf" BASE="$TMP/state" SOUND_WAIT=2 \
        FFMPEG_PATH="$TMP/mute-ffmpeg" GST_PATH="$GST" $SH "$PLAYER" play "$TMP/long.m4a" 0 1.0
    sleep 5; check "no sound: said, and cleared away" "$(cat "$TMP/state/status") $(cat "$TMP/state/error") $(ours)" "error no_sound 0"
    # the Kindle's Bluetooth is told, or it drops the headphones after 20 minutes
    : > "$TMP/dbus.log"
    prun play "$TMP/long.m4a" 0 1.0; prun pause; prun resume; prun stop
    check "the Kindle knows when it plays" "$(sed 's/.*Playback//' "$TMP/dbus.log" | tr '\n' ' ')" "Stopped Started Stopped Started Stopped "

    # a long book in parts, not all of them there
    mkdir "$TMP/parts"
    for i in 0 1 2; do cp "$TMP/short.m4a" "$TMP/parts/p00$i.m4a"; done
    printf 'ffconcat version 1.0\nfile p000.m4a\nduration 1.0\nfile p001.m4a\nduration 1.0\nfile p002.m4a\nduration 1.0\n' > "$TMP/parts/B.ffconcat"
    prun play "$TMP/parts/B.ffconcat" 0 1.0; sleep 6
    check "all parts there: ends" "$(cat "$TMP/state/status")" ended
    rm "$TMP/parts/p001.m4a"
    prun play "$TMP/parts/B.ffconcat" 1.5 1.0
    check "starting in a missing part" "$(cat "$TMP/state/status") $(cat "$TMP/state/error") $(ours)" "error part_missing 0"
    prun play "$TMP/parts/B.ffconcat" 0 1.0; sleep 4
    check "running into a missing part" "$(cat "$TMP/state/status") $(cat "$TMP/state/error")" "error part_missing"
    prun play "$TMP/parts/B.ffconcat" 2.2 1.0; sleep 4
    check "the part after it plays to the end" "$(cat "$TMP/state/status")" ended

    # sleep timer: every play and resume starts one, and it pauses the audio
    : > "$TMP/lipc.log"
    prun play "$TMP/long.m4a" 0 1.0 Book 2
    check "timer set" "$( [ -s "$TMP/state/sleep.at" ] && echo yes)" yes
    check "kept awake while playing" "$(sed -n 's/.*preventScreenSaver //p' "$TMP/lipc.log" | tail -1)" 1
    sleep 4
    check "timer pauses" "$(cat "$TMP/state/status") $(cat "$TMP/state/paused_by")" "paused timer"
    check "timer leaves the stream there to go on" "$(ours)" 2
    check "may sleep once paused" "$(sed -n 's/.*preventScreenSaver //p' "$TMP/lipc.log" | tail -1)" 0
    check "used-up timer gone" "$(ls "$TMP/state" | grep -c '^sleep')" 0
    prun resume 3
    check "resume starts the next one" "$(cat "$TMP/state/status") $(ls "$TMP/state" | grep -c '^sleep')$(ls "$TMP/state" | grep -c paused_by)" "playing 20"
    sleep 5
    check "and that one pauses too" "$(cat "$TMP/state/status")" paused
    prun play "$TMP/long.m4a" 0 1.0 Book 60; t=$(cat "$TMP/state/sleep.at")
    sleep 1; prun play "$TMP/long.m4a" 5 1.0 Book 60 keep
    check "skipping keeps the running timer" "$(cat "$TMP/state/sleep.at")" "$t"
    prun pause; sleep 1; prun play "$TMP/long.m4a" 5 1.0 Book 60 keep
    check "skipping from a pause starts a new one" "$(( $(cat "$TMP/state/sleep.at") > t ))" 1
    prun sleep 2; sleep 4
    check "timer changed while playing" "$(cat "$TMP/state/status")" paused
    prun play "$TMP/long.m4a" 0 1.0 Book 2; prun play "$TMP/long.m4a" 0 1.0 Book 60; sleep 4
    check "an old timer does not stop a new play" "$(cat "$TMP/state/status")" playing
    prun sleep 0; check "timer off" "$(ls "$TMP/state" | grep -c '^sleep')" 0
    prun stop
    prun play "$TMP/long.m4a" 0 1.0 Book
    left=$(( $(cat "$TMP/state/sleep.at") - $(cut -d. -f1 /proc/uptime) ))
    check "15 minutes when nothing is said" "$(( left >= 898 && left <= 900 ))" 1
    prun stop
    check "stop clears the timer" "$(ls "$TMP/state" | grep -c '^sleep')" 0

    prun play "$TMP/short.m4a" 0 1.0
    sleep 4
    check "stream end: status" "$(cat "$TMP/state/status")" ended
    check "stream end: pid files gone" "$(ls "$TMP/state" | grep -c '\.pid$')" 0
    check "stream end: no process left" "$(ours) $(left)" "0 0"
fi

echo "player: $count checks, $fails failed"
[ "$fails" = 0 ]
