#!/bin/sh
# Opens Immersive Reader when the Kindle has started, and again if it falls over.
# Run by /etc/upstart/immersive.conf; see setup.sh.
#
# It stays closed, and the Kindle is as Amazon made it,
#   - after "Exit to Kindle" in the app, until the next start;
#   - when a file whose name begins with NO-IMMERSIVE is at the top of the Kindle's drive;
#   - when the Kindle starts with its cable in a computer;
#   - when the app did not stay open three times in a row, also over restarts of the Kindle.
U=${KINDLE_DRIVE:-/mnt/us}
S=${KINDLE_STATE:-/var/local/immersive}
UDC=${KINDLE_UDC:-/sys/class/udc}
TILE="$U/documents/Immersive Reader.sh"
TRIES=3
STEADY=${STEADY:-60}        # seconds after which the app counts as having come up
HOME_WAIT=${HOME_WAIT:-60}  # seconds to wait for Amazon's home screen, which would paint over the app

mkdir -p "$S" || exit 0
[ ! -f "$S/start.log" ] || { tail -n 60 "$S/start.log" > "$S/start.log.new" && mv -f "$S/start.log.new" "$S/start.log"; }
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$S/start.log"; }
stay_closed() { log "left closed: $*"; exit 0; }
running() { pgrep -f '[r]eader\.lua' >/dev/null 2>&1; }

computer() {
    for f in "$UDC"/*/state; do
        [ "$(cat "$f" 2>/dev/null)" != configured ] || return 0
    done
    return 1
}

[ -f "$TILE" ] || stay_closed "no app"
! ls "$U" | grep -qi '^no-immersive' || stay_closed "a file says so"
! computer || stay_closed "a computer is connected"

i=0
while [ "$i" -lt "$HOME_WAIT" ]; do
    case "$(lipc-get-prop com.lab126.appmgrd activeApp 2>/dev/null)" in
        *KPPMainApp*|*booklet.home*) break ;;
    esac
    sleep 1
    i=$((i + 1))
done
sleep "${HOME_DRAWS:-3}"

while :; do
    ! running || stay_closed "open already"
    n=$(cat "$S/fails" 2>/dev/null)
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    if [ "$n" -ge "$TRIES" ]; then
        echo 0 > "$S/fails"
        stay_closed "it did not stay open $n times"
    fi
    echo $((n + 1)) > "$S/fails"
    sync
    log "opening, waited $i s for the home screen"
    (exec </dev/null >/dev/null 2>&1; sleep "$STEADY"; echo 0 > "$S/fails") &
    steady=$!
    sh -l "$TILE" </dev/null >/dev/null 2>&1
    rc=$?
    kill "$steady" 2>/dev/null
    if [ "$rc" -eq 0 ]; then
        echo 0 > "$S/fails"
        stay_closed "exit was chosen"
    fi
    log "ended by itself with $rc"
    sleep "${AGAIN:-2}"
done
