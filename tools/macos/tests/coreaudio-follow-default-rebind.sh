#!/bin/sh
# Exercise CoreAudio render-unit live rebinding races and callback ownership
# directly from coreaudio-follow-default-output.patch:
#   1. Releasing a stream while rebind is paused in retry backoff
#      (wait_stream_rebind_ms) and while paused in open_render_unit right
#      after starting the replacement unit, ensuring one lock discipline on
#      stream->dead and clean teardown without use-after-free.
#   2. Concurrent/overlapping render callbacks between old and replacement
#      units before swap and during old-unit stop: only one callback may
#      consume frames from the stream; the inactive unit emits silence.
#   3. Replacement failure (device open failure or AudioOutputUnitStart failure)
#      leaving the original AudioUnit started, intact, and usable.
#   4. Default output switching before/during ensure_default_listener_locked
#      on first-stream registration, ensuring the post-install snapshot triggers
#      rebinding without a missed notification.
#
# Built natively with ThreadSanitizer when supported: no Wine, no hardware.
# Usage: coreaudio-follow-default-rebind.sh [output-patch]
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
patch_file=${1:-"$root/tools/macos/patches/coreaudio-follow-default-output.patch"}
[ -r "$patch_file" ] || { echo "Cannot read $patch_file" >&2; exit 1; }
cc=${CC:-cc}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-rebind-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

awk '/^@@ / { print "#error hunk boundary in an extracted piece"; h = 1; next }
     !h || /^[-\\]/ { next }
     { print substr($0, 2) }' "$patch_file" > "$tmp/patched.txt"

extract() {
    awk "$2" "$tmp/patched.txt" > "$tmp/$1.c"
    [ -s "$tmp/$1.c" ] || { echo "Cannot find $1 in $patch_file" >&2; exit 1; }
}

extract render_ctx '/^struct coreaudio_render_ctx$/ { f = 1 } f { print } f && /^};$/ { exit }'
extract render_cb_head '/^    struct coreaudio_render_ctx \*ctx = user;$/ { f = 1 } f { print } f && /to_copy_bytes = to_copy_frames/ { exit }'
extract rebind_globals '/^static pthread_mutex_t default_streams_lock / { f = 1 } f { print } f && /^static BOOL default_listener_installed / { exit }'
extract open_render_unit '/^static HRESULT open_render_unit\(/ { f = 1 } f { print } f && /^}$/ { exit }'
extract wait_rebind '/^static BOOL wait_stream_rebind_ms\(/ { f = 1 } f { print } f && /^}$/ { exit }'
extract rebind_streams '/^static void rebind_default_streams\(void\)$/ { f = 1 } f { print } f && /^}$/ { exit }'
extract ensure_listener '/^static void ensure_default_listener_locked\(void\)$/ { f = 1 } f { print } f && /^}$/ { exit }'
extract register_stream '/^static void register_default_stream\(/ { f = 1 } f { print } f && /^}$/ { exit }'
extract release_teardown '/NtClose\(params->timer_thread\);/ { seen = 1; next } seen && /^    if\(stream->follow_default\)\{$/ { f = 1 } f { print } f && /^    free\(stream->render_ctx\);$/ { exit }'

cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <os/lock.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef uint32_t AudioDeviceID;
typedef uint32_t UInt32;
typedef int32_t INT32;
typedef uint32_t UINT32;
typedef uint64_t UINT64;
typedef uint8_t BYTE;
typedef int32_t OSStatus;
typedef int32_t HRESULT;
typedef int BOOL;
typedef uint32_t AudioUnitRenderActionFlags;

#define TRUE 1
#define FALSE 0
#define noErr 0
#define S_OK ((HRESULT)0)
#define E_FAIL ((HRESULT)0x80004005L)
#define E_OUTOFMEMORY ((HRESULT)0x8007000EL)
#define AUDCLNT_E_DEVICE_INVALIDATED ((HRESULT)0x88890004L)
#define SUCCEEDED(hr) ((HRESULT)(hr) >= 0)
#define FAILED(hr) ((HRESULT)(hr) < 0)
#define min(a, b) ((a) < (b) ? (a) : (b))
#define WARN(...) ((void)0)

