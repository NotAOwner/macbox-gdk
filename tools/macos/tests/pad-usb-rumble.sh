#!/bin/sh
# Check the bridge's rumble path for wired Xbox controllers (USB HID device
# in place of Core Haptics) with synthetic data: the packet bytes, the shape
# check on registry properties, and the pairing of controllers with devices.
# It also compiles the whole path into a probe, without running it.
#
#   tools/macos/tests/pad-usb-rumble.sh            synthetic checks (no device)
#   tools/macos/tests/pad-usb-rumble.sh --probe    manual: drives a connected
#       wired pad through the bridge's own code: a 0.5 s pulse, 4 s of
#       constant rumble (resent every second: feel for a jolt at each resend),
#       then stop. Hold the pad. Not for unattended runs.
#
# PAD_USB_ARCH=x86_64 builds both for the architecture the bridge has under
# an x86_64 Wine (run through Rosetta); unset, the host's.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
src="$root/tools/macos/metal-bridge-submit.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-pad-usb.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
arch=${PAD_USB_ARCH:+-arch $PAD_USB_ARCH}

preamble() {
    cat <<'SRC'
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/hid/IOHIDLib.h>
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
typedef uint64_t u64;
SRC
}

# The pure part: from the packet size to the declaration of the Core Haptics
# fallback, which starts the part that talks to devices.
{
    preamble
    sed -n '/^enum { PAD_USB_PACKET = 13 };/,/^static void gamepad_haptics_rumble(/p' "$src" | sed '$d'
    cat <<'SRC'
static NSData *bytes(const char *hex)
{
    NSMutableData *d = [NSMutableData data];
    for (unsigned v; sscanf(hex, " %2x", &v) == 1; hex += strspn(hex, " ") + 2) {
        const uint8_t b = (uint8_t)v;
        [d appendBytes:&b length:1];
    }
    return d;
}

// The descriptor the driver publishes for a wired pad, item by item.
#define GAMEPAD "05 01 09 05 a1 01 "                 /* desktop, gamepad, application */
#define VENDOR "06 00 ff 15 00 26 ff 00 "            /* vendor page, 0..255 */
#define OUT1(count) "85 01 09 01 75 08 95 " count " 91 02 "
#define OUT5 "85 05 09 05 75 08 95 04 91 02 "
#define IN7 "85 07 09 07 75 08 95 05 81 02 "
#define IN32 "85 20 09 20 75 08 95 12 81 02 "
#define END "c0"

static BOOL shape(id transport, id page, id usage, id classes, const char *descriptor)
{
    return pad_usb_shape(transport, page, usage, classes, descriptor ? bytes(descriptor) : nil);
}

int main(void)
{
    @autoreleasepool {
        // Levels: 0 stays 0, any other speed is at least 1, full speed is 100.
        assert(pad_usb_level(0) == 0);
        assert(pad_usb_level(1) == 1);
        assert(pad_usb_level(0x7fff) == 50);
        assert(pad_usb_level(0x8000) == 50);
        assert(pad_usb_level(0xfffe) == 100);
        assert(pad_usb_level(0xffff) == 100);
        assert(pad_usb_level(0x10000) == 100);
        for (u64 s = 1, last = 1; s <= 0xffff; s++) {
            const uint8_t l = pad_usb_level(s);
            assert(l >= 1 && l <= 100 && l >= last);
            last = l;
        }

        // Packets: header with sequence 0, both handle and trigger motors,
        // no trigger rumble, strong then weak, a bounded run, no repeats.
        uint8_t p[PAD_USB_PACKET];
        pad_usb_packet(p, 0xffff, 0x8000);
        const uint8_t full[PAD_USB_PACKET] = {9, 0, 0, 9, 0, 0x0f, 0, 0, 100, 50, 150, 0, 0};
        assert(!memcmp(p, full, sizeof p));
        pad_usb_packet(p, 1, 0);
        const uint8_t faint[PAD_USB_PACKET] = {9, 0, 0, 9, 0, 0x0f, 0, 0, 1, 0, 150, 0, 0};
        assert(!memcmp(p, faint, sizeof p));
        pad_usb_packet(p, 0, 0);
        const uint8_t stop[PAD_USB_PACKET] = {9, 0, 0, 9, 0, 0x0f, 0, 0, 0, 0, 0, 0, 0};
        assert(!memcmp(p, stop, sizeof p));
        for (u64 s = 0; s <= 0xffff; s += 0x101) {
            pad_usb_packet(p, s, 0xffff - s);
            assert(p[2] == 0 && p[12] == 0 && p[11] == 0);
        }
        // A dead process's pad stops within 2 s; the resend comes well
        // before the run ends.
        assert(pad_usb_run_ticks * 10 <= 2000);
        assert(pad_usb_run_ticks * 10 >= pad_usb_refresh_seconds * 1000 + 250);

        // The descriptor reader.
        NSData *d = bytes(GAMEPAD VENDOR OUT1("0c") OUT5 IN7 IN32 END);
        assert(d.length == 55);
        assert(pad_usb_output_bits(d.bytes, d.length, 1) == 96);
        assert(pad_usb_output_bits(d.bytes, d.length, 5) == 32);
        assert(pad_usb_output_bits(d.bytes, d.length, 7) == 0);
        assert(pad_usb_output_bits(d.bytes, d.length - 1, 1) == 96);
        assert(pad_usb_output_bits(d.bytes, d.length - 2, 1) == -1);

        // The shape: accepted as published, rejected for each near miss.
        NSArray *classes = @[@"PadModelGamepad", @"XboxHIDDevice", @"IOUserHIDDevice", @"IOHIDDevice", @"IOService", @"OSObject"];
        const char *published = GAMEPAD VENDOR OUT1("0c") OUT5 IN7 IN32 END;
        assert(shape(@"USB", @1, @5, classes, published));
        assert(!shape(@"USB", @1, @5, classes, GAMEPAD VENDOR OUT1("0b") OUT5 IN7 IN32 END));
        assert(!shape(@"USB", @1, @5, classes, GAMEPAD VENDOR OUT1("0d") OUT5 IN7 IN32 END));
        assert(!shape(@"USB", @1, @5, classes, GAMEPAD VENDOR OUT5 IN7 IN32 END));
        assert(!shape(@"USB", @1, @5, classes, GAMEPAD VENDOR "85 01 09 01 75 08 95 0c 81 02 " OUT5 IN7 IN32 END));
        assert(!shape(@"USB", @1, @5, classes, GAMEPAD VENDOR "a4 " OUT1("0c") "b4 " OUT5 IN7 IN32 END));
        assert(!shape(@"USB", @1, @5, classes, nil));
        assert(!shape(@"USB", @1, @4, classes, published));
        assert(!shape(@"USB", @2, @5, classes, published));
        assert(!shape(@"USB", @"1", @5, classes, published));
        assert(!shape(@"Bluetooth", @1, @5, classes, published));
        assert(!shape(@"usb", @1, @5, classes, published));
        assert(!shape(nil, @1, @5, classes, published));
        assert(!shape(@"USB", @1, @5, @[@"IOUserHIDDevice", @"IOHIDDevice"], published));
        assert(!shape(@"USB", @1, @5, @"XboxHIDDevice", published));
        assert(!shape(@"USB", @1, @5, nil, published));

        // Pairing.
        id none = [NSNull null];
        assert(pad_usb_pair(@[@"Controller"], 0, @[@"Controller"]) == 0);
        assert(pad_usb_pair(@[@"Controller"], 1, @[@"Controller"]) == -1);
        // A wireless pad of another name: no device.
        assert(pad_usb_pair(@[@"Wireless Pad"], 0, @[]) == -1);
        assert(pad_usb_pair(@[@"Wireless Pad"], 0, @[@"Controller"]) == -1);
        // Not an Xbox gamepad (another kind of pad before it).
        assert(pad_usb_pair(@[none, @"Controller"], 0, @[@"Controller"]) == -1);
        assert(pad_usb_pair(@[none, @"Controller"], 1, @[@"Controller"]) == 0);
        // Devices of other names in between.
        assert(pad_usb_pair(@[@"Controller"], 0, @[@"Other", @"Controller"]) == 1);
        // Enumeration order cannot disambiguate two identical pads.
        NSArray *two = @[@"Controller", none, @"Controller"];
        assert(pad_usb_pair(two, 0, @[@"Controller", @"Controller"]) == -1);
        assert(pad_usb_pair(two, 2, @[@"Controller", @"Controller"]) == -1);
        assert(pad_usb_pair(@[@"Controller"], 0, @[@"Controller", @"Controller"]) == -1);
        assert(pad_usb_pair(@[@""], 0, @[@""]) == -1);
        // The same name on another transport: no pairing for either.
        assert(pad_usb_pair(two, 0, @[@"Controller"]) == -1);
        assert(pad_usb_pair(two, 2, @[@"Controller"]) == -1);
    }
    puts("pad-usb-rumble: ok");
    return 0;
}
SRC
} > "$tmp/check.m"
xcrun clang $arch -Wall -Wextra -Werror -fobjc-arc -framework Foundation -framework GameController -framework IOKit \
    -x objective-c "$tmp/check.m" -o "$tmp/check"

