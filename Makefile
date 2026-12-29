PREFIX ?= $(HOME)/.local
CFLAGS = -O2 -Wall -Wextra
ARMCC = arm-linux-gnueabihf-gcc
ARMFLAGS = -static -march=armv7-a -mfpu=vfpv3-d16

.PHONY: test install dist clean

test: gain/pcmgain-host
	luajit tests/lua/run.lua
	luajit tests/lua/sync.lua
	luajit tests/lua/smoke.lua
	luajit tests/lua/shell.lua
	sh tests/test_player.sh
	sh tests/test_split.sh
	python3 -m unittest discover -s tests

# the coreader-build command, linked into $(PREFIX)/bin
install:
	mkdir -p "$(PREFIX)/bin"
	ln -sf "$(CURDIR)/bin/coreader-build" "$(PREFIX)/bin/coreader-build"

gain/pcmgain-host: gain/pcmgain.c
	$(CC) $(CFLAGS) -o $@ $< -lm

dist/pcmgain-armhf: gain/pcmgain.c
	mkdir -p dist
	$(ARMCC) $(CFLAGS) $(ARMFLAGS) -o $@ $< -lm
	arm-linux-gnueabihf-strip $@

dist/ffmpeg-armhf:
	mkdir -p dist
	sh tools/build-ffmpeg.sh $@ dist/ffmpeg-n6.1.1-source.tar.xz

# everything for the Kindle in one zip, and FFmpeg's source to go with it
dist: dist/pcmgain-armhf dist/ffmpeg-armhf
	python3 tools/package.py dist/immersive-reader-kindle.zip --gain dist/pcmgain-armhf --ffmpeg dist/ffmpeg-armhf

clean:
	rm -rf dist gain/pcmgain-host