enum { kAudioObjectUnknown = 0, kAudioObjectSystemObject = 1 };
enum { kAudioHardwarePropertyDefaultOutputDevice = 1 };
enum { kAudioObjectPropertyScopeGlobal = 1, kAudioObjectPropertyElementMain = 0 };
enum { kAudioUnitProperty_SetRenderCallback = 1 };
enum { kAudioUnitScope_Input = 1 };
enum { WAVE_FORMAT_PCM = 1 };
enum { A = 101, B = 102, C = 103, D = 104 };

typedef struct {
    UInt32 mSelector;
    UInt32 mScope;
    UInt32 mElement;
} AudioObjectPropertyAddress;
typedef void (^AudioObjectPropertyListenerBlock)(UInt32 count, const AudioObjectPropertyAddress *addrs);

typedef enum { eRender, eCapture, eAll } EDataFlow;
typedef enum { AUDCLNT_SHAREMODE_SHARED } AUDCLNT_SHAREMODE;

typedef struct { int unused; } AudioStreamBasicDescription;
typedef struct { int unused; } AudioTimeStamp;
typedef struct {
    UInt32 mNumberBuffers;
    struct {
        void *mData;
    } mBuffers[1];
} AudioBufferList;

typedef struct {
    uint16_t wFormatTag;
    uint16_t nChannels;
    uint32_t nSamplesPerSec;
    uint32_t nAvgBytesPerSec;
    uint16_t nBlockAlign;
    uint16_t wBitsPerSample;
    uint16_t cbSize;
} WAVEFORMATEX;

typedef OSStatus (*AURenderCallback)(void *user, AudioUnitRenderActionFlags *flags,
                                     const AudioTimeStamp *ts, UInt32 bus,
                                     UInt32 nframes, AudioBufferList *data);
typedef struct {
    AURenderCallback inputProc;
    void *inputProcRefCon;
} AURenderCallbackStruct;

struct fake_unit {
    AudioDeviceID dev_id;
    BOOL initialized;
    BOOL started;
    BOOL stopped;
    BOOL disposed;
    AURenderCallback cb;
    void *refcon;
};
typedef struct fake_unit *AudioComponentInstance;

#include "render_ctx.c"

struct coreaudio_stream {
    os_unfair_lock lock;
    AudioComponentInstance unit;
    void *converter;
    AudioStreamBasicDescription dev_desc;
    AudioDeviceID dev_id;
    AudioDeviceID bound_dev_id;
    AudioDeviceID rebind_attempt_dev;
    struct coreaudio_render_ctx *render_ctx;
    BOOL follow_default;
    BOOL dead;
    unsigned int rebind_active;
    struct coreaudio_stream *next_default;

    EDataFlow flow;
    uint32_t flags;
    AUDCLNT_SHAREMODE share;
    void *event;

    BOOL playing, please_quit;
    int64_t period;
    UINT32 period_frames;
    UINT32 bufsize_frames, resamp_bufsize_frames;
    UINT32 lcl_offs_frames, held_frames, wri_offs_frames, tmp_buffer_frames;
    UINT32 cap_bufsize_frames, cap_offs_frames, cap_held_frames;
    UINT32 wrap_bufsize_frames;
    UINT64 written_frames;
    INT32 getbuf_last;
    WAVEFORMATEX *fmt;
    BYTE *local_buffer, *cap_buffer, *wrap_buffer, *resamp_buffer, *tmp_buffer;
};

static void silence_buffer(struct coreaudio_stream *stream, BYTE *buffer, UINT32 frames)
{
    memset(buffer, 0, frames * stream->fmt->nBlockAlign);
}

