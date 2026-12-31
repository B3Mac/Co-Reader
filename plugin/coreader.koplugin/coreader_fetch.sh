#!/bin/sh
# Fetches pages, covers and books for the "Get books" page. Works in the background; the answer is a file.
#
#   coreader_fetch.sh page URL OUT          OUT: a first line that says how it went, then what was sent
#   coreader_fetch.sh book URL DEST OUT     an EPUB to DEST; OUT gets the first line only
#   coreader_fetch.sh covers LIST           LIST: lines "URL DEST", small pictures, one after the other
#
# The first line: ok | offline | denied | none | tls | setup | exists | notabook | full | error WHAT
#
# A book is written to DEST.part and only takes its name when it is whole and really an EPUB. What is at DEST
# already is never written over.
#
# Only these places are asked: Project Gutenberg and the Internet Archive, over https, and the reader's own
# library, whose address, name and password are in LIB_CONF (server = , name = , password = ). The password is
# given to curl on its standard input, to that address alone, and redirects are not followed there.

LIB_CONF=${LIB_CONF:-/mnt/us/koreader/settings/coreader/library.txt}
CA_FILE=${CA_FILE:-/mnt/us/koreader/data/ca-bundle.crt}
AGENT="ImmersiveReader (KOReader plugin; github.com/B3Mac/co-reader)"
umask 022

setting() { sed -n "s/^$1[[:space:]]*=[[:space:]]*//p" "$LIB_CONF" 2>/dev/null | head -n 1 | tr -d '\r'; }

DO=$1; URL=$2
case "$DO" in
page) OUT=$3 ;;
book) DEST=$3; OUT=$4 ;;
covers) OUT= ;;
*) echo "usage: coreader_fetch.sh page URL OUT | book URL DEST OUT | covers LIST" >&2; exit 2 ;;
esac

answer() {
    rm -f "$PART"
    [ -n "$OUT" ] || exit 0
    { echo "$1"; [ "$1" = ok ] && [ -n "$BODY" ] && [ -f "$BODY" ] && cat "$BODY"; } > "$OUT.$$"
    rm -f "$BODY"
    mv -f "$OUT.$$" "$OUT"
    exit 0
}
PART=; BODY=

# who is asked: sets WHO, or fails
place() {
    case "$1" in *[\ \"\\\<\>]*) return 1 ;; esac
    case "$1" in
    https://www.gutenberg.org/*|https://archive.org/*) WHO=open; return 0 ;;
    esac
    # for the tests: a stand-in for the open places
    [ -n "$OPEN_TEST" ] && case "$1" in "$OPEN_TEST"/*) WHO=test; return 0 ;; esac
    LIB=$(setting server); LIB=${LIB%/}
    case "$LIB" in http://?*|https://?*) ;; *) return 1 ;; esac
    case "$1" in "$LIB"/*) WHO=own; return 0 ;; esac
    return 1
}

quoted() { printf '%s' "$1" | sed 's/[\\"]/\\&/g'; }
login() {
    [ "$WHO" = own ] || return 0
    NAME=$(setting name); PASSWORD=$(setting password)
    [ -z "$NAME" ] || printf 'user = "%s:%s"\n' "$(quoted "$NAME")" "$(quoted "$PASSWORD")"
}

# fetch URL FILE MOST SECONDS: sets RC and CODE
fetch() {
    set -- -g -o "$2" --max-filesize "$3" --max-time "$4" -A "$AGENT" "$1"
    case "$WHO" in
    open) set -- -L --max-redirs 5 --proto '=https' --proto-redir '=https' "$@" ;;
    test) set -- -L --max-redirs 5 "$@" ;;
    own) set -- --proto '=http,https' "$@" ;;
    esac
    [ -f "$CA_FILE" ] && set -- --cacert "$CA_FILE" "$@"
    CODE=$(login | curl -q -K - -s -w '%{http_code}' --connect-timeout 8 --speed-limit 200 --speed-time 40 "$@" 2>/dev/null)
    RC=$?
}
judge() {
    case $RC in
    0) ;;
    5|6|7|18|28|52|55|56) answer offline ;;
    35|51|53|54|58|59|60|77|83|90|91) answer tls ;;
    23) answer full ;;
    63) answer "error too big" ;;
    *) answer "error curl $RC" ;;
    esac
    case "$CODE" in
    2??) ;;
    401|403) answer denied ;;
    404|410) answer none ;;
    *) answer "error http $CODE" ;;
    esac
}

case "$DO" in
page)
    [ -n "$OUT" ] || exit 2
    BODY=$OUT.$$.body
    place "$URL" || answer setup
    fetch "$URL" "$BODY" 6000000 40
    judge
    answer ok
    ;;
book)
    [ -n "$OUT" ] && [ -n "$DEST" ] || exit 2
    place "$URL" || answer setup
    [ ! -e "$DEST" ] || answer exists
    PART=$DEST.part
    for try in 1 2 3; do
        fetch "$URL" "$PART" 300000000 1800
        case $RC in 18|28|52|55|56) sleep 2 ;; *) break ;; esac
    done
    judge
    # an EPUB is a zip that says so in its first bytes; anything else is a message or a login page
    [ "$(head -c 2 "$PART" 2>/dev/null)" = PK ] || answer notabook
    head -c 200 "$PART" | grep -q 'application/epub+zip' || grep -q 'META-INF/container.xml' "$PART" || answer notabook
    # whole: a zip ends with its table of contents
    tail -c 70000 "$PART" | grep -q "$(printf 'PK\005\006')" || answer notabook
    [ ! -e "$DEST" ] || answer exists
    mv "$PART" "$DEST" || answer full
    sync
    answer ok
    ;;
covers)
    while read -r U D; do
        [ -n "$D" ] && [ ! -e "$D" ] || continue
        place "$U" || continue
        fetch "$U" "$D.part" 2000000 20
        case "$RC$CODE" in 02??) mv -f "$D.part" "$D" ;; *) rm -f "$D.part"; [ "$RC" != 0 ] || : > "$D" ;; esac
        case $RC in 5|6|7) break ;; esac
    done < "$URL"
    rm -f "$URL"
    ;;
esac
