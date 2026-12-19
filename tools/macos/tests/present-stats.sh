#!/bin/sh
# Exercise the bridge callback with a synthetic drawable, without a display.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
cat <<'SRC'
#import <Foundation/Foundation.h>
#include <assert.h>
@protocol MTLDrawable
@property(readonly) double presentedTime;
@end
@protocol CAMetalDrawable <MTLDrawable>
- (void)addPresentedHandler:(void (^)(id<MTLDrawable>))handler;
@end
@interface Sample : NSObject<CAMetalDrawable>
@end
@implementation Sample
- (double)presentedTime { return 7.5; }
- (void)addPresentedHandler:(void (^)(id<MTLDrawable>))handler { handler(self); }
@end
static int mfx_fg_enabled, stats, calls;
static int stats_enabled(void) { return stats; }
static void fgp_note(int kind, double time, double hold) {
    assert(kind == 0 && time == 7.5 && hold == 0);
    calls++;
}
SRC
sed -n '/^static void fgp_watch(/,/^}$/p' "$root/metal-bridge.sh"
cat <<'SRC'
int main(void) {
    Sample *d = [Sample new];
    fgp_watch(d, 0, 0);
    assert(calls == 0);
    stats = 2;
    fgp_watch(nil, 0, 0);
    fgp_watch(d, 0, 0);
    assert(calls == 1);
    stats = 0;
    mfx_fg_enabled = 1;
    fgp_watch(d, 0, 0);
    assert(calls == 2);
}
SRC
} >"$tmp/test.m"
clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation "$tmp/test.m" -o "$tmp/test"
"$tmp/test"
echo 'present-stats: ok'