static OSStatus ca_render_cb(void *user, AudioUnitRenderActionFlags *flags,
                             const AudioTimeStamp *ts, UInt32 bus, UInt32 nframes,
                             AudioBufferList *data)
{
    (void)flags;
    (void)ts;
    (void)bus;
#include "render_cb_head.c"
        chunk_bytes = (stream->bufsize_frames - stream->lcl_offs_frames) * stream->fmt->nBlockAlign;
        if(to_copy_bytes > chunk_bytes){
            memcpy(data->mBuffers[0].mData, stream->local_buffer + lcl_offs_bytes, chunk_bytes);
            memcpy(((BYTE *)data->mBuffers[0].mData) + chunk_bytes, stream->local_buffer, to_copy_bytes - chunk_bytes);
        }else
            memcpy(data->mBuffers[0].mData, stream->local_buffer + lcl_offs_bytes, to_copy_bytes);

        stream->lcl_offs_frames += to_copy_frames;
        stream->lcl_offs_frames %= stream->bufsize_frames;
        stream->held_frames -= to_copy_frames;
    }else
        to_copy_bytes = to_copy_frames = 0;

    if(nframes > to_copy_frames)
        silence_buffer(stream, ((BYTE *)data->mBuffers[0].mData) + to_copy_bytes, nframes - to_copy_frames);

    os_unfair_lock_unlock(&stream->lock);

    return noErr;
}

#include "rebind_globals.c"

/* Controllable stubs */
static pthread_mutex_t stub_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t stub_cv = PTHREAD_COND_INITIALIZER;
static AudioDeviceID stub_default_dev = kAudioObjectUnknown;
static int fail_get_unit_remaining = 0;
static int fail_start_unit_remaining = 0;
static int active_units_alive = 0;
static int total_units_created = 0;
static int total_units_disposed = 0;
static BOOL pause_in_start = FALSE;
static BOOL paused_in_start = FALSE;
static BOOL allow_start_resume = FALSE;
static BOOL notify_on_timedwait = FALSE;
static BOOL paused_in_timedwait = FALSE;

typedef void (*unit_hook_fn)(AudioComponentInstance unit);
static unit_hook_fn on_unit_start_hook = NULL;
static unit_hook_fn on_unit_stop_hook = NULL;

static AudioDeviceID default_output_dev_id(void)
{
    pthread_mutex_lock(&stub_lock);
    AudioDeviceID d = stub_default_dev;
    pthread_mutex_unlock(&stub_lock);
    return d;
}

static void set_default_dev(AudioDeviceID d)
{
    pthread_mutex_lock(&stub_lock);
    stub_default_dev = d;
    pthread_mutex_unlock(&stub_lock);
}

static BOOL device_has_channels(AudioDeviceID device, EDataFlow flow)
{
    (void)flow;
    return device != kAudioObjectUnknown;
}

static HRESULT osstatus_to_hresult(OSStatus sc)
{
    return sc == noErr ? S_OK : E_FAIL;
}

static AudioComponentInstance get_audiounit(EDataFlow flow, AudioDeviceID adevid, BOOL use_default_au)
{
    struct fake_unit *u;
    (void)flow;
    (void)use_default_au;

    pthread_mutex_lock(&stub_lock);
    if (fail_get_unit_remaining > 0) {
        fail_get_unit_remaining--;
        pthread_mutex_unlock(&stub_lock);
        return NULL;
    }
    active_units_alive++;
    total_units_created++;
    pthread_mutex_unlock(&stub_lock);

    u = calloc(1, sizeof(*u));
    assert(u);
    u->dev_id = adevid;
    return u;
}

static HRESULT ca_setup_audiounit(EDataFlow flow, AudioComponentInstance unit,
                                  const WAVEFORMATEX *fmt, AudioStreamBasicDescription *dev_desc,
                                  void **converter)
{
    (void)flow;
    (void)unit;
    (void)fmt;
    (void)converter;
    memset(dev_desc, 0, sizeof(*dev_desc));
    return S_OK;
}

static OSStatus AudioUnitSetProperty(AudioComponentInstance unit, int prop, int scope, int elem,
                                     const void *data, UInt32 size)
{
    const AURenderCallbackStruct *in = data;
    (void)prop;
    (void)scope;
    (void)elem;
    assert(size == sizeof(*in));
    unit->cb = in->inputProc;
    unit->refcon = in->inputProcRefCon;
    return noErr;
}

static OSStatus AudioUnitInitialize(AudioComponentInstance unit)
{
    unit->initialized = TRUE;
    return noErr;
}

