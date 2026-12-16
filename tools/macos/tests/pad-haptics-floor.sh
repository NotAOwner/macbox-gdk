#!/bin/sh
# Check the floor the bridge puts under Core Haptics rumble levels, with
# synthetic data: the level a motor speed plays at, and how
# MACBOX_PAD_RUMBLE_FLOOR is read. Nothing is sent to a controller.
#
# PAD_HAPTICS_ARCH=x86_64 builds for the architecture the bridge has under an
# x86_64 Wine (run through Rosetta); unset, the host's.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
src="$root/tools/macos/metal-bridge-submit.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-pad-haptics.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
arch=${PAD_HAPTICS_ARCH:+-arch $PAD_HAPTICS_ARCH}

{
    cat <<'SRC'
#import <Foundation/Foundation.h>
#include <assert.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
typedef uint64_t u64;
SRC
    # From the level function to the end of the parser.
    awk '/^static float gamepad_rumble_level\(/ { on = 1 }
         on { print }
         on && /^static float gamepad_rumble_floor_parse\(/ { last = 1 }
         last && /^}/ { exit }' "$src"
    cat <<'SRC'
static float parse(const char *v, BOOL dualsense)
{
    return gamepad_rumble_floor_parse(v, dualsense);
}

int main(void)
{
    // Off stays off, full stays full, whatever the floor.
    const float floors[] = {0.0f, 0.05f, 0.10f, 0.2f, 0.5f};
    for (size_t i = 0; i < sizeof floors / sizeof floors[0]; i++) {
        assert(gamepad_rumble_level(0, floors[i]) == 0.0f);
        assert(gamepad_rumble_level(0xffff, floors[i]) == 1.0f);
        assert(gamepad_rumble_level(0x10000, floors[i]) == 1.0f);
    }

    // Floor 0 is the linear mapping the bridge had before, exactly.
    for (u64 s = 0; s <= 0xffff; s++)
        assert(gamepad_rumble_level(s, 0.0f) == (float)s / UINT16_MAX);

    // With a floor, every speed that is on plays at least at the floor, the
    // levels never fall as the speed rises, and they stay within 0..1.
    for (size_t i = 1; i < sizeof floors / sizeof floors[0]; i++) {
        const float f = floors[i];
        float last = gamepad_rumble_level(1, f);
        assert(last >= f && last < f + 0.001f);
        for (u64 s = 2; s <= 0xffff; s++) {
            const float l = gamepad_rumble_level(s, f);
            assert(l >= last && l <= 1.0f);
            last = l;
        }
    }
    // The measured case: 5% asked for plays at 14.5% on a 10% floor.
    assert(fabsf(gamepad_rumble_level(0xffff / 20, 0.10f) - 0.145f) < 0.001f);

    // The variable: anything but a fraction gives the default.
    const char *fallback[] = {NULL, "", "x", "abc", "0.2x", "0.2 ", "0,2", "nan", "NaN",
                              "inf", "-inf", "-0.1", "-1", "."};
    for (size_t i = 0; i < sizeof fallback / sizeof fallback[0]; i++) {
        assert(parse(fallback[i], YES) == 0.10f);
        assert(parse(fallback[i], NO) == 0.0f);
    }
    assert(parse("0", YES) == 0.0f && parse("0", NO) == 0.0f);
    assert(parse("0.0", YES) == 0.0f);
    assert(parse("0.2", YES) == 0.2f && parse("0.2", NO) == 0.2f);
    assert(parse("0.10", NO) == 0.10f);
    assert(parse("0.5", YES) == 0.5f && parse("0.5", NO) == 0.5f);
    assert(parse("0.9", YES) == 0.5f && parse("0.9", NO) == 0.5f);
    assert(parse("7", NO) == 0.5f);

    puts("pad-haptics-floor: ok");
    return 0;
}
SRC
} > "$tmp/check.m"
xcrun clang $arch -Wall -Wextra -Werror -fobjc-arc -framework Foundation \
    -x objective-c "$tmp/check.m" -o "$tmp/check"
"$tmp/check"
