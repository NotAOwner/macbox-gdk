#!/bin/sh
# Synthetic Metal GPU & gating tests for the opt-in present-pass FG color guard
# (`MACBOX_METALFX_FG_GUARD=1`), covering:
#   1. Opt-in env parsing and bypass gating (`reset_fg`, `cur_kind != 0`)
#   2. Unchanged pixels (matching and ghost-outlier rejection)
#   3. Moving bright highlights and real scene motion preservation
#   4. Synchronous and asynchronous present paths
#   5. Completion dependency across 3-slot untracked private ring reuse with a
#      deliberately delayed async present worker, plus async->sync & seed handoff.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
bridge="$root/metal-bridge.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-fg-guard-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Verify bridge wiring on both async and sync paths.
test "$(grep -c 'fg_guard_should_apply(' "$bridge")" = 3
grep -Fq '[cb1 encodeSignalEvent:ap_cb1_ev value:job.done_val];' "$bridge"
grep -Fq '[cb2 encodeWaitForEvent:ap_cb1_ev value:job.done_val];' "$bridge"
grep -Fq 'id<MTLCommandBuffer> cb1 = (d_interp && d_real && ap_queue) ? [ap_queue commandBuffer] : nil;' "$bridge"
grep -Fq 'id<MTLCommandBuffer> cb2 = cb1 ? [ap_queue commandBuffer] : nil;' "$bridge"
grep -Fq 'prev_done = ap_taken_done;' "$bridge"
grep -Fq 'id<MTLCommandBuffer> cb_nop = cb1 ? cb1 : [ap_queue commandBuffer];' "$bridge"
grep -Fq 'ap_retire_when_ready(prev_done, job.ready_val, prev_done, job.done_val, job.done_val);' "$bridge"
grep -Fq 'if (fg_curr_done > slot_wait_val) slot_wait_val = fg_curr_done;' "$bridge"
grep -Fq 'if (fg_curr_done > 0 && ap_done_ev)' "$bridge"
grep -Fq 'if (__builtin_expect(fg_seeded_this_frame && fg_seed_dst != nil && fg_prev_done > 0 && ap_done_ev != nil, 0))' "$bridge"
grep -Fq 'if (fg_guard_env_on(getenv("MACBOX_METALFX_FG_GUARD")))' "$bridge"

{
    cat <<'HEAD'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <assert.h>
#include <math.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

typedef uint64_t u64;
HEAD

    # Extract the exact bridge PRESENT_SOURCE and gating helpers.
    sed -n '/^static NSString \*const PRESENT_SOURCE = @/,/^    "}\\n";$/p' "$bridge"
    sed -n '/^static int fg_guard_env_on(/,/^}$/p' "$bridge"
    sed -n '/^static int fg_guard_should_apply(/,/^}$/p' "$bridge"

    cat <<'BODY'

static id<MTLTexture> make_private_tex(id<MTLDevice> dev, NSUInteger w, NSUInteger h)
{
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:NO];
    td.storageMode = MTLStorageModePrivate;
    td.hazardTrackingMode = MTLHazardTrackingModeUntracked;
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> t = [dev newTextureWithDescriptor:td];
    assert(t != nil);
    return t;
}

static id<MTLTexture> make_shared_tex(id<MTLDevice> dev, NSUInteger w, NSUInteger h)
{
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                  width:w
                                                                                 height:h
                                                                              mipmapped:NO];
    td.storageMode = MTLStorageModeShared;
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> t = [dev newTextureWithDescriptor:td];
    assert(t != nil);
    return t;
}

static void fill_shared_rgb(id<MTLTexture> tex, float r, float g, float b)
{
    NSUInteger w = tex.width, h = tex.height;
    uint8_t px[4] = {
        (uint8_t)lroundf(fminf(fmaxf(b, 0.0f), 1.0f) * 255.0f),
        (uint8_t)lroundf(fminf(fmaxf(g, 0.0f), 1.0f) * 255.0f),
        (uint8_t)lroundf(fminf(fmaxf(r, 0.0f), 1.0f) * 255.0f),
        255
    };
    size_t count = w * h;
    uint8_t *buf = malloc(count * 4);
    assert(buf != NULL);
    for (size_t i = 0; i < count; i++) memcpy(buf + i * 4, px, 4);
    [tex replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:buf bytesPerRow:w * 4];
    free(buf);
}

static void read_center_rgb(id<MTLTexture> tex, float out_rgb[3])
{
    uint8_t px[4] = {0, 0, 0, 0};
    MTLRegion reg = MTLRegionMake2D(tex.width / 2, tex.height / 2, 1, 1);
    [tex getBytes:px bytesPerRow:4 fromRegion:reg mipmapLevel:0];
    out_rgb[0] = (float)px[2] / 255.0f;
    out_rgb[1] = (float)px[1] / 255.0f;
    out_rgb[2] = (float)px[0] / 255.0f;
}

static void assert_rgb_near(const float got[3], float er, float eg, float eb, float tol, const char *label)
{
    if (fabsf(got[0] - er) > tol || fabsf(got[1] - eg) > tol || fabsf(got[2] - eb) > tol) {
        fprintf(stderr, "FAIL %s: got=(%.3f, %.3f, %.3f) expected=(%.3f, %.3f, %.3f) tol=%.3f\n",
                label, got[0], got[1], got[2], er, eg, eb, tol);
        abort();
    }
}

static void run_present_once(
    id<MTLCommandQueue> q,
    id<MTLRenderPipelineState> present_pipe,
    id<MTLRenderPipelineState> guard_pipe,
    id<MTLTexture> mid, id<MTLTexture> prev, id<MTLTexture> curr,
    id<MTLTexture> dst,
    int cur_kind, int reset_fg, int guard_enabled,
    float out_rgb[3])
{
    id<MTLCommandBuffer> cb = [q commandBuffer];
    assert(cb != nil);
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = dst;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    if (fg_guard_should_apply(cur_kind, reset_fg, guard_enabled, prev != nil, curr != nil)) {
        [enc setRenderPipelineState:guard_pipe];
        [enc setFragmentTexture:mid atIndex:0];
        [enc setFragmentTexture:prev atIndex:1];
        [enc setFragmentTexture:curr atIndex:2];
    } else {
        [enc setRenderPipelineState:present_pipe];
        [enc setFragmentTexture:mid atIndex:0];
    }
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    assert(cb.status == MTLCommandBufferStatusCompleted);
    read_center_rgb(dst, out_rgb);
}

