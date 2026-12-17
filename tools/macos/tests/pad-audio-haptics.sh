#!/bin/sh
# Check the bridge's rumble path for a wired DualSense (the two motors played
# as sound on the pad's haptic audio channels in place of Core Haptics) with
# synthetic data: the report bytes, the variable, which HID device and which
# audio device belong to the pad, the amplitudes, the ramp and the samples.
# It also compiles the whole path into a probe, without running it.
#
#   tools/macos/tests/pad-audio-haptics.sh           synthetic checks (no device)
#   tools/macos/tests/pad-audio-haptics.sh --probe   manual: drives a connected
#       wired DualSense through the bridge's own code: the strong motor alone
#       for 2 s, the weak motor alone for 2 s, both for 2 s, then stop. It
#       writes the report to the pad and plays on its audio device. Hold the
#       pad. Not for unattended runs.
#
# PAD_AUDIO_ARCH=x86_64 builds both for the architecture the bridge has under
# an x86_64 Wine (run through Rosetta); unset, the host's.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
src="$root/tools/macos/metal-bridge-submit.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-pad-audio.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
arch=${PAD_AUDIO_ARCH:+-arch $PAD_AUDIO_ARCH}

preamble() {
    cat <<'SRC'
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hid/IOHIDLib.h>
#include <assert.h>
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef uint64_t u64;
SRC
}

# The level function and the floor's parser, which the path uses.
levels() {
    awk '/^static float gamepad_rumble_level\(/ { on = 1 }
         on { print }
         on && /^static float gamepad_rumble_floor_parse\(/ { last = 1 }
         last && /^}/ { exit }' "$src"
}

