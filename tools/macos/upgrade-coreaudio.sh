#!/bin/sh
# A cached source tree can already have the original output patch, with
# or without the separate endpoint-reopen patch. Preserve unrelated edits.
set -eu
patches=$(CDPATH='' cd -- "$(dirname "$0")/patches" && pwd)
src=$1/dlls/winecoreaudio.drv/coreaudio.c
tmp=$(mktemp -d "$(dirname "$src")/.audio-upgrade.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
name=coreaudio-follow-default-output.patch
cp -p "$src" "$tmp/coreaudio.c"
patch -s -f -F 0 -R "$tmp/coreaudio.c" <"$patches/legacy/$name"
patch -s -f -F 0 "$tmp/coreaudio.c" <"$patches/$name"
mv "$tmp/coreaudio.c" "$src"