static OSStatus AudioOutputUnitStart(AudioComponentInstance unit)
{
    unit_hook_fn hook;

    pthread_mutex_lock(&stub_lock);
    if (fail_start_unit_remaining > 0) {
        fail_start_unit_remaining--;
        pthread_mutex_unlock(&stub_lock);
        return -50;
    }
    unit->started = TRUE;
    unit->stopped = FALSE;
    hook = on_unit_start_hook;
    if (pause_in_start) {
        paused_in_start = TRUE;
        pthread_cond_broadcast(&stub_cv);
        while (!allow_start_resume)
            pthread_cond_wait(&stub_cv, &stub_lock);
    }
    pthread_mutex_unlock(&stub_lock);

    if (hook)
        hook(unit);
    return noErr;
}

static OSStatus AudioOutputUnitStop(AudioComponentInstance unit)
{
    unit_hook_fn hook;

    pthread_mutex_lock(&stub_lock);
    hook = on_unit_stop_hook;
    pthread_mutex_unlock(&stub_lock);

    if (hook)
        hook(unit);

    unit->stopped = TRUE;
    unit->started = FALSE;
    return noErr;
}

static OSStatus AudioComponentInstanceDispose(AudioComponentInstance unit)
{
    assert(!unit->disposed);
    unit->disposed = TRUE;
    free(unit);
    pthread_mutex_lock(&stub_lock);
    active_units_alive--;
    total_units_disposed++;
    pthread_mutex_unlock(&stub_lock);
    return noErr;
}

static int test_cond_timedwait(pthread_cond_t *cond, pthread_mutex_t *mutex, const struct timespec *ts)
{
    pthread_mutex_lock(&stub_lock);
    if (notify_on_timedwait) {
        paused_in_timedwait = TRUE;
        pthread_cond_broadcast(&stub_cv);
    }
    pthread_mutex_unlock(&stub_lock);
    return pthread_cond_timedwait(cond, mutex, ts);
}

typedef void (*listener_install_hook_fn)(void);
static listener_install_hook_fn on_listener_install_hook = NULL;
static AudioObjectPropertyListenerBlock installed_listener_block = NULL;

static OSStatus AudioObjectAddPropertyListenerBlock(
    uint32_t obj, const AudioObjectPropertyAddress *addr,
    dispatch_queue_t q, AudioObjectPropertyListenerBlock block)
{
    (void)obj;
    (void)addr;
    (void)q;
    if (on_listener_install_hook)
        on_listener_install_hook();
    if (installed_listener_block)
        Block_release(installed_listener_block);
    installed_listener_block = Block_copy(block);
    return noErr;
}

#include "open_render_unit.c"
#define pthread_cond_timedwait test_cond_timedwait
#include "wait_rebind.c"
#undef pthread_cond_timedwait
#include "rebind_streams.c"
#include "ensure_listener.c"
#include "register_stream.c"

static void release_stream_under_test(struct coreaudio_stream *stream)
{
#include "release_teardown.c"
    free(stream->local_buffer);
    free(stream->fmt);
    free(stream);
}

static struct coreaudio_stream *make_unregistered_stream(AudioDeviceID dev_id, UINT32 buf_frames)
{
    struct coreaudio_stream *s = calloc(1, sizeof(*s));
    HRESULT hr;

    assert(s);
    s->lock = OS_UNFAIR_LOCK_INIT;
    s->flow = eRender;
    s->dev_id = dev_id;
    s->follow_default = TRUE;
    s->bufsize_frames = buf_frames;
    s->fmt = calloc(1, sizeof(*s->fmt));
    assert(s->fmt);
    s->fmt->wFormatTag = WAVE_FORMAT_PCM;
    s->fmt->nChannels = 2;
    s->fmt->nSamplesPerSec = 48000;
    s->fmt->wBitsPerSample = 32;
    s->fmt->nBlockAlign = 8;
    s->local_buffer = calloc(buf_frames, s->fmt->nBlockAlign);
    assert(s->local_buffer);

    hr = open_render_unit(s, dev_id, FALSE, TRUE, &s->unit, &s->render_ctx, &s->dev_desc);
    assert(SUCCEEDED(hr));
    s->bound_dev_id = dev_id;
    return s;
}

