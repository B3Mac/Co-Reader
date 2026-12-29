#!/bin/sh
# Talks to an Audiobookshelf server. One request, one answer in a file.
#
#   coreader_abs.sh get PATH OUT                      GET PATH
#   coreader_abs.sh push ITEM BASE POS DURATION OUT   save a place in the audiobook
#   coreader_abs.sh post SERVER PATH OUT              for signing in: POST PATH
#   coreader_abs.sh bytes PATH FROM TO                a piece of a file, to standard output
#
# OUT appears when it is done. Its first line says how it went:
#   ok | none (nothing there) | moved SECONDS | offline | denied | tls |
#   setup (address or key missing or malformed) | error WHAT
# and after "ok" comes what the server sent.
#
# push looks before it writes: BASE is the place both sides last agreed on ("-"
# for never), or a few of them with commas between, when it is not known which of
# our own saves arrived last. If the server is at none of them, somebody listened
# elsewhere; then nothing is written and the answer is "moved" with its place.
#
# post reads two lines from its standard input, a key (or an empty line) and what
# to send, and works on in the background. Neither is written to a file.
#
# bytes has no OUT: it ends with 0 when all of the piece came, or 20 offline (or the
# connection broke) | 21 denied | 22 tls | 23 setup | 24 none | 25 any other answer |
# 26 nobody takes what it brings.
#
# The address and the key are in a file, made by signing in or by hand:
#   server = http://192.168.1.10:13378
#   key = ...
# The key is given to curl on its standard input, never on a command line, where
# other programs could see it. Redirects are not followed, so it goes nowhere else.

BASE=${BASE:-/tmp/coreader}
ABS_CONF=${ABS_CONF:-/mnt/us/koreader/settings/coreader/audiobookshelf.txt}
CA_FILE=${CA_FILE:-/mnt/us/koreader/data/ca-bundle.crt}
umask 077
mkdir -p "$BASE" 2>/dev/null

setting() {
    sed -n "s/^[^a-z]*$1[[:space:]]*=[[:space:]]*//p" "$ABS_CONF" 2>/dev/null | head -n 1 | tr -d ' \t\r'
}

case "$1" in
get) OUT=$3 ;;
push) OUT=$6 ;;
post) OUT=$4 ;;
bytes) OUT=$BASE/abs.bytes.$$ ;;
*) echo "usage: coreader_abs.sh get PATH OUT | push ITEM BASE POS DURATION OUT | post SERVER PATH OUT" >&2; exit 2 ;;
esac
[ -n "$OUT" ] || exit 2
BODY=$OUT.$$.body
SEND=$OUT.$$.send

# the answer appears in one piece
answer() {
    [ -z "$PIECE" ] || case "$1" in setup) exit 23 ;; *) exit 25 ;; esac
    { echo "$1"; [ "$1" = ok ] && [ -f "$BODY" ] && cat "$BODY"; } > "$OUT.$$"
    mv -f "$OUT.$$" "$OUT"
    rm -f "$BODY" "$SEND"
    exit 0
}

PIECE=; [ "$1" != bytes ] || PIECE=1
SECRET=
if [ "$1" = post ]; then
    SERVER=$2
    IFS= read -r KEY
    IFS= read -r SECRET
else
    SERVER=$(setting server)
    KEY=$(setting key)
fi
SERVER=${SERVER%/}
case "$SERVER" in http://?*|https://?*) ;; *) answer setup ;; esac
case "$SERVER" in *[!A-Za-z0-9.:/_~%-]*) answer setup ;; esac
case "$KEY" in *[!A-Za-z0-9._~+/=-]*) answer setup ;; esac
[ -n "$KEY" ] || [ "$1" = post ] || answer setup

# what must not be seen, as lines of a curl config
secrets() {
    [ -n "$KEY" ] && printf 'header = "Authorization: Bearer %s"\n' "$KEY"
    [ -n "$SECRET" ] && printf 'header = "Content-Type: application/json"\ndata-raw = "%s"\n' \
        "$(printf '%s' "$SECRET" | sed 's/[\\"]/\\&/g')"
}

