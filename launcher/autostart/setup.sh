#!/bin/sh
# Should Immersive Reader open by itself when the Kindle starts?
#   sh setup.sh on | off | status
# "on" puts one file next to Amazon's start files; "off" takes it away again.
HERE=$(cd "$(dirname "$0")" && pwd)
ETC=${KINDLE_UPSTART:-/etc/upstart}
JOB=$ETC/immersive.conf

rw() { [ -n "$KINDLE_UPSTART" ] || mount -o remount,rw /; }
ro() { [ -n "$KINDLE_UPSTART" ] || { sync; mount -o remount,ro /; }; }

case "$1" in
on)
    [ -d "$ETC" ] && [ -s "$HERE/immersive.conf" ] || { echo "not on this Kindle"; exit 1; }
    sh -n "$HERE/start.sh" || exit 1
    rw || { echo "the system is read only"; exit 1; }
    # whole or not at all
    cp "$HERE/immersive.conf" "$JOB.new" && chmod 644 "$JOB.new" && sync && mv -f "$JOB.new" "$JOB"
    rc=$?
    ro
    [ "$rc" -eq 0 ] && cmp -s "$HERE/immersive.conf" "$JOB" || { echo "could not be written"; exit 1; }
    echo on ;;
off)
    [ -e "$JOB" ] || { echo off; exit 0; }
    rw || { echo "the system is read only"; exit 1; }
    rm -f "$JOB" "$JOB.new"
    ro
    [ ! -e "$JOB" ] || { echo "could not be removed"; exit 1; }
    echo off ;;
status)
    [ -e "$JOB" ] && echo on || echo off ;;
*)
    echo "usage: setup.sh on|off|status" >&2
    exit 2 ;;
esac