# The pure part: from the report size to the per-slot state, which starts the
# part that talks to devices.
{
    preamble
    levels
    sed -n '/^enum { PAD_AUDIO_REPORT = 48, PAD_AUDIO_CHANNELS = 4 };/,/^struct pad_audio {/p' "$src" | sed '$d'
    cat <<'SRC'
static const char *uid_out = "AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2133000:1";
static const char *uid_in = "AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2133000:2";
static const u64 here = 0x02133000;

static BOOL uid(const char *u, u64 location) { return pad_audio_uid_matches(u, location); }

static float peak(const float *s, uint32_t n)
{
    float m = 0.0f;
    for (uint32_t i = 0; i < n; i++) m = fmaxf(m, fabsf(s[i]));
    return m;
}

// Upward zero crossings: the tone's frequency over one second.
static unsigned rises(const float *s, uint32_t n)
{
    unsigned c = 0;
    for (uint32_t i = 1; i < n; i++) c += s[i - 1] < 0.0f && s[i] >= 0.0f;
    return c;
}

int main(void)
{
    @autoreleasepool {
        // The report: id 2, then 47 zero bytes, whatever the buffer held.
        uint8_t r[PAD_AUDIO_REPORT];
        memset(r, 0xa5, sizeof r);
        pad_audio_report(r);
        assert(sizeof r == 48 && r[0] == 0x02);
        for (size_t i = 1; i < sizeof r; i++) assert(r[i] == 0);

        // The variable: on unless 0 or off, exactly as MACBOX_PAD_USB_RUMBLE.
        assert(pad_audio_switch(NULL));
        assert(pad_audio_switch(""));
        assert(pad_audio_switch("1"));
        assert(pad_audio_switch("on"));
        assert(pad_audio_switch("00"));
        assert(pad_audio_switch(" 0"));
        assert(pad_audio_switch("OFF"));
        assert(!pad_audio_switch("0"));
        assert(!pad_audio_switch("off"));

        // The HID device: DualSense or DualSense Edge, the gamepad usage.
        assert(pad_audio_hid_dualsense(@0x054c, @0x0ce6, @1, @5));
        assert(pad_audio_hid_dualsense(@0x054c, @0x0df2, @1, @5));
        assert(!pad_audio_hid_dualsense(@0x054d, @0x0ce6, @1, @5));
        assert(!pad_audio_hid_dualsense(@0x054c, @0x09cc, @1, @5)); // a DualShock 4
        assert(!pad_audio_hid_dualsense(@0x054c, @0x0ce6, @1, @4));
        assert(!pad_audio_hid_dualsense(@0x054c, @0x0ce6, @12, @5));
        assert(!pad_audio_hid_dualsense(@"1356", @0x0ce6, @1, @5));
        assert(!pad_audio_hid_dualsense(@0x054c, @"3302", @1, @5));
        assert(!pad_audio_hid_dualsense(nil, @0x0ce6, @1, @5));
        assert(!pad_audio_hid_dualsense(@0x054c, nil, @1, @5));
        assert(!pad_audio_hid_dualsense(@0x054c, @0x0ce6, nil, @5));
        assert(!pad_audio_hid_dualsense(@0x054c, @0x0ce6, @1, nil));

        // Pairing: one DualSense controller, one DualSense pad, on USB.
        id none = [NSNull null];
        NSArray *wired = @[@0x02133000, @"USB"], *wireless = @[@0x4c0b1e, @"Bluetooth"];
        assert(pad_audio_pair(1, @[wired]) == 0);
        // Two interfaces of one pad (same location) are one pad.
        assert(pad_audio_pair(1, @[wired, @[@0x02133000, @"USB"]]) == 0);
        assert(pad_audio_pair(0, @[wired]) == -1);
        assert(pad_audio_pair(2, @[wired]) == -1);
        assert(pad_audio_pair(1, @[]) == -1);
        assert(pad_audio_pair(1, @[wireless]) == -1);
        // A wired and a wireless DualSense: which controller is which cannot
        // be told, by order or by name.
        assert(pad_audio_pair(1, @[wired, wireless]) == -1);
        assert(pad_audio_pair(1, @[wireless, wired]) == -1);
        assert(pad_audio_pair(2, @[wired, wireless]) == -1);
        assert(pad_audio_pair(2, @[wired, @[@0x02134000, @"USB"]]) == -1);
        assert(pad_audio_pair(1, @[wired, @[@0x02134000, @"USB"]]) == -1);
        // No location, or no transport.
        assert(pad_audio_pair(1, @[@[@0, @"USB"]]) == -1);
        assert(pad_audio_pair(1, @[@[none, @"USB"]]) == -1);
        assert(pad_audio_pair(1, @[@[@"2133000", @"USB"]]) == -1);
        assert(pad_audio_pair(1, @[@[@0x02133000, none]]) == -1);
        assert(pad_audio_pair(1, @[@[@0x02133000, @"usb"]]) == -1);
        assert(pad_audio_pair(1, @[wired, @[@0x02133000, @"Bluetooth"]]) == -1);

        // The audio device's UID and the HID location id.
        assert(uid(uid_out, here));
        assert(uid("AppleUSBAudioEngine:Sony Interactive Entertainment:DualSense Edge Wireless Controller:2133000:1", here));
        assert(uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wire:less:2133000:1", here));
        assert(uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2a33000:1", 0x2a33000));
        assert(uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2A33000:1", 0x2a33000));
        assert(uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:02133000:1", here));
        // The UID names the input device too: the channel count tells them apart.
        assert(uid(uid_in, here));
        // Another location, and locations one is a prefix or suffix of.
        assert(!uid(uid_out, 0x02134000));
        assert(!uid(uid_out, 0x213300));
        assert(!uid(uid_out, 0x21330000));
        assert(!uid(uid_out, 0x133000));
        assert(!uid(uid_out, 0x3000));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:21330001:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:213300:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:12133000:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:0x2133000:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:00000000002133000:1", here));
        assert(!uid(uid_out, 0));
        // Not Sony's, not Apple's USB audio driver, or not this shape.
        assert(!uid("AppleUSBAudioEngine:Generic:USB Audio:2133000:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainmen:Wireless Controller:2133000:1", here));
        assert(!uid("appleusbaudioengine:Sony Interactive Entertainment:Wireless Controller:2133000:1", here));
        assert(!uid("BuiltInSpeakerDevice", here));
        assert(!uid("", here));
        assert(!uid(NULL, here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:2133000:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment::2133000:1", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2133000", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2133000:", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller:2133000:x", here));
        assert(!uid("AppleUSBAudioEngine:Sony Interactive Entertainment:Wireless Controller::1", here));

        // The output device: the pad's UID and four output channels, once.
        NSArray *out4 = @[@(uid_out), @4], *in0 = @[@(uid_in), @0];
        NSArray *speakers = @[@"BuiltInSpeakerDevice", @2];
        assert(pad_audio_device_pick(@[speakers, in0, out4], here) == 2);
        assert(pad_audio_device_pick(@[out4, in0], here) == 0);
        assert(pad_audio_device_pick(@[in0], here) == -1);
        assert(pad_audio_device_pick(@[@[@(uid_in), @4]], here) == 0);
        assert(pad_audio_device_pick(@[out4, @[@(uid_in), @4]], here) == -1);
        assert(pad_audio_device_pick(@[out4, out4], here) == -1);
        assert(pad_audio_device_pick(@[@[@(uid_out), @2]], here) == -1);
        assert(pad_audio_device_pick(@[@[@(uid_out), @6]], here) == -1);
        assert(pad_audio_device_pick(@[out4], 0x02134000) == -1);
        assert(pad_audio_device_pick(@[@[@"AppleUSBAudioEngine:Generic:USB Audio:2133000:1", @4]], here) == -1);
        assert(pad_audio_device_pick(@[@[none, @4], out4], here) == 1);
        assert(pad_audio_device_pick(@[@[@(uid_out), none]], here) == -1);
        assert(pad_audio_device_pick(@[], here) == -1);

        // Amplitudes: off is silent, full is the gain, a motor that is on
        // starts at the floor, never falling as the speed rises, within 0..1.
        assert(pad_audio_gain > 0.0f && pad_audio_gain <= 1.0f);
        // The path reads the floor as for any DualSense: 0.10 by default.
        assert(gamepad_rumble_floor_parse(NULL, YES) == 0.10f);
        assert(gamepad_rumble_floor_parse("0", YES) == 0.0f);
        // The report goes out again well within a few seconds.
        assert(pad_audio_refresh_seconds > 0.0 && pad_audio_refresh_seconds <= 5.0);
        const float floors[] = {0.0f, 0.10f, 0.5f};
        for (size_t i = 0; i < sizeof floors / sizeof floors[0]; i++) {
            const float f = floors[i];
            assert(pad_audio_amplitude(0, f) == 0.0f);
            assert(pad_audio_amplitude(0xffff, f) == pad_audio_gain);
            assert(pad_audio_amplitude(0x10000, f) == pad_audio_gain);
            float last = pad_audio_amplitude(1, f);
            assert(last >= f * pad_audio_gain && last < (f + 0.001f) * pad_audio_gain);
            for (u64 s = 2; s <= 0xffff; s++) {
                const float a = pad_audio_amplitude(s, f);
                assert(a >= last && a <= 1.0f);
                last = a;
            }
        }
        assert(fabsf(pad_audio_amplitude(0xffff / 20, 0.10f) - 0.145f * pad_audio_gain) < 0.001f);

        // The ramp: 0 to 1 in 10 ms of samples, one step at a time, ending on
        // the target without passing it, both ways.
        const unsigned ramp = (unsigned)lround(0.010 * pad_audio_rate);
        assert(fabsf(pad_audio_ramp_step * (float)ramp - 1.0f) < 1e-4f);
        const float pairs[][2] = {{0.0f, 1.0f}, {1.0f, 0.0f}, {0.0f, 0.8f}, {0.8f, 0.08f},
                                  {0.3f, 0.3001f}, {0.5f, 0.5f}, {0.0f, 0.0f}};
        for (size_t i = 0; i < sizeof pairs / sizeof pairs[0]; i++) {
            const float from = pairs[i][0], to = pairs[i][1];
            const unsigned need = (unsigned)ceilf(fabsf(to - from) / pad_audio_ramp_step - 1e-3f);
            float level = from;
            unsigned steps = 0;
            while (level != to) {
                const float next = pad_audio_ramp(level, to);
                assert(fabsf(next - level) <= pad_audio_ramp_step * 1.0001f);
                assert(to > from ? next > level && next <= to : next < level && next >= to);
                level = next;
                assert(++steps <= need + 1);
            }
            assert(steps + 1 >= need && pad_audio_ramp(level, to) == to);
        }

        // The samples: one second of the strong motor at full speed and the
        // weak one at the floor.
        enum { N = 48000 };
        static float left[N], right[N];
        struct pad_audio_voice v = {0};
        atomic_store(&v.target[0], pad_audio_amplitude(0xffff, 0.10f));
        atomic_store(&v.target[1], pad_audio_amplitude(1, 0.10f));
        pad_audio_render(&v, left, right, N);
        // No jump at the start, within -1..1, at the target's height.
        assert(fabsf(left[0]) <= pad_audio_ramp_step && fabsf(right[0]) <= pad_audio_ramp_step);
        assert(peak(left, N) <= pad_audio_gain && peak(left, N) > 0.99f * pad_audio_gain);
        assert(peak(right, N) <= 0.081f && peak(right, N) > 0.079f);
        // Left plays the low tone, right the high one.
        assert(abs((int)rises(left, N) - (int)pad_audio_low_hz) <= 1);
        assert(abs((int)rises(right, N) - (int)pad_audio_high_hz) <= 1);
        // No sample jumps by more than the tone plus the ramp allow.
        for (uint32_t i = 1; i < N; i++) {
            assert(fabsf(left[i] - left[i - 1]) <= (float)(2 * M_PI * pad_audio_low_hz / pad_audio_rate) + pad_audio_ramp_step);
            assert(fabsf(right[i] - right[i - 1]) <= (float)(2 * M_PI * pad_audio_high_hz / pad_audio_rate) + pad_audio_ramp_step);
        }
        // The phase carries over from one buffer to the next.
        float joined[2 * 64], split[2 * 64], scratch[2 * 64];
        struct pad_audio_voice a = {0}, b = {0};
        atomic_store(&a.target[0], 0.5f);
        atomic_store(&b.target[0], 0.5f);
        pad_audio_render(&a, joined, scratch, 128);
        pad_audio_render(&b, split, scratch, 64);
        pad_audio_render(&b, split + 64, scratch, 64);
        for (int i = 0; i < 128; i++) assert(fabsf(joined[i] - split[i]) < 1e-6f);
        // Stopped: silence within 10 ms, then exactly 0.
        atomic_store(&v.target[0], 0.0f);
        atomic_store(&v.target[1], 0.0f);
        pad_audio_render(&v, left, right, N / 10);
        for (uint32_t i = 0; i < N / 10; i++) {
            if (i >= ramp) assert(left[i] == 0.0f && right[i] == 0.0f);
            assert(fabsf(left[i]) <= pad_audio_gain);
        }
    }
    puts("pad-audio-haptics: ok");
    return 0;
}
SRC
} > "$tmp/check.m"
xcrun clang $arch -Wall -Wextra -Werror -fobjc-arc -framework Foundation \
    -x objective-c "$tmp/check.m" -o "$tmp/check"

# The whole path as the bridge has it, on the bridge's haptics queue. Core
# Haptics is left out: the probe says when the bridge would fall back to it.
{
    preamble
    sed -n '/^enum { GAMEPAD_SLOTS = /p' "$src"
    sed -n '/^static dispatch_queue_t gamepad_haptics_queue(void)/,/^}/p' "$src"
    levels
    cat <<'SRC'
static void gamepad_haptics_rumble(u64 slot, GCController *controller, u64 low, u64 high)
{
    (void)controller;
    printf("slot %llu: the bridge would use Core Haptics now (low %llu, high %llu)\n",
           (unsigned long long)slot, (unsigned long long)low, (unsigned long long)high);
}
SRC
    awk '/^enum \{ PAD_AUDIO_REPORT = 48, PAD_AUDIO_CHANNELS = 4 \};/ { on = 1 }
         on { print }
         on && /^static void pad_audio_stop\(/ { last = 1 }
         last && /^}/ { exit }' "$src"
    cat <<'SRC'
static void rumble(GCController *pad, u64 low, u64 high, const char *what)
{
    printf("%s\n", what);
    fflush(stdout);
    dispatch_sync(gamepad_haptics_queue(), ^{
        if (!pad_audio_rumble(0, pad, low, high)) gamepad_haptics_rumble(0, pad, low, high);
    });
}

// Runs the main run loop (GameController's notifications) for that long; a
// run loop with nothing to run returns at once.
static void wait_for(double seconds)
{
    const CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + seconds;
    for (double left; (left = end - CFAbsoluteTimeGetCurrent()) > 0;)
        if (CFRunLoopRunInMode(kCFRunLoopDefaultMode, left, false) == kCFRunLoopRunFinished) usleep(10000);
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        const u64 level = argc > 1 ? strtoull(argv[1], NULL, 0) : 0x8000;
        GCController.shouldMonitorBackgroundEvents = YES;
        GCController *pad = nil;
        for (int i = 0; i < 30 && !pad; i++) {
            wait_for(0.1);
            for (GCController *c in [GCController controllers])
                if (c.extendedGamepad) { pad = c; break; }
        }
        if (!pad) { puts("no controller"); return 1; }
        printf("slot 0: %s (%s)\n", pad.vendorName.UTF8String ?: "?",
               [pad.extendedGamepad isKindOfClass:[GCDualSenseGamepad class]] ? "DualSense" : "not a DualSense");
        rumble(pad, 0, 0, "looking up the pad's HID and audio devices");
        if (!pad_audio_slots[0].unit) { puts("no wired DualSense set up: nothing played"); return 1; }
        wait_for(1.0);
        printf("strong motor (left, %.0f Hz) at %llu for 2 s\n", pad_audio_low_hz, (unsigned long long)level);
        rumble(pad, level, 0, "on");
        wait_for(2.0);
        printf("weak motor (right, %.0f Hz) at %llu for 2 s\n", pad_audio_high_hz, (unsigned long long)level);
        rumble(pad, 0, level, "on");
        wait_for(2.0);
        rumble(pad, level, level, "both motors for 2 s");
        wait_for(2.0);
        rumble(pad, 0, 0, "stop");
        wait_for(0.5);
        dispatch_sync(gamepad_haptics_queue(), ^{ pad_audio_stop(0); });
        puts("done");
    }
    return 0;
}
SRC
} > "$tmp/probe.m"
xcrun clang $arch -Wall -Wextra -Werror -Wno-unused-function -fobjc-arc \
    -framework Foundation -framework GameController -framework IOKit -framework CoreFoundation \
    -framework AudioToolbox -framework CoreAudio \
    -x objective-c "$tmp/probe.m" -o "$tmp/probe"

if [ "${1:-}" = --probe ]; then
    shift
    "$tmp/probe" "$@"
else
    "$tmp/check"
fi
