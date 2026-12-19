#!/bin/sh
# Supply the unmodified coreaudio.c from the CrossOver source archive.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
file="$tmp/dlls/winecoreaudio.drv/coreaudio.c"
mkdir -p "$(dirname "$file")"
apply_patch_file() { patch -s -f "$file" <"$root/patches/$1.patch"; }
cp "$1" "$file"
apply_patch_file coreaudio-event-timer
cp "$file" "$tmp/base"
apply_patch_file coreaudio-follow-default-output
apply_patch_file coreaudio-follow-default-reopen
cp "$file" "$tmp/want"
for reopened in no yes; do
    cp "$tmp/base" "$file"
    apply_patch_file legacy/coreaudio-follow-default-output
    if [ "$reopened" = yes ]; then apply_patch_file coreaudio-follow-default-reopen; fi
    sh "$root/upgrade-coreaudio.sh" "$tmp"
    if [ "$reopened" = no ]; then apply_patch_file coreaudio-follow-default-reopen; fi
    cmp "$file" "$tmp/want"
    patch -s -R -f --dry-run "$file" <"$root/patches/coreaudio-follow-default-output.patch"
done
echo 'unrecognized source' >"$file"
if sh "$root/upgrade-coreaudio.sh" "$tmp" >/dev/null 2>&1; then exit 1; fi
grep -qx 'unrecognized source' "$file"
echo 'coreaudio-upgrade: ok'