static struct coreaudio_stream *make_test_stream(AudioDeviceID dev_id, UINT32 buf_frames)
{
    struct coreaudio_stream *s = make_unregistered_stream(dev_id, buf_frames);
    pthread_mutex_lock(&default_streams_lock);
    s->next_default = default_streams;
    default_streams = s;
    pthread_mutex_unlock(&default_streams_lock);
    return s;
}

static void fill_sequential(struct coreaudio_stream *s, UINT32 count)
{
    float *buf = (float *)s->local_buffer;
    for (UINT32 i = 0; i < count; ++i) {
        float v = (float)(i + 1);
        buf[2 * i] = v;
        buf[2 * i + 1] = v;
    }
    s->held_frames = count;
    s->lcl_offs_frames = 0;
}

static void invoke_unit_cb(AudioComponentInstance unit, UINT32 nframes, float *out_stereo)
{
    AudioBufferList list;
    memset(out_stereo, 0x7f, nframes * 2 * sizeof(float));
    list.mNumberBuffers = 1;
    list.mBuffers[0].mData = out_stereo;
    assert(unit && unit->cb);
    assert(unit->cb(unit->refcon, NULL, NULL, 0, nframes, &list) == noErr);
}

static void assert_all_zero(const float *buf, UINT32 frames)
{
    for (UINT32 i = 0; i < frames * 2; ++i)
        assert(buf[i] == 0.0f);
}

static void assert_sequential(const float *buf, UINT32 start_val, UINT32 frames)
{
    for (UINT32 i = 0; i < frames; ++i) {
        float want = (float)(start_val + i);
        if (buf[2 * i] != want || buf[2 * i + 1] != want) {
            fprintf(stderr, "mismatch at frame %u (start_val=%u): got (%g, %g) want %g\n",
                    i, start_val, buf[2 * i], buf[2 * i + 1], want);
            assert(0);
        }
    }
}

static void reset_stubs(void)
{
    pthread_mutex_lock(&stub_lock);
    stub_default_dev = kAudioObjectUnknown;
    fail_get_unit_remaining = 0;
    fail_start_unit_remaining = 0;
    pause_in_start = FALSE;
    paused_in_start = FALSE;
    allow_start_resume = FALSE;
    notify_on_timedwait = FALSE;
    paused_in_timedwait = FALSE;
    on_unit_start_hook = NULL;
    on_unit_stop_hook = NULL;
    on_listener_install_hook = NULL;
    pthread_mutex_unlock(&stub_lock);
}

static void *rebind_thread_fn(void *arg)
{
    (void)arg;
    rebind_default_streams();
    return NULL;
}

/* Test 1a: release while rebind is paused in wait_stream_rebind_ms backoff */
static void test_release_during_paused_backoff(void)
{
    struct coreaudio_stream *s;
    pthread_t th;

    reset_stubs();
    set_default_dev(A);
    s = make_test_stream(A, 16);
    set_default_dev(B);

    pthread_mutex_lock(&stub_lock);
    fail_start_unit_remaining = 3;
    notify_on_timedwait = TRUE;
    pthread_mutex_unlock(&stub_lock);

    assert(pthread_create(&th, NULL, rebind_thread_fn, NULL) == 0);

    pthread_mutex_lock(&stub_lock);
    while (!paused_in_timedwait)
        pthread_cond_wait(&stub_cv, &stub_lock);
    pthread_mutex_unlock(&stub_lock);

    release_stream_under_test(s);
    assert(pthread_join(th, NULL) == 0);
    assert(active_units_alive == 0);
    assert(default_streams == NULL);
    printf("ok - release during paused rebind backoff completes cleanly\n");
}

static void *release_thread_fn(void *arg)
{
    release_stream_under_test((struct coreaudio_stream *)arg);
    return NULL;
}

