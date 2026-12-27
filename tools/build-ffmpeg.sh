#!/bin/sh
# build-ffmpeg.sh: the decoder for the Kindle, from FFmpeg's own source.
#
#   tools/build-ffmpeg.sh OUT_FILE [SOURCE_ARCHIVE]
#
# Builds a static ARMv7 hard-float ffmpeg that can only do what the player
# needs: read an audiobook from a file and write plain sound. No network, no
# video. About 2 MB, LGPL 2.1 or later. With SOURCE_ARCHIVE the exact source is
# saved too, as the licence asks of whoever passes the program on.
#
# Needs git, make, xz and gcc-arm-linux-gnueabihf.
set -eu
[ $# -ge 1 ] || { echo "usage: build-ffmpeg.sh OUT_FILE [SOURCE_ARCHIVE]" >&2; exit 2; }
TAG=n6.1.1
COMMIT=e38092ef9395d7049f871ef4d5411eb410e283e0
out=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
archive=${2:+$(cd "$(dirname "$2")" && pwd)/$(basename "$2")}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git clone -q --depth 1 --branch "$TAG" https://github.com/FFmpeg/FFmpeg.git "$work/src" 2>/dev/null
cd "$work/src"
[ "$(git rev-parse HEAD)" = "$COMMIT" ] || { echo "build-ffmpeg.sh: $TAG is not the expected source" >&2; exit 1; }
[ -n "$archive" ] && git archive --prefix="ffmpeg-$TAG/" HEAD | xz -T0 -6 > "$archive"

./configure --arch=arm --cpu=armv7-a --enable-cross-compile --target-os=linux \
    --cross-prefix=arm-linux-gnueabihf- --extra-cflags='-mfpu=neon -mfloat-abi=hard' --extra-ldflags=-static \
    --disable-everything --disable-autodetect --disable-doc --disable-debug --disable-network \
    --disable-shared --enable-static --disable-ffprobe --disable-ffplay \
    --disable-avdevice --disable-postproc --disable-swscale \
    --enable-protocol=file,pipe --enable-demuxer=mov,mp3,ogg,aac,concat \
    --enable-parser=aac,mpegaudio,opus,vorbis --enable-decoder=aac,mp3float,opus,vorbis,alac \
    --enable-encoder=pcm_s16le --enable-muxer=pcm_s16le \
    --enable-filter=atempo,aresample,aformat,anull,atrim > configure.log || { tail -20 configure.log ffbuild/config.log >&2; exit 1; }
make -j"$(nproc)" ffmpeg > make.log 2>&1 || { tail -30 make.log >&2; exit 1; }
arm-linux-gnueabihf-strip ffmpeg
cp ffmpeg "$out"
echo "$out: $(wc -c < "$out") bytes"
