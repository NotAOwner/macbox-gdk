#!/bin/sh
# Regression tests for fullscreen Metal client layer ordering.
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/test.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#include <stdio.h>
#include <stdlib.h>

OBJC

# Test the production helper, not a duplicate implementation.
awk '
/^static void keep_fullscreen_client_above_shape\(/ {
    copying = 1
}
copying {
    print
}
copying && /^}$/ {
    complete = 1
    exit
}
END {
    if (!complete) exit 1
}
' "$root/tools/macos/metal-bridge.sh" >> "$tmp/test.m"

cat >> "$tmp/test.m" <<'OBJC'

static int passed = 0;
static int failed = 0;

static void check(BOOL condition, const char *name)
{
    if (condition) {
        printf("PASS: %s\n", name);
        passed++;
    } else {
        fprintf(stderr, "FAIL: %s\n", name);
        failed++;
    }
}

static CALayer *make_client(CALayer *parent, CGFloat z)
{
    CALayer *client = [CALayer layer];
    client.frame = CGRectMake(0, 0, 800, 600);
    client.zPosition = z;
    [parent addSublayer:client];
    return client;
}

static CAShapeLayer *make_shape(CALayer *parent)
{
    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.frame = CGRectMake(0, 0, 800, 600);

    CGPathRef path = CGPathCreateWithRect(
        shape.bounds, NULL);

    shape.path = path;
    CGPathRelease(path);

    shape.fillColor = CGColorGetConstantColor(
        kCGColorBlack);

    [parent addSublayer:shape];
    return shape;
}