/* Test 1b: release while rebind is paused inside open_render_unit right before swap */
static void test_release_during_paused_open_unit(void)
{
    struct coreaudio_stream *s;
    pthread_t rebind_th, rel_th;

    reset_stubs();
    set_default_dev(A);
    s = make_test_stream(A, 16);
    set_default_dev(B);

    pthread_mutex_lock(&stub_lock);
    pause_in_start = TRUE;
    allow_start_resume = FALSE;
    pthread_mutex_unlock(&stub_lock);

    assert(pthread_create(&rebind_th, NULL, rebind_thread_fn, NULL) == 0);

    pthread_mutex_lock(&stub_lock);
    while (!paused_in_start)
        pthread_cond_wait(&stub_cv, &stub_lock);
    pthread_mutex_unlock(&stub_lock);

    assert(pthread_create(&rel_th, NULL, release_thread_fn, s) == 0);

    /* Wait under default_streams_lock until release_stream has set s->dead
     * and entered pthread_cond_wait(&default_streams_cv). */
    for (;;) {
        BOOL marked_dead;
        pthread_mutex_lock(&default_streams_lock);
        marked_dead = s->dead;
        pthread_mutex_unlock(&default_streams_lock);
        if (marked_dead)
            break;
        sched_yield();
    }

    pthread_mutex_lock(&stub_lock);
    allow_start_resume = TRUE;
    pthread_cond_broadcast(&stub_cv);
    pthread_mutex_unlock(&stub_lock);

    assert(pthread_join(rebind_th, NULL) == 0);
    assert(pthread_join(rel_th, NULL) == 0);
    assert(active_units_alive == 0);
    assert(default_streams == NULL);
    printf("ok - release during paused replacement unit start aborts swap cleanly\n");
}

/* Test 2: interval where both units are started/stopping cannot double-consume stream */
static struct coreaudio_stream *g_overlap_stream = NULL;
static AudioComponentInstance g_old_unit = NULL;
static int g_start_hook_calls = 0;
static int g_stop_hook_calls = 0;

static void overlap_start_hook(AudioComponentInstance new_unit)
{
    float new_out[8], old_out[8];
    g_start_hook_calls++;
    /* Both old_unit and new_unit are started; new_unit must emit silence
     * while old_unit continues consuming frames 5..8. */
    invoke_unit_cb(new_unit, 4, new_out);
    assert_all_zero(new_out, 4);
    invoke_unit_cb(g_old_unit, 4, old_out);
    assert_sequential(old_out, 5, 4);
}

static void overlap_stop_hook(AudioComponentInstance old_unit)
{
    float old_out[8], new_out[8];
    g_stop_hook_calls++;
    /* Swap has occurred; old_unit is stopping and must emit silence while
     * new_unit now consumes frames 9..12. */
    invoke_unit_cb(old_unit, 4, old_out);
    assert_all_zero(old_out, 4);
    invoke_unit_cb(g_overlap_stream->unit, 4, new_out);
    assert_sequential(new_out, 9, 4);
}

static void test_overlapping_callbacks_exclusive(void)
{
    struct coreaudio_stream *s;
    float out[8];

    reset_stubs();
    set_default_dev(A);
    s = make_test_stream(A, 16);
    fill_sequential(s, 16);
    s->playing = TRUE;

    invoke_unit_cb(s->unit, 4, out);
    assert_sequential(out, 1, 4);

    g_overlap_stream = s;
    g_old_unit = s->unit;
    g_start_hook_calls = 0;
    g_stop_hook_calls = 0;
    on_unit_start_hook = overlap_start_hook;
    on_unit_stop_hook = overlap_stop_hook;

    set_default_dev(B);
    rebind_default_streams();

    on_unit_start_hook = NULL;
    on_unit_stop_hook = NULL;

    assert(g_start_hook_calls == 1);
    assert(g_stop_hook_calls == 1);
    assert(s->unit != g_old_unit);
    assert(s->bound_dev_id == B);

    invoke_unit_cb(s->unit, 4, out);
    assert_sequential(out, 13, 4);
    assert(s->held_frames == 0);

    release_stream_under_test(s);
    assert(active_units_alive == 0);
    printf("ok - overlapping start/stop callbacks never double-consume stream\n");
}

