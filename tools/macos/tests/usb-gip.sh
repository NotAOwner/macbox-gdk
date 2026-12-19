#!/bin/sh
# Exercise the bridge's USB GIP packet parser, opt-in thread-safe env init,
# gip_shutdown vs first-poll startup concurrency, and dual-enumeration
# single-owner input/rumble routing (including reconnect) under TSan.
set -eu
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-usb-gip.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
{
    cat <<'C'
#include <assert.h>
#include <math.h>
#include <os/lock.h>
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
typedef uint64_t u64;
typedef void *CFRunLoopRef;
enum { GAMEPAD_SLOTS = 4 };
static void CFRunLoopStop(CFRunLoopRef rl) { (void)rl; }

static _Atomic u64 test_now_ns = 1000000000ull;
static u64 now_ns(void) { return atomic_load_explicit(&test_now_ns, memory_order_relaxed); }

static _Atomic int wake_rumble_calls = 0;
static void gip_wake_rumble(void) { atomic_fetch_add_explicit(&wake_rumble_calls, 1, memory_order_acq_rel); }

static os_unfair_lock gip_lock = OS_UNFAIR_LOCK_INIT;
static pthread_t gip_thread;
static int gip_thread_started = 0;
static _Atomic int gip_stopping = 0;
static _Atomic(CFRunLoopRef) gip_runloop = NULL;
static void *gip_thread_main(void *arg);
C
    awk '/^#define GIP_MAX_PADS /{p=1} p{print} /^} gip_gc_desc_t;$/{exit}' tools/macos/metal-bridge-submit.sh
    cat <<'C'
static gip_pad_state_t gip_pads[GIP_MAX_PADS];
static int gip_gamepad_slots[GAMEPAD_SLOTS];
C
    awk '/^static uint8_t gip_rumble_level\(/{p=1} p{print} p && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    awk '/^static void gip_rumble_packet\(/{p=1} p{print} p && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    awk '/^static int gip_parse_input\(/{p=1} p{print} p && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    awk '/^static pthread_once_t gip_usb_enabled_once/{p=1} p{print} p && /^static int gip_usb_enabled\(/{f=1} f && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    awk '/^static pthread_once_t gip_usb_rumble_once/{p=1} p{print} p && /^static int gip_usb_rumble_enabled\(/{f=1} f && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    awk '/^static int gip_match_gc_pad\(/{p=1} p{print} p && /^static int gip_rumble_slot\(/{f=1} f && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    awk '/^static void gip_ensure_started\(/{p=1} p{print} p && /^static void gip_shutdown\(/{f=1} f && /^}$/{exit}' tools/macos/metal-bridge-submit.sh
    cat <<'C'
static _Atomic int workers_started = 0;
static _Atomic int workers_exited = 0;

static void *gip_thread_main(void *arg)
{
    (void)arg;
    int dummy_rl = 1;
    os_unfair_lock_lock(&gip_lock);
    atomic_store_explicit(&gip_runloop, &dummy_rl, memory_order_release);
    os_unfair_lock_unlock(&gip_lock);

    atomic_fetch_add_explicit(&workers_started, 1, memory_order_acq_rel);
    while (!atomic_load_explicit(&gip_stopping, memory_order_acquire)) {
        sched_yield();
    }

    os_unfair_lock_lock(&gip_lock);
    atomic_store_explicit(&gip_runloop, NULL, memory_order_release);
    os_unfair_lock_unlock(&gip_lock);
    atomic_fetch_add_explicit(&workers_exited, 1, memory_order_acq_rel);
    return NULL;
}

static int approx(double a, double b) {
    return fabs(a - b) < 1e-4;
}

static int test_parser(void) {
    u64 btns = 0;
    double lt = 0, rt = 0, lx = 0, ly = 0, rx = 0, ry = 0;

    // Null / short / non-0x20 packets are ignored.
    uint8_t short_pkt[17] = {0x20};
    uint8_t status_pkt[18] = {0x03, 0x20, 0x01, 0x04};
    if (gip_parse_input(NULL, 18, &btns, &lt, &rt, &lx, &ly, &rx, &ry) != 0) return 1;
    if (gip_parse_input(short_pkt, sizeof(short_pkt), &btns, &lt, &rt, &lx, &ly, &rx, &ry) != 0) return 2;
    if (gip_parse_input(status_pkt, sizeof(status_pkt), &btns, &lt, &rt, &lx, &ly, &rx, &ry) != 0) return 3;

    // Pre-ADC all-0x8000 sentinel on cold boot is ignored.
    uint8_t sentinel[36] = {
        0x20, 0x00, 0x01, 0x20, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x80, 0x00, 0x80, 0x00, 0x80, 0x00, 0x80,
    };
    if (gip_parse_input(sentinel, sizeof(sentinel), &btns, &lt, &rt, &lx, &ly, &rx, &ry) != 0) return 4;

    // Each button bit maps to the expected GameInput mask.
    const struct { uint8_t idx, mask; u64 want; } cases[14] = {
        {4, 0x04, 0x1},    // Menu
        {4, 0x08, 0x2},    // View
        {4, 0x10, 0x4},    // A
        {4, 0x20, 0x8},    // B
        {4, 0x40, 0x10},   // X
        {4, 0x80, 0x20},   // Y
        {5, 0x01, 0x40},   // Up
        {5, 0x02, 0x80},   // Down
        {5, 0x04, 0x100},  // Left
        {5, 0x08, 0x200},  // Right
        {5, 0x10, 0x400},  // LB
        {5, 0x20, 0x800},  // RB
        {5, 0x40, 0x1000}, // L3
        {5, 0x80, 0x2000}, // R3
    };
    for (int i = 0; i < 14; i++) {
        uint8_t p[18] = {0x20, 0x00, 0x01, 0x0E};
        p[cases[i].idx] = cases[i].mask;
        if (gip_parse_input(p, sizeof(p), &btns, &lt, &rt, &lx, &ly, &rx, &ry) != 1) return 10 + i;
        if (btns != cases[i].want) return 30 + i;
    }

    // Triggers (0..1023) and sticks (-32768..32767) normalize and clamp cleanly.
    uint8_t full[18] = {
        0x20, 0x00, 0x02, 0x0E, 0x14, 0x30,
        0xFF, 0x03, 0x00, 0x02, // LT = 1023 (1.0), RT = 512 (~0.5005)
        0x00, 0x80, 0xFF, 0x7F, // LX = -32768 (-1.0), LY = 32767 (1.0)
        0x00, 0x00, 0xC0, 0xE0, // RX = 0 (0.0), RY = -8000 (~-0.2441)
    };
    if (gip_parse_input(full, sizeof(full), &btns, &lt, &rt, &lx, &ly, &rx, &ry) != 1) return 50;
    if (btns != (0x1 | 0x4 | 0x400 | 0x800)) return 51;
    if (!approx(lt, 1.0) || !approx(rt, 512.0 / 1023.0)) return 52;
    if (!approx(lx, -1.0) || !approx(ly, 1.0) || !approx(rx, 0.0) || !approx(ry, -8000.0 / 32767.0)) return 53;
    return 0;
}

static _Atomic int gate = 0;

static void *enabled_worker(void *arg) {
    int want = *(int *)arg;
    while (!atomic_load_explicit(&gate, memory_order_acquire)) sched_yield();
    assert(gip_usb_enabled() == want);
    return NULL;
}

static void *poll_worker(void *arg) {
    (void)arg;
    while (!atomic_load_explicit(&gate, memory_order_acquire)) sched_yield();
    gip_ensure_started();
    return NULL;
}

static void *shutdown_worker(void *arg) {
    (void)arg;
    while (!atomic_load_explicit(&gate, memory_order_acquire)) sched_yield();
    gip_shutdown();
    return NULL;
}

static void reset_gip_state(void) {
    os_unfair_lock_lock(&gip_lock);
    gip_thread_started = 0;
    memset(&gip_thread, 0, sizeof(gip_thread));
    memset(gip_pads, 0, sizeof(gip_pads));
    memset(gip_gamepad_slots, 0, sizeof(gip_gamepad_slots));
    atomic_store_explicit(&gip_stopping, 0, memory_order_relaxed);
    atomic_store_explicit(&gip_runloop, NULL, memory_order_relaxed);
    os_unfair_lock_unlock(&gip_lock);
    atomic_store_explicit(&workers_started, 0, memory_order_relaxed);
    atomic_store_explicit(&workers_exited, 0, memory_order_relaxed);
    atomic_store_explicit(&wake_rumble_calls, 0, memory_order_relaxed);
}

static int route_rumble(const gip_gc_desc_t *gc_list, int gc_count, u64 slot,
                        u64 low, u64 high, int *gc_haptics_calls) {
    if (slot < (u64)gc_count && gc_list[slot].connected) {
        (*gc_haptics_calls)++;
        return 1;
    }
    return gip_rumble_slot(slot, low, high);
}

static void test_dual_enumeration_and_reconnect(void) {
    reset_gip_state();

    /* 1. Initial dual enumeration: one third-party controller reported by both
     * GameController and raw USB GIP occupies only slot 0 (GC owner), never
     * slot 1, and only GameController receives rumble. */
    gip_gc_desc_t gc[GAMEPAD_SLOTS] = {0};
    gc[0].connected = 1;
    snprintf(gc[0].name, sizeof(gc[0].name), "ThirdParty GIP Pad");

    os_unfair_lock_lock(&gip_lock);
    gip_pads[0].connected = 1;
    gip_pads[0].vendor_id = 0x20D6;
    gip_pads[0].product_id = 0x200E;
    gip_pads[0].location_id = 0x14200000;
    snprintf(gip_pads[0].name, sizeof(gip_pads[0].name), "ThirdParty GIP Pad");
    os_unfair_lock_unlock(&gip_lock);

    gip_reconcile_slots(gc, 1);
    assert(gip_gamepad_slots[0] == 0);
    assert(gip_gamepad_slots[1] == 0);
    assert(gip_pads[0].suppressed == 1);

    int gc_haptics = 0;
    assert(route_rumble(gc, 1, 0, 65535, 32768, &gc_haptics) == 1);
    assert(gc_haptics == 1);
    assert(route_rumble(gc, 1, 1, 65535, 32768, &gc_haptics) == 0);
    assert(gc_haptics == 1);
    assert(gip_pads[0].rumble_strong == 0 && gip_pads[0].rumble_weak == 0);

    /* 2. Dynamic handoff: pad starts GIP-only on slot 0 while rumbling, then
     * GameController claims the same pad -> slot 0 hands off to GC, slot 1
     * stays empty, and pending GIP rumble is zeroed + stop-woken. */
    reset_gip_state();
    os_unfair_lock_lock(&gip_lock);
    gip_pads[0].connected = 1;
    gip_pads[0].vendor_id = 0x20D6;
    gip_pads[0].product_id = 0x200E;
    gip_pads[0].location_id = 0x14200000;
    snprintf(gip_pads[0].name, sizeof(gip_pads[0].name), "ThirdParty GIP Pad");
    os_unfair_lock_unlock(&gip_lock);

    gip_reconcile_slots(NULL, 0);
    assert(gip_gamepad_slots[0] == 1);
    assert(gip_gamepad_slots[1] == 0);
    assert(gip_pads[0].suppressed == 0);

    gc_haptics = 0;
    assert(route_rumble(NULL, 0, 0, 40000, 20000, &gc_haptics) == 1);
    assert(gc_haptics == 0);
    assert(gip_pads[0].rumble_strong > 0 && gip_pads[0].rumble_dirty == 1);
    int wakes_before = atomic_load_explicit(&wake_rumble_calls, memory_order_acquire);

    gip_reconcile_slots(gc, 1);
    assert(gip_gamepad_slots[0] == 0);
    assert(gip_gamepad_slots[1] == 0);
    assert(gip_pads[0].suppressed == 1);
    assert(gip_pads[0].rumble_strong == 0 && gip_pads[0].rumble_weak == 0);
    assert(gip_pads[0].rumble_dirty == 1);
    assert(atomic_load_explicit(&wake_rumble_calls, memory_order_acquire) == wakes_before + 1);
    assert(gip_rumble_slot(0, 65535, 65535) == 0);
    assert(gip_rumble_slot(1, 65535, 65535) == 0);

    /* 3. Disconnect then reconnect on a different GIP device index (index 2):
     * (a) Dual-enumerated after reconnect: still only GC owns slot 0. */
    os_unfair_lock_lock(&gip_lock);
    memset(gip_pads, 0, sizeof(gip_pads));
    os_unfair_lock_unlock(&gip_lock);
    gip_reconcile_slots(NULL, 0);
    for (int s = 0; s < GAMEPAD_SLOTS; s++) assert(gip_gamepad_slots[s] == 0);

    os_unfair_lock_lock(&gip_lock);
    gip_pads[2].connected = 1;
    gip_pads[2].vendor_id = 0x20D6;
    gip_pads[2].product_id = 0x200E;
    gip_pads[2].location_id = 0x14300000;
    snprintf(gip_pads[2].name, sizeof(gip_pads[2].name), "ThirdParty GIP Pad");
    os_unfair_lock_unlock(&gip_lock);

    gip_reconcile_slots(gc, 1);
    assert(gip_gamepad_slots[0] == 0);
    assert(gip_gamepad_slots[1] == 0);
    assert(gip_pads[2].suppressed == 1);
    assert(gip_rumble_slot(0, 50000, 50000) == 0);
    assert(gip_rumble_slot(1, 50000, 50000) == 0);

    /* (b) Reconnect without GameController claim: GIP takes slot 0 and rumble works. */
    gip_reconcile_slots(NULL, 0);
    assert(gip_pads[2].suppressed == 0);
    assert(gip_gamepad_slots[0] == 3);
    assert(gip_gamepad_slots[1] == 0);
    gc_haptics = 0;
    assert(route_rumble(NULL, 0, 0, 65535, 32768, &gc_haptics) == 1);
    assert(gc_haptics == 0);
    assert(gip_pads[2].rumble_strong == 100 && gip_pads[2].rumble_weak == 50);

    /* 4. Unrelated official GC pad + unclaimed GIP pad occupy slots 0 and 1 cleanly,
     * and IOKit claimed_by_gc=1 suppresses GIP even when display names differ. */
    reset_gip_state();
    memset(gc, 0, sizeof(gc));
    gc[0].connected = 1;
    snprintf(gc[0].name, sizeof(gc[0].name), "Xbox Wireless Controller");

    os_unfair_lock_lock(&gip_lock);
    gip_pads[0].connected = 1;
    snprintf(gip_pads[0].name, sizeof(gip_pads[0].name), "PowerA Spectra Enhanced");
    gip_pads[1].connected = 1;
    gip_pads[1].claimed_by_gc = 1;
    snprintf(gip_pads[1].name, sizeof(gip_pads[1].name), "Unmatched USB Name");
    os_unfair_lock_unlock(&gip_lock);

    gip_reconcile_slots(gc, 1);
    assert(gip_gamepad_slots[0] == 0);
    assert(gip_gamepad_slots[1] == 1);
    assert(gip_gamepad_slots[2] == 0);
    assert(gip_pads[0].suppressed == 0);
    assert(gip_pads[1].suppressed == 1);
    gc_haptics = 0;
    assert(route_rumble(gc, 1, 0, 65535, 0, &gc_haptics) == 1);
    assert(gc_haptics == 1);
    assert(route_rumble(gc, 1, 1, 65535, 0, &gc_haptics) == 1);
    assert(gc_haptics == 1);
    assert(gip_pads[0].rumble_strong == 100);
    assert(gip_pads[1].rumble_strong == 0);
}

int main(int argc, char **argv) {
    int rc = test_parser();
    if (rc) return rc;

    if (argc < 2) return 0;

    // Rumble levels round to 0..100, non-zero inputs clamp >= 1, and packets include 1.5s timeout or stop=0.
    if (gip_rumble_level(0) != 0 || gip_rumble_level(1) != 1 || gip_rumble_level(65535) != 100) return 60;
    uint8_t rpkt[GIP_RUMBLE_PACKET];
    gip_rumble_packet(rpkt, 7, 65535, 16384);
    if (rpkt[0] != 0x09 || rpkt[2] != 7 || rpkt[3] != 0x09 || rpkt[5] != 0x0f ||
        rpkt[8] != 100 || rpkt[9] != 25 || rpkt[10] != 150) return 61;
    gip_rumble_packet(rpkt, 8, 0, 0);
    if (rpkt[2] != 8 || rpkt[8] != 0 || rpkt[9] != 0 || rpkt[10] != 0) return 62;

    int want_enabled = strcmp(argv[1], "enabled") == 0 ? 1 : 0;

    // Verify concurrent gip_usb_enabled initialization under TSan.
    pthread_t th[8];
    atomic_store_explicit(&gate, 0, memory_order_relaxed);
    for (int i = 0; i < 8; i++) assert(pthread_create(&th[i], NULL, enabled_worker, &want_enabled) == 0);
    atomic_store_explicit(&gate, 1, memory_order_release);
    for (int i = 0; i < 8; i++) assert(pthread_join(th[i], NULL) == 0);
    assert(gip_usb_enabled() == want_enabled);
    assert(gip_usb_rumble_enabled() == 1);

    if (!want_enabled) {
        // When opted out/disabled, first poll must not spawn any worker.
        gip_ensure_started();
        gip_shutdown();
        assert(atomic_load_explicit(&workers_started, memory_order_acquire) == 0);
        puts("usb gip disabled check: ok");
        return 0;
    }

    // Shutdown before first poll must publish terminal state and prevent later startup.
    reset_gip_state();
    gip_shutdown();
    gip_ensure_started();
    assert(atomic_load_explicit(&workers_started, memory_order_acquire) == 0);

    // Concurrent first polls racing shutdown across 200 rounds:
    // at most 1 worker may start, every started worker must be joined before return,
    // and any subsequent poll after shutdown must not start a worker.
    for (int round = 0; round < 200; round++) {
        reset_gip_state();
        pthread_t p1, p2, sh;
        atomic_store_explicit(&gate, 0, memory_order_relaxed);
        assert(pthread_create(&p1, NULL, poll_worker, NULL) == 0);
        assert(pthread_create(&p2, NULL, poll_worker, NULL) == 0);
        assert(pthread_create(&sh, NULL, shutdown_worker, NULL) == 0);
        atomic_store_explicit(&gate, 1, memory_order_release);
        assert(pthread_join(p1, NULL) == 0);
        assert(pthread_join(p2, NULL) == 0);
        assert(pthread_join(sh, NULL) == 0);

        int started = atomic_load_explicit(&workers_started, memory_order_acquire);
        int exited = atomic_load_explicit(&workers_exited, memory_order_acquire);
        assert(started <= 1);
        assert(exited == started);

        gip_ensure_started();
        assert(atomic_load_explicit(&workers_started, memory_order_acquire) == started);
    }

    test_dual_enumeration_and_reconnect();

    puts("usb gip opt-in, shutdown race, dual-enum, and rumble packet: ok");
    return 0;
}
C
} > "$tmp/test.c"

tsan_flag=""
if echo 'int main(void){return 0;}' | "${CC:-clang}" -fsanitize=thread -x c - -o "$tmp/tsan_probe" 2>/dev/null; then
    tsan_flag="-fsanitize=thread"
fi

"${CC:-clang}" -std=c11 -O1 -g -Wall -Wextra -Werror $tsan_flag "$tmp/test.c" -lpthread -o "$tmp/test"

env -u MACBOX_USB_GIP "$tmp/test" disabled
MACBOX_USB_GIP=0 "$tmp/test" disabled
MACBOX_USB_GIP=1 "$tmp/test" enabled
