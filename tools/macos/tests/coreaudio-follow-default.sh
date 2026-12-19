#!/bin/sh
# Exercise CoreAudio render stream setup, playback drain, and teardown with
# MACBOX_AUDIO_FOLLOW_DEFAULT enabled (default) and disabled (=0).
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)
wine=${WINE:-"$root/target/wine-cx/bin/wine"}
if [ ! -x "$wine" ] && [ -z "${WINE:-}" ]; then
    wine="$HOME/Library/Caches/macbox-gdk/target/wine-cx/bin/wine"
fi
[ -x "$wine" ] || { echo "Set WINE to the CrossOver wine executable." >&2; exit 1; }
wineserver="$(dirname -- "$wine")/wineserver"
[ -x "$wineserver" ] || { echo "Cannot find wineserver next to wine." >&2; exit 1; }
cc=${MINGW_CC:-x86_64-w64-mingw32-gcc}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-coreaudio-follow.XXXXXX")
export WINEPREFIX="$tmp/prefix"
export WINESERVER="$wineserver"
cleanup() {
    if [ -d "$WINEPREFIX" ]; then
        "$wineserver" -w
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT

"$cc" -std=gnu11 -Wall -Wextra -Werror -O2 -x c - -lole32 -luuid -o "$tmp/probe.exe" <<'PROBE'
// Synthetic WASAPI render probe exercising default-output tracking and teardown.
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0a00
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <stdio.h>

#define STREAM_COUNT 3
#define WAIT_MS 5000
#define BUFFER_DURATION_100NS 1000000

struct stream {
    IAudioClient *client;
    IAudioRenderClient *render;
    UINT32 capacity;
    BOOL started;
};

static BOOL checked(const char *operation, HRESULT result)
{
    if (FAILED(result)) {
        fprintf(stderr, "%s failed: HRESULT 0x%08lx\n", operation, (unsigned long)result);
        return FALSE;
    }
    return TRUE;
}

static BOOL open_stream(IMMDevice *device, struct stream *stream)
{
    WAVEFORMATEX *format = NULL;
    if (!checked("IMMDevice::Activate", IMMDevice_Activate(device, &IID_IAudioClient,
                   CLSCTX_INPROC_SERVER, NULL, (void **)&stream->client)) ||
        !checked("IAudioClient::GetMixFormat", IAudioClient_GetMixFormat(stream->client, &format))) {
        return FALSE;
    }

    HRESULT result = IAudioClient_Initialize(stream->client, AUDCLNT_SHAREMODE_SHARED, 0,
                                             BUFFER_DURATION_100NS, 0, format, NULL);
    CoTaskMemFree(format);
    if (!checked("IAudioClient::Initialize", result)) return FALSE;

    return checked("IAudioClient::GetBufferSize",
                   IAudioClient_GetBufferSize(stream->client, &stream->capacity)) &&
           checked("IAudioClient::GetService(IAudioRenderClient)",
                   IAudioClient_GetService(stream->client, &IID_IAudioRenderClient,
                                           (void **)&stream->render));
}

static BOOL prime_and_start(struct stream *stream)
{
    BYTE *samples = NULL;
    if (!checked("IAudioRenderClient::GetBuffer",
                 IAudioRenderClient_GetBuffer(stream->render, stream->capacity, &samples)) ||
        !checked("IAudioRenderClient::ReleaseBuffer",
                 IAudioRenderClient_ReleaseBuffer(stream->render, stream->capacity,
                                                  AUDCLNT_BUFFERFLAGS_SILENT)) ||
        !checked("IAudioClient::Start", IAudioClient_Start(stream->client))) {
        return FALSE;
    }
    stream->started = TRUE;
    return TRUE;
}

static BOOL wait_for_empty(struct stream *stream)
{
    ULONGLONG deadline = GetTickCount64() + WAIT_MS;
    UINT32 padding = stream->capacity;
    do {
        if (!checked("IAudioClient::GetCurrentPadding",
                     IAudioClient_GetCurrentPadding(stream->client, &padding))) {
            return FALSE;
        }
        if (!padding) return TRUE;
        Sleep(5);
    } while (GetTickCount64() < deadline);

    fprintf(stderr, "Playback failed to drain (%u/%u frames buffered)\n", padding, stream->capacity);
    return FALSE;
}

static void close_stream(struct stream *stream)
{
    if (stream->started) IAudioClient_Stop(stream->client);
    if (stream->render) IAudioRenderClient_Release(stream->render);
    if (stream->client) IAudioClient_Release(stream->client);
}

int main(void)
{
    IMMDeviceEnumerator *enumerator = NULL;
    IMMDevice *device = NULL;
    struct stream streams[STREAM_COUNT] = {0};
    int status = 1;

    if (!checked("CoInitializeEx", CoInitializeEx(NULL, COINIT_MULTITHREADED))) return status;
    if (!checked("CoCreateInstance(MMDeviceEnumerator)",
                 CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_INPROC_SERVER,
                                  &IID_IMMDeviceEnumerator, (void **)&enumerator)) ||
        !checked("IMMDeviceEnumerator::GetDefaultAudioEndpoint",
                 IMMDeviceEnumerator_GetDefaultAudioEndpoint(enumerator, eRender, eMultimedia,
                                                             &device))) {
        goto cleanup;
    }

    for (int i = 0; i < STREAM_COUNT; ++i) {
        if (!open_stream(device, &streams[i]) || !prime_and_start(&streams[i]))
            goto cleanup;
    }
    for (int i = 0; i < STREAM_COUNT; ++i) {
        if (!wait_for_empty(&streams[i])) goto cleanup;
    }

    status = 0;

cleanup:
    for (int i = 0; i < STREAM_COUNT; ++i) close_stream(&streams[i]);
    if (device) IMMDevice_Release(device);
    if (enumerator) IMMDeviceEnumerator_Release(enumerator);
    CoUninitialize();
    if (!status) puts("PASS: WASAPI follow-default render and teardown probe");
    return status;
}
PROBE

run_probe() {
    WINEDEBUG=-all WINEMSYNC=1 \
        WINEDLLOVERRIDES='mscoree,mshtml=;winedbg.exe=d;winemenubuilder.exe=d' \
        "$wine" "$tmp/probe.exe"
}

echo "Testing default MACBOX_AUDIO_FOLLOW_DEFAULT (enabled)..."
run_probe

echo "Testing MACBOX_AUDIO_FOLLOW_DEFAULT=0 (pinned)..."
MACBOX_AUDIO_FOLLOW_DEFAULT=0 run_probe