int main(void)
{
    @autoreleasepool {
        CALayer *parent = [CALayer layer];
        parent.bounds = CGRectMake(0, 0, 800, 600);

        CALayer *client = make_client(parent, 0);
        CAShapeLayer *shape = make_shape(parent);

        // 1. Windowed mode must not change the order.
        keep_fullscreen_client_above_shape(client, NO);

        check(client.zPosition == 0,
              "Windowed mode preserves layer order");

        // 2. Reproduce the fullscreen ordering conflict.
        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition > shape.zPosition,
              "Fullscreen client rises above covering shape");

        // 3. Repeated calls must be idempotent.
        CGFloat raised_z = client.zPosition;

        for (int i = 0; i < 100; i++)
            keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == raised_z,
              "Repeated calls do not increase zPosition");

        // 4. Exiting fullscreen must restore state.
        keep_fullscreen_client_above_shape(client, NO);

        check(client.zPosition == 0,
              "Leaving fullscreen restores original zPosition");

        // 5. No covering shape.
        [shape removeFromSuperlayer];

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == 0,
              "No conflict leaves client unchanged");

        // 6. Shape behind the client.
        [parent insertSublayer:shape below:client];

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == 0,
              "Shape behind client is ignored");

        // 7. Hidden shape.
        [shape removeFromSuperlayer];
        [parent addSublayer:shape];
        shape.hidden = YES;

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == 0,
              "Hidden shape is ignored");

        // 8. Transparent shape.
        shape.hidden = NO;
        shape.opacity = 0;

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == 0,
              "Transparent shape is ignored");

        // 9. Non-overlapping shape.
        shape.opacity = 1;
        shape.frame = CGRectMake(1000, 1000, 100, 100);

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == 0,
              "Non-overlapping shape is ignored");

        // 10. Preserve nonzero original zPosition.
        keep_fullscreen_client_above_shape(client, NO);

        client.zPosition = 3;
        shape.zPosition = 5;
        shape.frame = CGRectMake(0, 0, 800, 600);

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition > shape.zPosition,
              "Client rises above higher zPosition");

        keep_fullscreen_client_above_shape(client, NO);

        check(client.zPosition == 3,
              "Nonzero original zPosition is restored");

        // 11. Conflict disappears during fullscreen.
        keep_fullscreen_client_above_shape(client, YES);
        [shape removeFromSuperlayer];

        keep_fullscreen_client_above_shape(client, YES);

        check(client.zPosition == 3,
              "Removing conflict restores original order");

        // 12. A different client replaces the raised one.
        [parent addSublayer:shape];
        keep_fullscreen_client_above_shape(client, YES);

        CALayer *other_parent = [CALayer layer];
        CALayer *other_client = make_client(other_parent, 2);

        keep_fullscreen_client_above_shape(
            other_client, YES);

        check(client.zPosition == 3,
              "Replacing client restores previous layer");

        check(other_client.zPosition == 2,
              "Replacement without conflict is unchanged");

        // 13. Unrelated layer types must be preserved.
        CALayer *unrelated = [CALayer layer];
        unrelated.frame = other_client.frame;
        unrelated.zPosition = 10;
        [other_parent addSublayer:unrelated];

        keep_fullscreen_client_above_shape(
            other_client, YES);

        check(other_client.zPosition == 2,
              "Unrelated layers are not overridden");

        keep_fullscreen_client_above_shape(nil, NO);


        // Multiple covering shapes with different z positions.
        CALayer *multi_parent = [CALayer layer];
        CALayer *multi = make_client(multi_parent, 0);
        CAShapeLayer *low = make_shape(multi_parent);
        CAShapeLayer *high = make_shape(multi_parent);

        low.zPosition = 5;
        high.zPosition = 6;

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 7,
              "Multiple shapes use highest conflicting zPosition");

        // Reverse sibling order.
        [low removeFromSuperlayer];
        [multi_parent addSublayer:low];

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 7,
              "Result is independent of conflicting sibling order");

        // Remove the highest conflict.
        [high removeFromSuperlayer];

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 6,
              "Removing highest conflict lowers client correctly");

        // Equal z positions.
        [multi_parent addSublayer:high];
        high.zPosition = 5;

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 6,
              "Equal conflicting zPositions do not accumulate");

        // Verify the client is raised before restoration.
        check(multi.zPosition > low.zPosition,
              "Client is raised before removing conflicts");

        [low removeFromSuperlayer];
        [high removeFromSuperlayer];

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 0,
              "Removing all conflicts restores original state");

        // Repeated fullscreen transitions.
        [multi_parent addSublayer:low];

        BOOL transitions_ok = YES;

        for (int i = 0; i < 100; i++) {
            keep_fullscreen_client_above_shape(multi, YES);
            transitions_ok &= multi.zPosition == 6;

            keep_fullscreen_client_above_shape(multi, NO);
            transitions_ok &= multi.zPosition == 0;
        }

        check(transitions_ok,
              "100 fullscreen transitions preserve original state");

        // Respect changes made outside the helper.
        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 6,
              "Client is raised before external ordering change");

        multi.zPosition = 20;

        keep_fullscreen_client_above_shape(multi, NO);

        check(multi.zPosition == 20,
              "External zPosition change survives fullscreen exit");

        // A detached client must be restored.
        multi.zPosition = 0;

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 6,
              "Client is raised before detachment");

        [multi removeFromSuperlayer];

        keep_fullscreen_client_above_shape(multi, YES);

        check(multi.zPosition == 0,
              "Detached client restores original ordering");

        // Weak references must tolerate layer destruction.
        @autoreleasepool {
            CALayer *temporary_parent = [CALayer layer];
            CALayer *temporary = make_client(temporary_parent, 0);
            CAShapeLayer *cover = make_shape(temporary_parent);
            cover.zPosition = 2;

            keep_fullscreen_client_above_shape(temporary, YES);
        }

        keep_fullscreen_client_above_shape(nil, NO);

        check(YES, "Released client does not cause a crash");

        printf("\nFullscreen layer-order tests: "
               "%d passed, %d failed\n", passed, failed);

        return failed ? EXIT_FAILURE : EXIT_SUCCESS;
    }
}
OBJC

xcrun clang \
    -fobjc-arc \
    -Wall \
    -Wextra \
    -Werror \
    -framework Foundation \
    -framework QuartzCore \
    -framework CoreGraphics \
    "$tmp/test.m" \
    -o "$tmp/test"

"$tmp/test"