/* Test 3: failed replacement leaves original unit started, bound, and usable */
static void test_failed_replacement_keeps_original_usable(void)
{
    struct coreaudio_stream *s;
    AudioComponentInstance orig_unit;
    float out[8];

    reset_stubs();
    set_default_dev(A);
    s = make_test_stream(A, 16);
    orig_unit = s->unit;
    fill_sequential(s, 12);
    s->playing = TRUE;

    /* Subcase A: get_audiounit fails on all 3 attempts */
    set_default_dev(B);
    pthread_mutex_lock(&stub_lock);
    fail_get_unit_remaining = 3;
    pthread_mutex_unlock(&stub_lock);
    rebind_default_streams();

    assert(s->unit == orig_unit);
    assert(!orig_unit->stopped && !orig_unit->disposed);
    assert(s->bound_dev_id == A);
    invoke_unit_cb(s->unit, 4, out);
    assert_sequential(out, 1, 4);

    /* Subcase B: AudioOutputUnitStart fails on all 3 attempts after init */
    pthread_mutex_lock(&default_streams_lock);
    s->rebind_attempt_dev = kAudioObjectUnknown;
    pthread_mutex_unlock(&default_streams_lock);
    set_default_dev(C);
    pthread_mutex_lock(&stub_lock);
    fail_start_unit_remaining = 3;
    pthread_mutex_unlock(&stub_lock);
    rebind_default_streams();

    assert(s->unit == orig_unit);
    assert(!orig_unit->stopped && !orig_unit->disposed);
    assert(s->bound_dev_id == A);
    invoke_unit_cb(s->unit, 4, out);
    assert_sequential(out, 5, 4);

    /* Subsequent switch to a working device succeeds and delivers remaining frames */
    pthread_mutex_lock(&default_streams_lock);
    s->rebind_attempt_dev = kAudioObjectUnknown;
    pthread_mutex_unlock(&default_streams_lock);
    set_default_dev(D);
    rebind_default_streams();

    assert(s->unit != orig_unit);
    assert(s->bound_dev_id == D);
    invoke_unit_cb(s->unit, 4, out);
    assert_sequential(out, 9, 4);
    assert(s->held_frames == 0);

    release_stream_under_test(s);
    assert(active_units_alive == 0);
    assert(total_units_created == total_units_disposed);
    printf("ok - failed replacement leaves original unit started and usable\n");
}

/* Test 4: default output change during first-stream listener installation */
static void switch_to_B_on_install(void)
{
    set_default_dev(B);
}

static void test_switch_during_registration(void)
{
    struct coreaudio_stream *s;
    AudioComponentInstance orig_unit;

    reset_stubs();
    set_default_dev(A);
    s = make_unregistered_stream(A, 16);
    orig_unit = s->unit;

    pthread_mutex_lock(&default_streams_lock);
    default_listener_installed = FALSE;
    default_rebind_queue = NULL;
    pthread_mutex_unlock(&default_streams_lock);
    on_listener_install_hook = switch_to_B_on_install;

    /* Simulate default switching to B while ensure_default_listener_locked
     * installs the listener (so the listener misses the A->B event). */
    register_default_stream(s);
    on_listener_install_hook = NULL;
    assert(default_rebind_queue != NULL);
    dispatch_sync(default_rebind_queue, ^{});

    assert(s->unit != orig_unit);
    assert(s->bound_dev_id == B);

    /* Subsequent switch after registration fires via the installed listener. */
    set_default_dev(C);
    assert(installed_listener_block != NULL);
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    dispatch_sync(default_rebind_queue, ^{
        installed_listener_block(1, &addr);
    });
    assert(s->bound_dev_id == C);

    release_stream_under_test(s);
    assert(active_units_alive == 0);
    assert(total_units_created == total_units_disposed);
    printf("ok - default switch during registration triggers rebind without missed event\n");
}

int main(void)
{
    test_release_during_paused_backoff();
    test_release_during_paused_open_unit();
    test_overlapping_callbacks_exclusive();
    test_failed_replacement_keeps_original_usable();
    test_switch_during_registration();
    puts("PASS: coreaudio rebind race and callback exclusivity checks");
    return 0;
}
C

tsan_flag=""
if echo 'int main(void){return 0;}' | "$cc" -fsanitize=thread -x c - -o "$tmp/tsan_probe" 2>/dev/null; then
    tsan_flag="-fsanitize=thread"
fi

"$cc" -std=gnu11 -fblocks -Wall -Wextra -Werror -Wno-unused-function -O1 -g $tsan_flag \
    -I"$tmp" "$tmp/test.c" -lpthread -o "$tmp/test"
"$tmp/test"