# METHOD PATH -> CODE; the server's answer in $BODY
request() {
    set -- -X "$1" "$SERVER$2"
    [ -f "$SEND" ] && set -- "$@" -H "Content-Type: application/json" --data-binary "@$SEND"
    [ -f "$CA_FILE" ] && set -- "$@" --cacert "$CA_FILE"
    CODE=$(secrets |
        curl -q -K - -s -o "$BODY" -w '%{http_code}' --connect-timeout 5 --max-time 20 "$@" 2>/dev/null)
    rc=$?
    case $rc in
    0) ;;
    5|6|7|28|52|56) answer offline ;;
    35|51|53|54|58|59|60|77|83|90|91) answer tls ;;
    *) answer "error curl $rc" ;;
    esac
    case "$CODE" in
    2??|404) ;;
    401|403) answer denied ;;
    *) answer "error http $CODE" ;;
    esac
}

# bytes $2 to $3 of $1
piece() {
    RANGE=$2-$3
    set -- "$SERVER$1"
    [ -f "$CA_FILE" ] && set -- "$@" --cacert "$CA_FILE"
    secrets | curl -q -K - -s -f -D "$OUT" -r "$RANGE" --connect-timeout 10 --speed-limit 100 --speed-time 40 "$@" 2>/dev/null
    rc=$?
    CODE=$(tr -d '\r' < "$OUT" 2>/dev/null | awk '/^HTTP\// { c = $2 } END { print c }')
    rm -f "$OUT"
    case $rc in
    0) [ "$CODE" = 206 ] && exit 0; exit 25 ;;
    22) case "$CODE" in 401|403) exit 21 ;; 404) exit 24 ;; 5??) exit 20 ;; *) exit 25 ;; esac ;;
    5|6|7|18|28|52|55|56) exit 20 ;;
    35|51|53|54|58|59|60|77|83|90|91) exit 22 ;;
    23|141) exit 26 ;;
    *) exit 25 ;;
    esac
}

number() { case "$1" in ''|*[!0-9.]*|*.*.*|.) return 1 ;; esac; }
# is $1 one of the places in the list $2?
known() {
    for k in $(echo "$2" | tr ',' ' '); do
        number "$k" && near "$1" "$k" && return 0
    done
    return 1
}
near() { awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; exit !(d < 2 && d > -2) }'; }

case "$1" in
bytes)
    case "$2" in /*) ;; *) exit 23 ;; esac
    case "$3$4" in ''|*[!0-9]*) exit 23 ;; esac
    piece "$2" "$3" "$4"
    ;;
post)
    (
        request POST "$3"
        [ "$CODE" = 404 ] && answer none
        answer ok
    ) </dev/null &
    ;;
get)
    request GET "$2"
    [ "$CODE" = 404 ] && answer none
    answer ok
    ;;
push)
    ITEM=$2; AGREED=$3; POS=$4; DUR=$5
    case "$ITEM" in ''|*[!A-Za-z0-9_-]*) answer "error item" ;; esac
    case "$AGREED" in -) ;; ''|*[!0-9.,]*) answer "error number" ;; esac
    number "$POS" && number "$DUR" || answer "error number"
    request GET "/api/me/progress/$ITEM"
    if [ "$CODE" != 404 ]; then
        THERE=$(tr -d ' \n' < "$BODY" | sed -n 's/^.*"currentTime":\([0-9.eE+-]*\).*$/\1/p')
        THERE=$(awk -v t="${THERE:-0}" 'BEGIN { printf "%.3f", t }')
        near "$THERE" "$POS" && { rm -f "$BODY"; answer ok; }
        # a place at the very start is no place: a record made by an ebook reader
        if ! near "$THERE" 0; then
            known "$THERE" "$AGREED" || answer "moved $THERE"
        fi
    fi
    awk -v p="$POS" -v d="$DUR" 'BEGIN {
        if (d > 0) printf "{\"currentTime\":%.3f,\"duration\":%.3f,\"progress\":%.6f}", p, d, (p < d ? p / d : 1)
        else printf "{\"currentTime\":%.3f}", p }' > "$SEND"
    request PATCH "/api/me/progress/$ITEM"
    [ "$CODE" = 404 ] && answer none
    rm -f "$BODY"
    answer ok
    ;;
esac