# The whole path as the bridge has it, on the bridge's haptics queue. Core
# Haptics is left out: the probe says when the bridge would fall back to it.
{
    preamble
    sed -n '/^enum { GAMEPAD_SLOTS = /p' "$src"
    sed -n '/^static dispatch_queue_t gamepad_haptics_queue(void)/,/^}/p' "$src"
    awk '/^enum \{ PAD_USB_PACKET = 13 \};/ { on = 1 }
         on { print }
         on && /^static void pad_usb_stop\(/ { last = 1 }
         last && /^}/ { exit }' "$src"
    cat <<'SRC'
static void gamepad_haptics_rumble(u64 slot, GCController *controller, u64 low, u64 high)
{
    (void)controller;
    printf("slot %llu: the bridge would use Core Haptics now (low %llu, high %llu)\n",
           (unsigned long long)slot, (unsigned long long)low, (unsigned long long)high);
}

static void rumble(GCController *pad, u64 low, u64 high, const char *what)
{
    printf("%s\n", what);
    fflush(stdout);
    dispatch_sync(gamepad_haptics_queue(), ^{
        if (!pad_usb_rumble(0, pad, low, high)) gamepad_haptics_rumble(0, pad, low, high);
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
               [pad.extendedGamepad isKindOfClass:[GCXboxGamepad class]] ? "Xbox gamepad" : "not an Xbox gamepad");
        rumble(pad, 0, 0, "looking up the pad's USB HID device");
        if (!pad_usb_slots[0].device) { puts("no USB HID device of the right shape: nothing sent"); return 1; }
        wait_for(1.5);
        rumble(pad, 0xffff, 0xffff, "pulse: both motors full for 0.5 s");
        wait_for(0.5);
        rumble(pad, 0, 0, "stop");
        wait_for(2.0);
        printf("constant: both motors at %llu for 4 s (resent every %.1f s)\n",
               (unsigned long long)level, pad_usb_refresh_seconds);
        rumble(pad, level, level, "on");
        wait_for(4.0);
        rumble(pad, 0, 0, "stop");
        dispatch_sync(gamepad_haptics_queue(), ^{ pad_usb_stop(0); });
        puts("done");
    }
    return 0;
}
SRC
} > "$tmp/probe.m"
xcrun clang $arch -Wall -Wextra -Werror -Wno-unused-function -fobjc-arc \
    -framework Foundation -framework GameController -framework IOKit -framework CoreFoundation \
    -x objective-c "$tmp/probe.m" -o "$tmp/probe"

if [ "${1:-}" = --probe ]; then
    shift
    "$tmp/probe" "$@"
else
    "$tmp/check"
fi