// Mirrors metal-bridge.sh's async present worker & 3-slot untracked ring.
struct test_ap_job {
    id<MTLTexture> out_c;
    id<MTLTexture> prev_c;
    id<MTLTexture> cur_c;
    id<MTLTexture> dst_interp;
    id<MTLTexture> dst_real;
    u64 ready_val;
    u64 done_val;
    u64 wait_val;
    int delay_ms;
    int frame_idx;
};

struct async_ring_ctx {
    id<MTLDevice> dev;
    id<MTLCommandQueue> ap_queue;
    id<MTLRenderPipelineState> present_pipe;
    id<MTLRenderPipelineState> guard_pipe;
    id<MTLSharedEvent> ap_ready_ev;
    id<MTLSharedEvent> ap_cb1_ev;
    id<MTLSharedEvent> ap_done_ev;
    pthread_mutex_t lock;
    pthread_cond_t cv;
    int stop;
    int has_job;
    int working;
    u64 taken_done;
    int skipped;
    int executed;
    _Atomic int f0_cb1_committed;
    _Atomic int f0_cb1_completed;
    _Atomic int f2_overwrote_before_f0_done;
    struct test_ap_job pending;
};

static void *test_ap_worker(void *arg)
{
    struct async_ring_ctx *ctx = arg;
    for (;;) {
        struct test_ap_job job;
        pthread_mutex_lock(&ctx->lock);
        while (!ctx->has_job && !ctx->stop) pthread_cond_wait(&ctx->cv, &ctx->lock);
        if (ctx->stop && !ctx->has_job) {
            pthread_mutex_unlock(&ctx->lock);
            return NULL;
        }
        job = ctx->pending;
        ctx->pending.out_c = nil;
        ctx->pending.prev_c = nil;
        ctx->pending.cur_c = nil;
        ctx->pending.dst_interp = nil;
        ctx->pending.dst_real = nil;
        ctx->has_job = 0;
        if (job.done_val > ctx->taken_done) ctx->taken_done = job.done_val;
        ctx->working = 1;
        pthread_cond_broadcast(&ctx->cv);
        pthread_mutex_unlock(&ctx->lock);

        @autoreleasepool {
            // Deliberate delay while the producer thread advances the 3-slot
            // color ring and queues overwrites to old_prev (fg_spare_color -> fg_curr_color).
            if (job.delay_ms > 0) usleep((useconds_t)job.delay_ms * 1000u);

            id<MTLCommandBuffer> cb1 = [ctx->ap_queue commandBuffer];
            assert(cb1 != nil);
            [cb1 encodeWaitForEvent:ctx->ap_ready_ev value:job.ready_val];
            MTLRenderPassDescriptor *ip = [MTLRenderPassDescriptor renderPassDescriptor];
            ip.colorAttachments[0].texture = job.dst_interp;
            ip.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            ip.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> ienc = [cb1 renderCommandEncoderWithDescriptor:ip];
            if (job.prev_c) {
                [ienc setRenderPipelineState:ctx->guard_pipe];
                [ienc setFragmentTexture:job.out_c atIndex:0];
                [ienc setFragmentTexture:job.prev_c atIndex:1];
                [ienc setFragmentTexture:job.cur_c atIndex:2];
            } else {
                [ienc setRenderPipelineState:ctx->present_pipe];
                [ienc setFragmentTexture:job.out_c atIndex:0];
            }
            [ienc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [ienc endEncoding];
            [cb1 encodeSignalEvent:ctx->ap_cb1_ev value:job.done_val];
            int fidx = job.frame_idx;
            struct async_ring_ctx *cptr = ctx;
            [cb1 addCompletedHandler:^(id<MTLCommandBuffer> done) {
                (void)done;
                if (fidx == 0) atomic_store_explicit(&cptr->f0_cb1_completed, 1, memory_order_release);
            }];
            if (fidx == 0) atomic_store_explicit(&ctx->f0_cb1_committed, 1, memory_order_release);
            [cb1 commit];

            id<MTLCommandBuffer> cb2 = [ctx->ap_queue commandBuffer];
            assert(cb2 != nil);
            [cb2 encodeWaitForEvent:ctx->ap_ready_ev value:job.ready_val];
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.colorAttachments[0].texture = job.dst_real;
            rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            rp.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> renc = [cb2 renderCommandEncoderWithDescriptor:rp];
            [renc setRenderPipelineState:ctx->present_pipe];
            [renc setFragmentTexture:job.cur_c atIndex:0];
            [renc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [renc endEncoding];
            [cb2 encodeWaitForEvent:ctx->ap_cb1_ev value:job.done_val];
            [cb2 encodeSignalEvent:ctx->ap_done_ev value:job.done_val];
            [cb2 commit];

            [cb1 waitUntilCompleted];
            [cb2 waitUntilCompleted];
            assert(cb1.status == MTLCommandBufferStatusCompleted);
            assert(cb2.status == MTLCommandBufferStatusCompleted);
        }

        pthread_mutex_lock(&ctx->lock);
        ctx->executed++;
        ctx->working = 0;
        pthread_cond_broadcast(&ctx->cv);
        pthread_mutex_unlock(&ctx->lock);
    }
}

static void test_ap_enqueue(struct async_ring_ctx *ctx, struct test_ap_job job, int block_always)
{
    pthread_mutex_lock(&ctx->lock);
    if (block_always) {
        while (ctx->has_job) pthread_cond_wait(&ctx->cv, &ctx->lock);
    } else {
        while (ctx->has_job && job.wait_val > ctx->taken_done) pthread_cond_wait(&ctx->cv, &ctx->lock);
    }
    if (ctx->has_job) ctx->skipped++;
    ctx->pending = job;
    ctx->has_job = 1;
    pthread_cond_broadcast(&ctx->cv);
    pthread_mutex_unlock(&ctx->lock);
}

static void test_ap_drain(struct async_ring_ctx *ctx)
{
    pthread_mutex_lock(&ctx->lock);
    while (ctx->has_job || ctx->working) pthread_cond_wait(&ctx->cv, &ctx->lock);
    pthread_mutex_unlock(&ctx->lock);
}

static void encode_fill_private(id<MTLCommandBuffer> cb, id<MTLTexture> dst, float r, float g, float b)
{
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = dst;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(r, g, b, 1.0);
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    [enc endEncoding];
}

int main(void)
{
    @autoreleasepool {
        // 1. Opt-in env parsing & bypass matrix.
        assert(!fg_guard_env_on(NULL));
        assert(!fg_guard_env_on(""));
        assert(!fg_guard_env_on("0"));
        assert(!fg_guard_env_on("off"));
        assert(!fg_guard_env_on("false"));
        assert(!fg_guard_env_on("invalid"));
        assert(fg_guard_env_on("1"));
        assert(fg_guard_env_on("on"));
        assert(fg_guard_env_on("ON"));
        assert(fg_guard_env_on("true"));
        assert(fg_guard_env_on("TRUE"));

        for (int cur_kind = 0; cur_kind <= 2; cur_kind++) {
            for (int reset_fg = 0; reset_fg <= 1; reset_fg++) {
                for (int en = 0; en <= 1; en++) {
                    for (int hp = 0; hp <= 1; hp++) {
                        for (int hc = 0; hc <= 1; hc++) {
                            int want = (cur_kind == 0 && !reset_fg && en && hp && hc);
                            assert(fg_guard_should_apply(cur_kind, reset_fg, en, hp, hc) == want);
                        }
                    }
                }
            }
        }

        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        assert(dev != nil);
        id<MTLCommandQueue> q = [dev newCommandQueue];
        assert(q != nil);

        NSError *err = nil;
        id<MTLLibrary> lib = [dev newLibraryWithSource:PRESENT_SOURCE options:nil error:&err];
        if (!lib) {
            fprintf(stderr, "shader compile error: %s\n", err.localizedDescription.UTF8String ?: "?");
            return 1;
        }
        MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
        pd.vertexFunction = [lib newFunctionWithName:@"present_vertex"];
        pd.fragmentFunction = [lib newFunctionWithName:@"present_fragment"];
        pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        id<MTLRenderPipelineState> present_pipe = [dev newRenderPipelineStateWithDescriptor:pd error:&err];
        assert(present_pipe != nil);
        pd.fragmentFunction = [lib newFunctionWithName:@"fg_guard_fragment"];
        id<MTLRenderPipelineState> guard_pipe = [dev newRenderPipelineStateWithDescriptor:pd error:&err];
        assert(guard_pipe != nil);

        // 2. Synthetic GPU shader checks (unchanged pixels, ghost rejection,
        //    moving highlights, real motion, reset bypass, pre-UI bypass).
        id<MTLTexture> t_mid = make_shared_tex(dev, 16, 16);
        id<MTLTexture> t_prev = make_shared_tex(dev, 16, 16);
        id<MTLTexture> t_curr = make_shared_tex(dev, 16, 16);
        id<MTLTexture> t_dst = make_shared_tex(dev, 16, 16);
        float rgb[3];

        // 2a. Unchanged static pixel stays unchanged.
        fill_shared_rgb(t_prev, 0.40f, 0.40f, 0.40f);
        fill_shared_rgb(t_curr, 0.40f, 0.40f, 0.40f);
        fill_shared_rgb(t_mid,  0.40f, 0.40f, 0.40f);
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 0, 0, 1, rgb);
        assert_rgb_near(rgb, 0.40f, 0.40f, 0.40f, 0.01f, "unchanged_pixel");

        // 2b. Unchanged background with ghosting outlier is clamped to center.
        fill_shared_rgb(t_prev, 0.40f, 0.40f, 0.40f);
        fill_shared_rgb(t_curr, 0.40f, 0.40f, 0.40f);
        fill_shared_rgb(t_mid,  0.85f, 0.15f, 0.15f);
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 0, 0, 1, rgb);
        assert_rgb_near(rgb, 0.40f, 0.40f, 0.40f, 0.01f, "unchanged_ghost_clamped");

        // 2c. Moving bright highlight over unchanged dark background is preserved.
        fill_shared_rgb(t_prev, 0.10f, 0.10f, 0.10f);
        fill_shared_rgb(t_curr, 0.10f, 0.10f, 0.10f);
        fill_shared_rgb(t_mid,  0.96f, 0.96f, 0.96f);
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 0, 0, 1, rgb);
        assert_rgb_near(rgb, 0.96f, 0.96f, 0.96f, 0.02f, "moving_bright_highlight");

        // 2d. Real scene motion (prev != curr) preserves interpolated pixel.
        fill_shared_rgb(t_prev, 0.10f, 0.10f, 0.10f);
        fill_shared_rgb(t_curr, 0.85f, 0.85f, 0.85f);
        fill_shared_rgb(t_mid,  0.45f, 0.25f, 0.65f);
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 0, 0, 1, rgb);
        assert_rgb_near(rgb, 0.45f, 0.25f, 0.65f, 0.01f, "real_motion_preserved");

        // 2e. Reset bypass preserves raw interpolated output.
        fill_shared_rgb(t_prev, 0.40f, 0.40f, 0.40f);
        fill_shared_rgb(t_curr, 0.40f, 0.40f, 0.40f);
        fill_shared_rgb(t_mid,  0.85f, 0.15f, 0.15f);
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 0, 1, 1, rgb);
        assert_rgb_near(rgb, 0.85f, 0.15f, 0.15f, 0.01f, "reset_bypass");

        // 2f. Pre-UI bypass (cur_kind = 1 and 2) preserves raw composited output.
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 1, 0, 1, rgb);
        assert_rgb_near(rgb, 0.85f, 0.15f, 0.15f, 0.01f, "preui_kind1_bypass");
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 2, 0, 1, rgb);
        assert_rgb_near(rgb, 0.85f, 0.15f, 0.15f, 0.01f, "preui_kind2_bypass");

        // 2g. Opt-in default (guard_enabled = 0) bypasses guard.
        run_present_once(q, present_pipe, guard_pipe, t_mid, t_prev, t_curr, t_dst, 0, 0, 0, rgb);
        assert_rgb_near(rgb, 0.85f, 0.15f, 0.15f, 0.01f, "optin_default_off");

        // 3. Completion dependency through 3-slot untracked private ring reuse
        //    with a deliberately delayed async present, followed by async->sync
        //    and sync seed handoffs.
        struct async_ring_ctx ctx = {0};
        ctx.dev = dev;
        ctx.ap_queue = [dev newCommandQueue];
        ctx.present_pipe = present_pipe;
        ctx.guard_pipe = guard_pipe;
        ctx.ap_ready_ev = [dev newSharedEvent];
        ctx.ap_cb1_ev = [dev newSharedEvent];
        ctx.ap_done_ev = [dev newSharedEvent];
        assert(ctx.ap_queue && ctx.ap_ready_ev && ctx.ap_cb1_ev && ctx.ap_done_ev);
        pthread_mutex_init(&ctx.lock, NULL);
        pthread_cond_init(&ctx.cv, NULL);

        pthread_t th;
        assert(pthread_create(&th, NULL, test_ap_worker, &ctx) == 0);

        const NSUInteger W = 128, H = 128;
        id<MTLTexture> fg_prev_color = make_private_tex(dev, W, H);
        id<MTLTexture> fg_curr_color = make_private_tex(dev, W, H);
        id<MTLTexture> fg_spare_color = make_private_tex(dev, W, H);
        id<MTLTexture> out_ring[2] = { make_private_tex(dev, W, H), make_private_tex(dev, W, H) };
        u64 fg_prev_done = 0, fg_curr_done = 0, fg_spare_done = 0;
        u64 ap_slot_done_val[2] = {0, 0};
        u64 ap_ready_seq = 0, ap_done_seq = 0, fg_async_seq = 0;

        // Seed initial prev = (0.40, 0.40, 0.40).
        {
            id<MTLCommandBuffer> cb_seed = [q commandBuffer];
            encode_fill_private(cb_seed, fg_prev_color, 0.40f, 0.40f, 0.40f);
            [cb_seed commit];
            [cb_seed waitUntilCompleted];
        }

        // Frame 0: prev=B0(0.40), curr=B1(0.40), mid=ghost(0.85,0.15,0.15).
        //          Worker deliberately delays 45 ms before reading B0!
        // Frame 1: prev=B1(0.40), curr=B2(0.40), mid=ghost(0.15,0.85,0.15).
        // Frame 2: prev=B2(0.40), curr=B0 <- OVERWRITTEN WITH SENTINEL (1.0, 0.0, 0.0)!
        //          Without completion dependency on ap_done_ev (via ap_cb1_ev),
        //          Frame 2's overwrite of B0 races ahead of Frame 0's delayed cb1
        //          and corrupts Frame 0's output (change > 0.21 -> ghost passes through!).
        // Repeat for 12 frames (4 full 3-slot rotations) with mixed delays + bypasses.
        enum { NFRAMES = 12 };
        id<MTLTexture> interp_outs[NFRAMES];
        id<MTLTexture> real_outs[NFRAMES];
        float frame_colors[NFRAMES][3] = {
            {0.40f, 0.40f, 0.40f}, // F0 curr (matches seed prev=0.40 -> guard clamps)
            {0.40f, 0.40f, 0.40f}, // F1 curr (matches F0 curr=0.40 -> guard clamps)
            {1.00f, 0.00f, 0.00f}, // F2 overwrites B0 with red sentinel while F0 is delayed!
            {1.00f, 0.00f, 0.00f}, // F3 matches F2 -> guard clamps to red
            {0.20f, 0.60f, 0.80f}, // F4 real motion
            {0.20f, 0.60f, 0.80f}, // F5 static -> guard clamps to (0.20,0.60,0.80)
            {0.10f, 0.10f, 0.10f}, // F6 real motion
            {0.10f, 0.10f, 0.10f}, // F7 static dark + bright highlight -> preserved!
            {0.50f, 0.50f, 0.20f}, // F8 reset_fg bypass!
            {0.50f, 0.50f, 0.20f}, // F9 cur_kind=1 (pre-UI) bypass!
            {0.35f, 0.35f, 0.35f}, // F10 real motion
            {0.35f, 0.35f, 0.35f}, // F11 static -> guard clamps to 0.35
        };
        float mid_colors[NFRAMES][3] = {
            {0.85f, 0.15f, 0.15f}, // F0 ghost -> must clamp to 0.40 (NOT red sentinel!)
            {0.15f, 0.85f, 0.15f}, // F1 ghost -> must clamp to 0.40
            {0.50f, 0.50f, 0.50f}, // F2 real motion (0.40 -> 1.00,0,0) -> preserved 0.50
            {0.10f, 0.90f, 0.90f}, // F3 ghost over red -> must clamp to (1.0, 0.0, 0.0)
            {0.60f, 0.30f, 0.40f}, // F4 real motion -> preserved
            {0.90f, 0.10f, 0.10f}, // F5 ghost -> must clamp to (0.20, 0.60, 0.80)
            {0.15f, 0.35f, 0.45f}, // F6 real motion -> preserved
            {0.96f, 0.96f, 0.96f}, // F7 bright moving highlight -> preserved >= 0.92
            {0.80f, 0.10f, 0.80f}, // F8 reset_fg=1 -> raw mid (0.80,0.10,0.80)
            {0.10f, 0.80f, 0.80f}, // F9 cur_kind=1 -> raw mid (0.10,0.80,0.80)
            {0.42f, 0.42f, 0.28f}, // F10 real motion -> preserved
            {0.20f, 0.85f, 0.20f}, // F11 luma-outlier ghost -> must clamp to 0.35
        };
        float expected_interp[NFRAMES][3] = {
            {0.40f, 0.40f, 0.40f},
            {0.40f, 0.40f, 0.40f},
            {0.50f, 0.50f, 0.50f},
            {1.00f, 0.00f, 0.00f},
            {0.60f, 0.30f, 0.40f},
            {0.20f, 0.60f, 0.80f},
            {0.15f, 0.35f, 0.45f},
            {0.96f, 0.96f, 0.96f},
            {0.80f, 0.10f, 0.80f},
            {0.10f, 0.80f, 0.80f},
            {0.42f, 0.42f, 0.28f},
            {0.35f, 0.35f, 0.35f},
        };
        int frame_delays[NFRAMES] = { 45, 5, 25, 0, 20, 0, 15, 0, 10, 0, 20, 35 };

        for (int f = 0; f < NFRAMES; f++) {
            int slot = (int)(fg_async_seq & 1ull);
            int reset_fg = (f == 8) ? 1 : 0;
            int cur_kind = (f == 9) ? 1 : 0;
            interp_outs[f] = make_shared_tex(dev, W, H);
            real_outs[f] = make_shared_tex(dev, W, H);

            id<MTLCommandBuffer> cb_interp = [q commandBuffer];
            assert(cb_interp != nil);
            u64 slot_wait_val = ap_slot_done_val[slot];
            if (fg_curr_done > slot_wait_val) slot_wait_val = fg_curr_done;
            if (slot_wait_val > 0) {
                [cb_interp encodeWaitForEvent:ctx.ap_done_ev value:slot_wait_val];
            }
            encode_fill_private(cb_interp, fg_curr_color, frame_colors[f][0], frame_colors[f][1], frame_colors[f][2]);
            encode_fill_private(cb_interp, out_ring[slot], mid_colors[f][0], mid_colors[f][1], mid_colors[f][2]);
            u64 ready_val = ++ap_ready_seq;
            u64 done_val = ++ap_done_seq;
            ap_slot_done_val[slot] = done_val;
            [cb_interp encodeSignalEvent:ctx.ap_ready_ev value:ready_val];
            if (f == 2) {
                // Verify Frame 2's overwrite of B0 (Frame 0's old_prev) is
                // committed while Frame 0's delayed async present has not yet
                // committed cb1, and does not complete on GPU before both
                // ap_cb1_ev (cb1 read of B0) and ap_done_ev have reached done_0.
                assert(atomic_load_explicit(&ctx.f0_cb1_committed, memory_order_acquire) == 0);
                struct async_ring_ctx *cptr = &ctx;
                [cb_interp addCompletedHandler:^(id<MTLCommandBuffer> done) {
                    (void)done;
                    if (cptr->ap_cb1_ev.signaledValue < 1 || cptr->ap_done_ev.signaledValue < 1) {
                        atomic_store_explicit(&cptr->f2_overwrote_before_f0_done, 1, memory_order_release);
                    }
                }];
            }
            [cb_interp commit];

            int use_guard = fg_guard_should_apply(cur_kind, reset_fg, 1, fg_prev_color != nil, fg_curr_color != nil);
            u64 old_prev_done = use_guard ? done_val : fg_prev_done;
            u64 cur_done = cur_kind ? 0 : done_val;

            id<MTLTexture> old_prev = fg_prev_color;
            id<MTLTexture> cur_c = fg_curr_color;
            fg_prev_color = fg_curr_color; fg_prev_done = cur_done;
            fg_curr_color = fg_spare_color; fg_curr_done = fg_spare_done;
            fg_spare_color = old_prev; fg_spare_done = old_prev_done;
            fg_async_seq++;

            struct test_ap_job job;
            job.out_c = out_ring[slot];
            job.prev_c = use_guard ? old_prev : nil;
            job.cur_c = cur_c;
            job.dst_interp = interp_outs[f];
            job.dst_real = real_outs[f];
            job.ready_val = ready_val;
            job.done_val = done_val;
            job.wait_val = slot_wait_val;
            job.delay_ms = frame_delays[f];
            job.frame_idx = f;
            // Block enqueue so every single frame executes and is read back.
            test_ap_enqueue(&ctx, job, 1);
        }

        // Immediately perform a synchronous path frame right after the delayed
        // last async frame (F11 has 35 ms delay!) WITHOUT waiting for GPU
        // completion on the CPU, exercising the `fg_curr_done` GPU wait!
        id<MTLTexture> sync_interp_dst = make_shared_tex(dev, W, H);
        id<MTLTexture> sync_interp_dst2 = make_shared_tex(dev, W, H);
        {
            // Sync frame 1: overwrites fg_curr_color (which holds F9/F10 texture),
            // must wait on fg_curr_done via ap_done_ev, then runs fg_guard_fragment
            // against fg_prev_color (0.35) and cur_c (0.35), clamping a ghost.
            id<MTLCommandBuffer> cb_sync = [q commandBuffer];
            assert(cb_sync != nil);
            if (fg_curr_done > 0) {
                [cb_sync encodeWaitForEvent:ctx.ap_done_ev value:fg_curr_done];
                fg_curr_done = 0;
            }
            encode_fill_private(cb_sync, fg_curr_color, 0.35f, 0.35f, 0.35f);
            encode_fill_private(cb_sync, out_ring[0], 0.90f, 0.10f, 0.10f);
            MTLRenderPassDescriptor *ip = [MTLRenderPassDescriptor renderPassDescriptor];
            ip.colorAttachments[0].texture = sync_interp_dst;
            ip.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            ip.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> ienc = [cb_sync renderCommandEncoderWithDescriptor:ip];
            assert(fg_guard_should_apply(0, 0, 1, fg_prev_color != nil, fg_curr_color != nil));
            [ienc setRenderPipelineState:guard_pipe];
            [ienc setFragmentTexture:out_ring[0] atIndex:0];
            [ienc setFragmentTexture:fg_prev_color atIndex:1];
            [ienc setFragmentTexture:fg_curr_color atIndex:2];
            [ienc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [ienc endEncoding];
            [cb_sync commit];

            // Sync 2-slot swap: prev <-> curr (with done values swapped too).
            id<MTLTexture> tmp_t = fg_prev_color; fg_prev_color = fg_curr_color; fg_curr_color = tmp_t;
            u64 tmp_d = fg_prev_done; fg_prev_done = fg_curr_done; fg_curr_done = tmp_d;

            // Sync frame 2: overwrites fg_curr_color (which WAS F11's cur_c, still
            // carrying fg_curr_done == done_11!) with sentinel blue (0,0,1) while
            // F11's delayed async present reads it! Must wait on ap_done_ev >= done_11.
            id<MTLCommandBuffer> cb_sync2 = [q commandBuffer];
            assert(cb_sync2 != nil);
            assert(fg_curr_done == ap_done_seq);
            [cb_sync2 encodeWaitForEvent:ctx.ap_done_ev value:fg_curr_done];
            fg_curr_done = 0;
            encode_fill_private(cb_sync2, fg_curr_color, 0.00f, 0.00f, 1.00f);
            encode_fill_private(cb_sync2, out_ring[0], 0.25f, 0.75f, 0.50f);
            MTLRenderPassDescriptor *ip2 = [MTLRenderPassDescriptor renderPassDescriptor];
            ip2.colorAttachments[0].texture = sync_interp_dst2;
            ip2.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            ip2.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> ienc2 = [cb_sync2 renderCommandEncoderWithDescriptor:ip2];
            [ienc2 setRenderPipelineState:guard_pipe];
            [ienc2 setFragmentTexture:out_ring[0] atIndex:0];
            [ienc2 setFragmentTexture:fg_prev_color atIndex:1];
            [ienc2 setFragmentTexture:fg_curr_color atIndex:2];
            [ienc2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [ienc2 endEncoding];
            [cb_sync2 commit];

            [cb_sync waitUntilCompleted];
            [cb_sync2 waitUntilCompleted];
            assert(cb_sync.status == MTLCommandBufferStatusCompleted);
            assert(cb_sync2.status == MTLCommandBufferStatusCompleted);
        }

        // Wait for worker completion and verify every single async + sync frame.
        test_ap_drain(&ctx);
        pthread_mutex_lock(&ctx.lock);
        ctx.stop = 1;
        pthread_cond_broadcast(&ctx.cv);
        pthread_mutex_unlock(&ctx.lock);
        pthread_join(th, NULL);

        assert(ctx.executed == NFRAMES);
        assert(ctx.skipped == 0);
        assert(atomic_load_explicit(&ctx.f0_cb1_completed, memory_order_acquire) == 1);
        assert(atomic_load_explicit(&ctx.f2_overwrote_before_f0_done, memory_order_acquire) == 0);
        for (int f = 0; f < NFRAMES; f++) {
            char lbl[64];
            snprintf(lbl, sizeof(lbl), "async_frame_%d_interp", f);
            read_center_rgb(interp_outs[f], rgb);
            assert_rgb_near(rgb, expected_interp[f][0], expected_interp[f][1], expected_interp[f][2], 0.02f, lbl);

            snprintf(lbl, sizeof(lbl), "async_frame_%d_real", f);
            read_center_rgb(real_outs[f], rgb);
            assert_rgb_near(rgb, frame_colors[f][0], frame_colors[f][1], frame_colors[f][2], 0.02f, lbl);
        }

        read_center_rgb(sync_interp_dst, rgb);
        assert_rgb_near(rgb, 0.35f, 0.35f, 0.35f, 0.02f, "sync_after_async_clamped");
        read_center_rgb(sync_interp_dst2, rgb);
        assert_rgb_near(rgb, 0.25f, 0.75f, 0.50f, 0.02f, "sync_frame2_real_motion");

        // 4. Also exercise non-blocking enqueue replacement (`wait_val <= taken_done`)
        //    with delayed async present to confirm zero deadlock and clean completion.
        struct async_ring_ctx ctx2 = {0};
        ctx2.dev = dev;
        ctx2.ap_queue = [dev newCommandQueue];
        ctx2.present_pipe = present_pipe;
        ctx2.guard_pipe = guard_pipe;
        ctx2.ap_ready_ev = [dev newSharedEvent];
        ctx2.ap_cb1_ev = [dev newSharedEvent];
        ctx2.ap_done_ev = [dev newSharedEvent];
        pthread_mutex_init(&ctx2.lock, NULL);
        pthread_cond_init(&ctx2.cv, NULL);
        assert(pthread_create(&th, NULL, test_ap_worker, &ctx2) == 0);

        fg_prev_done = fg_curr_done = fg_spare_done = 0;
        ap_slot_done_val[0] = ap_slot_done_val[1] = 0;
        ap_ready_seq = ap_done_seq = fg_async_seq = 0;
        {
            id<MTLCommandBuffer> cb_s = [q commandBuffer];
            encode_fill_private(cb_s, fg_prev_color, 0.40f, 0.40f, 0.40f);
            [cb_s commit];
            [cb_s waitUntilCompleted];
        }
        id<MTLTexture> repl_interp = make_shared_tex(dev, W, H);
        id<MTLTexture> repl_real = make_shared_tex(dev, W, H);
        for (int f = 0; f < 6; f++) {
            int slot = (int)(fg_async_seq & 1ull);
            id<MTLCommandBuffer> cb = [q commandBuffer];
            u64 wv = ap_slot_done_val[slot];
            if (fg_curr_done > wv) wv = fg_curr_done;
            if (wv > 0) [cb encodeWaitForEvent:ctx2.ap_done_ev value:wv];
            encode_fill_private(cb, fg_curr_color, 0.40f, 0.40f, 0.40f);
            encode_fill_private(cb, out_ring[slot], 0.85f, 0.15f, 0.15f);
            u64 rv = ++ap_ready_seq;
            u64 dv = ++ap_done_seq;
            ap_slot_done_val[slot] = dv;
            [cb encodeSignalEvent:ctx2.ap_ready_ev value:rv];
            [cb commit];

            id<MTLTexture> old_prev = fg_prev_color;
            id<MTLTexture> cur_c = fg_curr_color;
            fg_prev_color = fg_curr_color; fg_prev_done = dv;
            fg_curr_color = fg_spare_color; fg_curr_done = fg_spare_done;
            fg_spare_color = old_prev; fg_spare_done = dv;
            fg_async_seq++;

            struct test_ap_job job = {
                .out_c = out_ring[slot], .prev_c = old_prev, .cur_c = cur_c,
                .dst_interp = repl_interp, .dst_real = repl_real,
                .ready_val = rv, .done_val = dv, .wait_val = wv,
                .delay_ms = (f == 0) ? 40 : 5, .frame_idx = f
            };
            test_ap_enqueue(&ctx2, job, 0);
        }
        test_ap_drain(&ctx2);
        pthread_mutex_lock(&ctx2.lock);
        ctx2.stop = 1;
        pthread_cond_broadcast(&ctx2.cv);
        pthread_mutex_unlock(&ctx2.lock);
        pthread_join(th, NULL);
        assert(ctx2.executed + ctx2.skipped == 6);
        assert(ctx2.executed >= 1);
        read_center_rgb(repl_interp, rgb);
        assert_rgb_near(rgb, 0.40f, 0.40f, 0.40f, 0.02f, "nonblocking_replace_clamped");

        // 7. Allocation-failure paths in ap_worker_main (cb1 == nil and cb2 == nil)
        //    with a delayed earlier live reader on ap_queue. Verifies:
        //    - Neither cb1 nor cb2 is half-submitted when its partner fails to allocate.
        //    - A CPU-side retirement fallback (when cb_nop is also nil) waits for the
        //      earlier live reader (prev_done) via MTLSharedEventListener and never
        //      bumps ap_cb1_ev / ap_done_ev early.
        //    - Works across non-contiguous done_val gaps from ap_enqueue replacement.
        {
            static os_unfair_lock fail_ev_lock = OS_UNFAIR_LOCK_INIT;
            void (^bump_ev)(id<MTLSharedEvent>, u64) = ^(id<MTLSharedEvent> ev, u64 target) {
                if (!ev || target == 0) return;
                os_unfair_lock_lock(&fail_ev_lock);
                if (ev.signaledValue < target) ev.signaledValue = target;
                os_unfair_lock_unlock(&fail_ev_lock);
            };
            dispatch_queue_t ev_q = dispatch_queue_create("macbox.test.ap.ev", DISPATCH_QUEUE_SERIAL);
            assert(ev_q != nil);
            MTLSharedEventListener *ev_listener = [[MTLSharedEventListener alloc] initWithDispatchQueue:ev_q];
            assert(ev_listener != nil);

            __block void (^retire_when_ready)(id<MTLSharedEvent>, id<MTLSharedEvent>, id<MTLSharedEvent>,
                                              u64, u64, u64, u64, u64);
            __weak __block void (^weak_retire)(id<MTLSharedEvent>, id<MTLSharedEvent>, id<MTLSharedEvent>,
                                               u64, u64, u64, u64, u64);
            retire_when_ready = ^(id<MTLSharedEvent> ready_ev, id<MTLSharedEvent> cb1_ev, id<MTLSharedEvent> done_ev,
                                  u64 prev_done, u64 ready_val, u64 cb1_wait, u64 bump_cb1, u64 bump_done) {
                void (^self_blk)(id<MTLSharedEvent>, id<MTLSharedEvent>, id<MTLSharedEvent>,
                                 u64, u64, u64, u64, u64) = weak_retire;
                if (bump_cb1 == 0 && bump_done == 0) return;
                if (ready_val > 0 && ready_ev && ready_ev.signaledValue < ready_val) {
                    [ready_ev notifyListener:ev_listener atValue:ready_val
                                       block:^(id<MTLSharedEvent> ev, uint64_t val) {
                        (void)ev; (void)val;
                        self_blk(ready_ev, cb1_ev, done_ev, prev_done, 0, cb1_wait, bump_cb1, bump_done);
                    }];
                    return;
                }
                if (cb1_wait > 0 && cb1_ev && cb1_ev.signaledValue < cb1_wait) {
                    [cb1_ev notifyListener:ev_listener atValue:cb1_wait
                                     block:^(id<MTLSharedEvent> ev, uint64_t val) {
                        (void)ev; (void)val;
                        self_blk(ready_ev, cb1_ev, done_ev, prev_done, 0, 0, bump_cb1, bump_done);
                    }];
                    return;
                }
                if (prev_done > 0 && done_ev && done_ev.signaledValue < prev_done) {
                    [done_ev notifyListener:ev_listener atValue:prev_done
                                      block:^(id<MTLSharedEvent> ev, uint64_t val) {
                        (void)ev; (void)val;
                        self_blk(ready_ev, cb1_ev, done_ev, 0, 0, 0, bump_cb1, bump_done);
                    }];
                    return;
                }
                if (bump_cb1 > 0) bump_ev(cb1_ev, bump_cb1);
                if (bump_done > 0) bump_ev(done_ev, bump_done);
            };
            weak_retire = retire_when_ready;

            // Cases:
            //   0: cb1 == nil, cb_nop == nil (CPU-side retirement via listener)
            //   1: cb1 == nil, cb_nop != nil (GPU nop fallback waiting on prev_done)
            //   2: cb1 != nil, cb2 == nil (reuses cb1 as cb_nop waiting on prev_done)
            //   3: cb1 == nil, cb_nop == nil with skipped-job done_val gap (1 -> 3, prev_done=1)
            for (int mode = 0; mode < 4; mode++) {
                id<MTLCommandQueue> aq = [dev newCommandQueue];
                id<MTLSharedEvent> ready_ev = [dev newSharedEvent];
                id<MTLSharedEvent> cb1_ev = [dev newSharedEvent];
                id<MTLSharedEvent> done_ev = [dev newSharedEvent];
                id<MTLSharedEvent> gate_ev = [dev newSharedEvent];
                assert(aq && ready_ev && cb1_ev && done_ev && gate_ev);

                id<MTLTexture> b0 = make_private_tex(dev, W, H);
                id<MTLTexture> b1 = make_private_tex(dev, W, H);
                id<MTLTexture> out0 = make_private_tex(dev, W, H);
                id<MTLTexture> dst0_i = make_shared_tex(dev, W, H);
                id<MTLTexture> dst0_r = make_shared_tex(dev, W, H);
                id<MTLTexture> dst1_i = make_shared_tex(dev, W, H);
                {
                    id<MTLCommandBuffer> init_cb = [q commandBuffer];
                    encode_fill_private(init_cb, b0, 0.40f, 0.40f, 0.40f);
                    encode_fill_private(init_cb, b1, 0.40f, 0.40f, 0.40f);
                    encode_fill_private(init_cb, out0, 0.90f, 0.10f, 0.10f);
                    encode_fill_private(init_cb, dst1_i, 0.25f, 0.75f, 0.25f);
                    [init_cb encodeSignalEvent:ready_ev value:1];
                    [init_cb encodeSignalEvent:ready_ev value:2];
                    [init_cb commit];
                    [init_cb waitUntilCompleted];
                }

                // Earlier live reader (done_val = 1): blocked on GPU gate_ev >= 1.
                __block _Atomic int f0_done = 0;
                id<MTLCommandBuffer> f0_cb1 = [aq commandBuffer];
                id<MTLCommandBuffer> f0_cb2 = [aq commandBuffer];
                assert(f0_cb1 && f0_cb2);
                [f0_cb1 encodeWaitForEvent:ready_ev value:1];
                [f0_cb1 encodeWaitForEvent:gate_ev value:1];
                {
                    MTLRenderPassDescriptor *ip = [MTLRenderPassDescriptor renderPassDescriptor];
                    ip.colorAttachments[0].texture = dst0_i;
                    ip.colorAttachments[0].loadAction = MTLLoadActionDontCare;
                    ip.colorAttachments[0].storeAction = MTLStoreActionStore;
                    id<MTLRenderCommandEncoder> ienc = [f0_cb1 renderCommandEncoderWithDescriptor:ip];
                    [ienc setRenderPipelineState:guard_pipe];
                    [ienc setFragmentTexture:out0 atIndex:0];
                    [ienc setFragmentTexture:b0 atIndex:1];
                    [ienc setFragmentTexture:b1 atIndex:2];
                    [ienc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                    [ienc endEncoding];
                }
                [f0_cb1 encodeSignalEvent:cb1_ev value:1];
                [f0_cb1 addCompletedHandler:^(id<MTLCommandBuffer> done) {
                    (void)done;
                    atomic_store_explicit(&f0_done, 1, memory_order_release);
                }];
                [f0_cb1 commit];

                [f0_cb2 encodeWaitForEvent:ready_ev value:1];
                {
                    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
                    rp.colorAttachments[0].texture = dst0_r;
                    rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
                    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
                    id<MTLRenderCommandEncoder> renc = [f0_cb2 renderCommandEncoderWithDescriptor:rp];
                    [renc setRenderPipelineState:present_pipe];
                    [renc setFragmentTexture:b1 atIndex:0];
                    [renc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                    [renc endEncoding];
                }
                [f0_cb2 encodeWaitForEvent:cb1_ev value:1];
                [f0_cb2 encodeSignalEvent:done_ev value:1];
                [f0_cb2 commit];

                // Downstream producer overwrite of b0 waiting on done_ev >= 1,
                // plus a second producer waiter on done_ev >= fail_done_val.
                u64 prev_done = 1;
                u64 fail_done_val = (mode == 3) ? 3 : 2;
                __block _Atomic int overwrite_done = 0;
                id<MTLCommandBuffer> cb_overwrite = [q commandBuffer];
                [cb_overwrite encodeWaitForEvent:done_ev value:prev_done];
                encode_fill_private(cb_overwrite, b0, 1.0f, 0.0f, 0.0f);
                [cb_overwrite addCompletedHandler:^(id<MTLCommandBuffer> done) {
                    (void)done;
                    atomic_store_explicit(&overwrite_done, 1, memory_order_release);
                }];
                [cb_overwrite commit];

                id<MTLCommandBuffer> cb_wait_next = [q commandBuffer];
                [cb_wait_next encodeWaitForEvent:done_ev value:fail_done_val];
                [cb_wait_next commit];

                // Simulate ap_worker_main handling the next job under allocation failure.
                id<MTLCommandBuffer> cb1 = (mode == 2) ? [aq commandBuffer] : nil;
                id<MTLCommandBuffer> cb2 = nil;
                assert(!(cb1 && cb2));
                id<MTLCommandBuffer> cb_nop = cb1 ? cb1 : ((mode == 1) ? [aq commandBuffer] : nil);
                if (cb_nop) {
                    [cb_nop encodeWaitForEvent:ready_ev value:2];
                    if (prev_done > 0) {
                        [cb_nop encodeWaitForEvent:cb1_ev value:prev_done];
                        [cb_nop encodeWaitForEvent:done_ev value:prev_done];
                    }
                    [cb_nop encodeSignalEvent:cb1_ev value:fail_done_val];
                    [cb_nop encodeSignalEvent:done_ev value:fail_done_val];
                    [cb_nop commit];
                } else {
                    retire_when_ready(ready_ev, cb1_ev, done_ev, prev_done, 2, prev_done, fail_done_val, fail_done_val);
                }

                // While gate_ev == 0, earlier live reader is still active: neither event
                // nor the downstream overwrite may advance early.
                usleep(35 * 1000);
                assert(atomic_load_explicit(&f0_done, memory_order_acquire) == 0);
                assert(atomic_load_explicit(&overwrite_done, memory_order_acquire) == 0);
                assert(cb1_ev.signaledValue == 0);
                assert(done_ev.signaledValue == 0);

                // Release the earlier live reader and verify clean completion with intact b0.
                gate_ev.signaledValue = 1;
                [f0_cb1 waitUntilCompleted];
                [f0_cb2 waitUntilCompleted];
                [cb_overwrite waitUntilCompleted];
                [cb_wait_next waitUntilCompleted];
                assert(f0_cb1.status == MTLCommandBufferStatusCompleted);
                assert(f0_cb2.status == MTLCommandBufferStatusCompleted);
                assert(cb_overwrite.status == MTLCommandBufferStatusCompleted);
                assert(cb_wait_next.status == MTLCommandBufferStatusCompleted);
                assert(cb1_ev.signaledValue >= fail_done_val);
                assert(done_ev.signaledValue >= fail_done_val);

                // Earlier reader must have observed intact b0 (0.40), clamping red ghost to 0.40.
                read_center_rgb(dst0_i, rgb);
                assert_rgb_near(rgb, 0.40f, 0.40f, 0.40f, 0.02f, "alloc_fail_earlier_reader_intact");
                // Failed frame's dst1_i must remain untouched (green 0.25, 0.75, 0.25).
                read_center_rgb(dst1_i, rgb);
                assert_rgb_near(rgb, 0.25f, 0.75f, 0.25f, 0.02f, "alloc_fail_no_half_submit");
            }
        }
    }
    return 0;
}
BODY
} > "$tmp/check.m"

clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -framework Metal \
    "$tmp/check.m" -o "$tmp/check"
"$tmp/check"
echo "fg-color-guard: ok"
