# Configuration reference: diagnostics

Variables for logging, profiling, capturing and debugging. The everyday settings and the launcher flags are in [configuration.md](configuration.md); switches that change how the runtime works are in [configuration-experimental.md](configuration-experimental.md). How a value reaches the runtime, and what `run.sh` sets on its own, is explained at the top of [configuration.md](configuration.md).

Several of these exist only in a build with the `diagnostics` Cargo feature (`./macbox.sh --diagnostics` or `MACBOX_DIAGNOSTICS=1`); each entry's notes say so.

Sections:

- [Build](#build) (1)
- [Logging](#logging) (16)
- [Profiling and statistics](#profiling-and-statistics) (22)
- [Capture and dumps](#capture-and-dumps) (18)
- [Crash handling and debugging aids](#crash-handling-and-debugging-aids) (15)
- [Audio](#audio) (2)
- [Descriptors](#descriptors) (1)
- [Display](#display) (1)
- [Input](#input) (3)
- [Memory](#memory) (2)
- [Shader cache](#shader-cache) (2)
- [Shaders](#shaders) (4)
- [Storage](#storage) (2)

## Build

### `MACBOX_DIAGNOSTICS`

Makes run.sh and replay.sh build gdk-run with the `diagnostics` Cargo feature. That build can log debug and trace messages and contains the debugging aids (scheduled stack dumps, watched values, memory saved on a crash, and others) that a plain build leaves out.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off: gdk-run is built without the `diagnostics` Cargo feature.
- **Launcher flag:** `--diagnostics`
- **Notes:** Read only by the shell scripts, at build time; the program itself checks the compiled-in feature, not this variable. Without it, a release build logs info and above whatever MACBOX_LOG asks for.
- **Read in:** `tools/macos/run.sh`, `tools/macos/replay.sh`

## Logging

### `MACBOX_COPY_BACK_RACE_COUNT`

Counts, and reports on the per-frame log line, how often the title writes to a page of its memory in the short window while the runtime is copying GPU results back into that page (writes that were overwritten, left stale, or lost). Nothing written changes.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** A count only. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/copy_back_race.rs`

### `MACBOX_DEPTH_TOUCH_LOG`

Logs calls from the title that the runtime does not implement and that can affect depth targets (discarding a depth resource, one unidentified command-list method, and the pixel-shader depth-order setting), once per presented frame per call and resource. Nothing else changes.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off.
- **Notes:** At most 64 lines per call kind and frame; a frame with more logs one line saying so.
- **Read in:** `crates/gdk-gpu/src/depth_touch.rs`

### `MACBOX_DRAIN_BEFORE_LOG`

Logs, each summary window, how many indirect compute dispatches each shader program made (by shader hash), with a separate list of those using a count buffer, so candidate programs for MACBOX_DRAIN_BEFORE can be identified. Nothing else changes.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off.
- **Notes:** tools/macos/test-wine.sh unsets it before running tests.
- **Read in:** `crates/gdk-gpu/src/drain_before.rs`

### `MACBOX_FLICKER_WATCH`

Adds log lines to help trace objects that go black for a single frame: after each submission it reports descriptor slots that shaders read while they were still empty (and why), and command lists that ran past the per-list budget for indirect draws. Nothing changes in what is drawn.

- **Values:** `1` (trimmed) turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The lines carry the presented frame number so they can be matched to a screen recording.
- **Read in:** `crates/gdk-gpu/src/flicker.rs`

### `MACBOX_LOG`

Selects which log messages are printed to standard error, overall or per component.

- **Values:** A log filter in the tracing library's syntax: a level (off, error, warn, info, debug, trace) and/or comma-separated `target=level` pairs, e.g. `gdk_loader=trace,info`
- **When unset:** The value of RUST_LOG is used if set, else level `info`. A value that does not parse as a filter also gives `info`.
- **Launcher flag:** `--log <level>`
- **Notes:** Debug and trace messages exist only in builds with the `diagnostics` Cargo feature; a plain release build is capped at info whatever the filter asks for.
- **Read in:** `crates/gdk-core/src/logging.rs`

### `MACBOX_MASK_COUNT`

Tracks the per-draw sample mask the title sets on its command lists (a call the runtime otherwise ignores) and, with each periodic frame log line, reports how often it is set, with which values, and how many draws run under non-full masks, including the pipelines with the most such draws. Rendering is unchanged.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Log only. Read once.
- **Read in:** `crates/gdk-gpu/src/mask_count.rs`

### `MACBOX_MESH_SIZE_LOG`

Mesh pipelines are created one at a time and each one's vertex output layout is logged just before it is created, so that a size message from the macOS Direct3D translation layer can be matched to the mesh shader that caused it.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Serialises mesh pipeline creation while on, which slows pipeline compilation. Read each time a mesh pipeline is created (not cached).
- **Read in:** `crates/gdk-gpu/src/pipeline/host.rs`

### `MACBOX_METAL_MESH_ACTIVITY`

After each submission that contains GPU-driven mesh draws, logs a mesh activity line: how many draw records there were, how many were not empty and how many thread groups they ran in total.

- **Values:** An integer greater than 0 turns it on (parsed with atoi)
- **When unset:** Off.
- **Notes:** While it is on, the scratch buffer of such a submission is not taken from or returned to the pool (the diagnostic keeps it until the GPU has finished).
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_PIPELINE_LOG`

Writes one tab-separated line per title pipeline when it is created, when it is first used for a draw or dispatch, and when its host pipeline is compiled or loaded from the cache, so that what a run creates can be compared with what a pre-build pass produced.

- **Values:** A file path outside the repository (the file is created or truncated)
- **When unset:** Nothing is written
- **Notes:** Only compiled into builds with the `diagnostics` Cargo feature; no effect in a normal build. A path inside the repository is refused with a warning. Each distinct line is written once. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/make.rs`

### `MACBOX_READ_WATCH`

No effect in this checkout: no Rust, C or shell code reads the variable. The launcher flag only exports it.

- **Values:** The launcher exports `1` (--read-watch) or `0` (--no-read-watch)
- **When unset:** Not exported when neither launcher flag is given
- **Launcher flag:** `--read-watch / --no-read-watch`
- **Notes:** Searched the whole checkout: the only occurrences are the export in macbox.sh, a README table row describing it as CPU read-watch diagnostics for texture copy-back, and a comment in crates/gdk-gpu/src/texback.rs saying a case was found with it. Not established from the code: whether a reader exists on another branch; here it is a dead switch.

### `MACBOX_RENDER_SIZE_LOG`

Counts every draw by its viewport size and render-target size and logs one line every 5 seconds showing the size the scene was drawn at per frame and the upscaler's input and output, to see whether a title's dynamic resolution is changing. Nothing else changes.

- **Values:** Any value other than `0` turns it on (documented as `1`; an empty value also counts as on)
- **When unset:** Off (a draw costs one cached check)
- **Notes:** Log only. An upscaler pass is recognised by a shader program name containing `Upscale`.
- **Read in:** `crates/gdk-gpu/src/render_size.rs`

### `MACBOX_SYNC_CENSUS`

Counts which cache flushes, synchronisation requests and submission flags the title asks the graphics layer for, and logs the counts every 10 seconds. Nothing acts on them.

- **Values:** `1` turns it on; anything else is off
- **When unset:** Off
- **Notes:** Measurement only; the module comment says it exists to decide whether a later change could copy GPU writes back only when the title asks.
- **Read in:** `crates/gdk-gpu/src/sync_census.rs`

### `MACBOX_TRACE_READS`

In frames listed for capture, every resource view read by a pipeline that uses one of the listed shaders is logged, one line each; buffers are shown with their first bytes as hex and texture values are logged once the submission has run.

- **Values:** Comma-separated shader hashes (each entry trimmed, empty entries dropped)
- **When unset:** Empty list, nothing is logged
- **Notes:** Only compiled into builds with the `diagnostics` Cargo feature (the reader is behind #[cfg(feature = "diagnostics")]); has no effect in a normal build. Only acts in capture-listed frames; the doc comment ties the texture part to MACBOX_DUMP_TARGETS. Read once.
- **Read in:** `crates/gdk-gpu/src/host.rs`

### `MACBOX_TRACE_SHADERS`

Each recorded GPU command that runs one of the listed shaders is logged together with what it binds: all of them in capture-listed frames, and the first 500 elsewhere.

- **Values:** Comma-separated shader hashes (each entry trimmed, empty entries dropped)
- **When unset:** Empty list, nothing is logged
- **Notes:** Only compiled into builds with the `diagnostics` Cargo feature; has no effect in a normal build. Matching is a substring test of each hash against the command description. Read once.
- **Read in:** `crates/gdk-gpu/src/host.rs`

### `MACBOX_WAIT_PROBE`

Counts how the runtime's waits for the host GPU end (finished at once, woken by the event, or timed out after a 2 ms sleep) and how long they slept, and adds that to the per-frame log line. Nothing acts on it.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** Measurement only; the module comment says it shows whether waking sooner is worth trying.
- **Read in:** `crates/gdk-gpu/src/wait_probe.rs`

### `MACBOX_WHOLE_CHANGED`

For title memory that is copied whole at every refresh because it is not write-tracked, measures how much of it actually changed since the last copy (in 4 KiB and 64 KiB blocks) and adds that to the per-frame log line. Nothing acts on it.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** Measurement only, but not free: the module comment says each such copy reads the title's bytes twice while it is on.
- **Read in:** `crates/gdk-gpu/src/whole_changed.rs`

## Profiling and statistics

### `MACBOX_COPIES_IN_VIDEO_MEMORY`

A measurement aid: places the host's copies of title memory in CPU-mappable video memory (a GPU upload heap) to see how much GPU time is spent by shaders reading those copies across the bus.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off.
- **Notes:** Only compiled into builds with the `diagnostics` feature, and only takes effect if the host GPU reports GPU upload heap support. The comment warns CPU reads of the copies become slow, so it is for that measurement only.
- **Read in:** `crates/gdk-gpu/src/host.rs`

### `MACBOX_COPY_MODE`

For timing experiments only: `plain` makes copies of title memory without the mapped-page guard, and `none` skips those copies altogether.

- **Values:** `plain` | `none` (exact match); anything else is the normal guarded copy
- **When unset:** Normal guarded copies.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature. The module comment says both forms are for timing only; `none` leaves data uncopied.
- **Read in:** `crates/gdk-gpu/src/copystat.rs`

### `MACBOX_GPU_TIMING`

Runs each command list of a submission on its own and times it with GPU timestamps, logging GPU time per kind of command and pipeline, and slow lists with their commands.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off.
- **Notes:** Only compiled into builds with the `diagnostics` feature. It changes how work is submitted (lists run one by one and are not left unwaited), so frame times differ from a normal run. An ignored hardware test asserts it is unset.
- **Read in:** `crates/gdk-gpu/src/host.rs`, `crates/gdk-gpu/src/draw/tests/r16_volume_fixture.rs`

### `MACBOX_HOT_PAGES`

Adds per-frame log counts estimating what would be saved and what would be added if memory pages the title rewrites between every check were left without write protection. Nothing about how the runtime behaves changes.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Counting only. The module documents a known flaw: the estimate of added copying is far too low compared with what the acting switch (MACBOX_HOT_OPEN) measured. Read once.
- **Read in:** `crates/gdk-gpu/src/hot_pages.rs`

### `MACBOX_MEMORY_KINDS`

Adds log lines, with the periodic frame line, that break down the runtime's memory-tracking work (write faults, pages protected, bytes refreshed before submissions, bytes copied back after them) by the kind of memory the title asked for when allocating. Behaviour is unchanged.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Counting only. Read once.
- **Read in:** `crates/gdk-gpu/src/memory_kinds.rs`

### `MACBOX_METAL_FRAME_TRACE`

Logs one line per presented frame with the frame time and the CPU time spent recording command lists, waiting for pipelines and submitting, plus pipeline cache hit and miss totals.

- **Values:** 1 turns it on (exact match); anything else is off
- **When unset:** Off (tools/macos/profile-harness.sh sets 1 unless already set)
- **Notes:** Independent of MACBOX_METAL_STATS. The lines are written at info log level.
- **Read in:** `crates/gdk-gpu/src/metal/frame_trace.rs`

### `MACBOX_METAL_SAMPLE_ONCE`

With the bridge's GPU timing profiler on (MACBOX_METAL_STATS at level 2 or above), the profiler turns itself off after logging the first complete timing report that covers at least 15 frames and at least 35 ms of command-buffer time per frame.

- **Values:** Any non-empty value other than 0 turns it on
- **When unset:** Off (profiling stays continuous).
- **Notes:** The bridge logs a line when the window was captured and profiling stops. docs/macos.md states it does not change rendering or other diagnostics.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_STATS`

Turns on the Metal profiler: periodic log lines break down CPU time, memory, texture and upload activity, and from level 2 the GPU time of individual passes.

- **Values:** An integer level: 0 off, 1 per-frame counters and CPU/memory breakdown lines, 2 also hardware GPU pass timings and a profiler id logged for each compute pipeline, 3 also longer hot-pipeline lists and per-pipeline compute timing
- **When unset:** Off (0)
- **Launcher flag:** `--stats <0|1|2|3>`
- **Notes:** Profiling adds overhead; at level 3 compute work is split per pipeline so each can be timed. The Rust side treats any value other than the exact string 0 as on (including an empty value), while the native bridge converts the value to a number, so a non-numeric value enables only the Rust-side lines. The bridge switches its profiler off again after one capture when MACBOX_METAL_SAMPLE_ONCE is set.
- **Read in:** `crates/gdk-gpu/src/metal/mod.rs`, `tools/macos/metal-bridge.sh`, `crates/gdk-gpu/src/pipeline/metal.rs`

### `MACBOX_METAL_SYNC`

Diagnostic mode in which every batch of GPU work submitted waits until the GPU has finished it, so the GPU never runs behind the title.

- **Values:** Any value except 0 turns it on (an empty value also counts as on)
- **When unset:** Off
- **Notes:** Described in the code as a diagnostic that is off by default.
- **Read in:** `crates/gdk-gpu/src/metal/queue.rs`

### `MACBOX_PHYSICAL_RUNS`

Adds a per-frame log count of how much of the memory the runtime refreshes lies in contiguous runs of pages of one physical memory section, to estimate what a zero-copy mapping of such sections could save. Behaviour is unchanged.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Counting only. Read once.
- **Read in:** `crates/gdk-gpu/src/physical_runs.rs`

### `MACBOX_PROFILE`

Starts a sampling profiler inside the runtime process that periodically suspends each thread, records where it is executing (instruction pointer and a few return addresses) and writes a text report to the named file, periodically and at exit. The launcher prints a `profile` line describing the settings.

- **Values:** A file path as the runtime process names files (a Windows path such as Z:\tmp\p.txt); the value is trimmed; empty or `0` means off
- **When unset:** Off; nothing of the sampler runs and nothing else changes
- **Notes:** Windows build only (prints `not started: Windows only` elsewhere). The module comment warns that under Wine on Rosetta a suspension that coincides with a thread taking an exception (for example the guard faults of MACBOX_FAULT_TRACKING=1) can end that thread; the sampler avoids threads that recently took an exception (MACBOX_PROFILE_QUIET_MS, MACBOX_PROFILE_RISK), and if a thread is lost it stops and says so in the report. All other MACBOX_PROFILE_* names are read only when this one names a file.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_AFTER`

Delays the profiler's first sampling round by this many seconds from the start.

- **Values:** A number of seconds (parsed as a float after trimming), clamped to 0..1000000; a value that is not a finite number is ignored
- **When unset:** 0 (sampling starts at once)
- **Notes:** Only read when MACBOX_PROFILE names a file.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_DEPTH`

Sets how many addresses the profiler keeps per sample: the instruction pointer plus return addresses.

- **Values:** A number, clamped to 1..32 and truncated to an integer; a value that is not a finite number is ignored
- **When unset:** 8
- **Notes:** Only read when MACBOX_PROFILE names a file. 32 is the hard maximum (MAX_DEPTH).
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_FOR`

Limits how long the profiler samples, in seconds, after it starts.

- **Values:** A number of seconds (float), clamped to 0..1000000; 0 means until the process ends; a value that is not a finite number is ignored
- **When unset:** 0 (sample until the process ends)
- **Notes:** Only read when MACBOX_PROFILE names a file.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_IDLE`

A thread the profiler found waiting in its last four samples is looked at only every this many rounds instead of every round; each sample then stands for the time since that thread's previous one.

- **Values:** A number, clamped to 1..1000 and truncated to an integer; a value that is not a finite number is ignored
- **When unset:** 16
- **Notes:** Only read when MACBOX_PROFILE names a file. 1 means waiting threads are sampled every round.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_MS`

Sets the time between the profiler's sampling rounds; each round looks at every watched thread.

- **Values:** A number of milliseconds (float), clamped to 0.1..1000; a value that is not a finite number (for example `inf`) is ignored
- **When unset:** 1
- **Notes:** Only read when MACBOX_PROFILE names a file.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_QUIET_MS`

A thread that took an exception (a fault or trap) within this many milliseconds is not suspended by the profiler; its time is reported as not looked at.

- **Values:** A number of milliseconds (float), clamped to 0..10000; a value that is not a finite number is ignored
- **When unset:** 20
- **Notes:** Only read when MACBOX_PROFILE names a file. Exists because under Wine on Rosetta suspending a thread that is taking an exception ends that thread (module comment).
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_RISK`

The expected number of threads lost per minute that the profiler may risk for each thread that keeps starting exceptions; looks at such a thread are spaced out to stay under it. The report states what was risked.

- **Values:** A number (float), clamped to 0..100; a value that is not a finite number is ignored
- **When unset:** 0.02
- **Notes:** Only read when MACBOX_PROFILE names a file. Relevant under Wine on Rosetta, where a look that coincides with the start of an exception ends the thread.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_SAMPLE`

Makes tools/macos/profile-harness.sh run the macOS `sample` tool on the gdk-run process for 3 seconds twice during a run (once after about 50 s and once after about 100 s) and save the results as sample-1.txt and sample-2.txt in the output folder.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off: the profiling harness takes no call-stack samples.
- **Notes:** The commit that added the switch says the sampling froze benchmark runs for 30 to 40 seconds, which is why it is opt-in (from the commit subject, not a code comment).
- **Read in:** `tools/macos/profile-harness.sh`

### `MACBOX_PROFILE_STACK_KB`

Sets how much of each sampled thread's stack the profiler copies per sample; the copy is what it walks afterwards to find return addresses.

- **Values:** A number of KiB, clamped to 0..256 and truncated to an integer; a value that is not a finite number is ignored
- **When unset:** 16
- **Notes:** Only read when MACBOX_PROFILE names a file.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_THREADS`

Restricts which threads the profiler samples.

- **Values:** A comma list of words (any case), any of which selects a thread: `title` (threads started in the title's images), `runtime` (started in gdk-run.exe), `system` (started elsewhere), `unnamed` (threads without a name), a number (that thread id), any other word (threads whose name contains it); empty or `all` means every thread
- **When unset:** Every thread of the process
- **Notes:** Only read when MACBOX_PROFILE names a file. If `all` appears anywhere in the list the whole filter is dropped.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

### `MACBOX_PROFILE_WRITE`

Sets how often the profiler rewrites its report file while running (it is also written at exit). The report goes through a temporary file, so a killed run keeps the last report.

- **Values:** A number of seconds (float), clamped to 1..3600; a value that is not a finite number is ignored
- **When unset:** 10
- **Notes:** Only read when MACBOX_PROFILE names a file. `0` is clamped to 1.
- **Read in:** `crates/gdk-gpu/src/profile.rs`

## Capture and dumps

### `MACBOX_AUDIO_CAPTURE`

Records what the title plays to a WAV file (48 kHz, stereo, 16-bit) using process loopback, so only this process tree is recorded and not the rest of the host's audio. Silent stretches are written as silence so the file keeps real time.

- **Values:** A file path (a .wav file to write); any set value turns it on
- **When unset:** No recording.
- **Notes:** Only compiled into builds with the `diagnostics` Cargo feature (run.sh builds it with MACBOX_DIAGNOSTICS=1). The recorder runs in a child copy of the executable, because an audio client inside the title's process would change the title's timer behaviour.
- **Read in:** `crates/gdk-hle/src/modules/audio/capture.rs`

### `MACBOX_CAPTURE`

Saves presented frames as half-size PNG files `frame-<n>.png` in the given folder: every frame whose number is a power of two, plus frames listed in MACBOX_CAPTURE_FRAMES and MACBOX_CAPTURE_WORLD.

- **Values:** A folder path (must be outside the repository)
- **When unset:** No frames are saved.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature. A path inside the repository is refused with a warning. Required by MACBOX_DUMP_TARGETS.
- **Read in:** `crates/gdk-gpu/src/capture.rs`

### `MACBOX_CAPTURE_FRAMES`

Lists extra presented-frame numbers to save as PNG (in addition to the power-of-two frames) and whose draws are traced at debug log level. These are also the frames for which render-target dumps and memory peeks run.

- **Values:** Comma-separated unsigned frame numbers (entries that do not parse are ignored)
- **When unset:** Empty list.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature. Saving needs MACBOX_CAPTURE to name a folder.
- **Read in:** `crates/gdk-gpu/src/capture.rs`

### `MACBOX_CAPTURE_WORLD`

Like MACBOX_CAPTURE_FRAMES, but the numbers are counted from the first presented frame that ran at least 500 draws, so the chosen frames do not depend on how long loading took. A log line reports that first frame.

- **Values:** Comma-separated unsigned frame offsets (entries that do not parse are ignored)
- **When unset:** Empty list.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature. The reference frame is only noted when this list is not empty.
- **Read in:** `crates/gdk-gpu/src/capture.rs`

### `MACBOX_DUMP_TARGETS`

For the frames listed in MACBOX_CAPTURE_FRAMES, saves every texture the frame renders to or writes as a PNG in the capture folder, named with the frame, order of first use, size, format and the pipeline that first wrote it.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature, and only on when MACBOX_CAPTURE names a folder. Formats are normalised to show structure (floats scaled by their largest value, depth by its range).
- **Read in:** `crates/gdk-gpu/src/capture.rs`

### `MACBOX_DUMP_WRITERS`

With target dumping on, also dumps in any frame the textures written by a pipeline whose name contains one of the given shader hashes, the first frame it runs; for buffers such a pipeline writes, logs how many words changed.

- **Values:** Comma-separated shader hash strings (matched as substrings of the writing pipeline's name; empty entries ignored)
- **When unset:** Empty list.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature and only consulted when MACBOX_DUMP_TARGETS is on (which needs MACBOX_CAPTURE).
- **Read in:** `crates/gdk-gpu/src/capture.rs`

### `MACBOX_RECORD`

Turns on the frame recorder: the graphics calls of one frame (or several) are written to `<folder>/capture-<n>` for later replay, and the title's shader containers are kept in `<folder>/containers`. Which frame is captured is chosen with MACBOX_RECORD_AT or by creating a file named `go` in the folder.

- **Values:** A folder path as the runtime process sees it (for example a Z:\... path under Wine); an empty value means off
- **When unset:** Off; nothing is hooked
- **Notes:** The folder must be outside any source tree (the code refuses otherwise; a capture holds the title's data). The recorder is started when the D3D12 host device is made (host.rs); Not established from the code: whether anything is captured when the native Metal backend (MACBOX_GPU=metal) is used, since that path was not traced. By default every list is written down from the start of the run, which costs work all the time (see MACBOX_RECORD_ALWAYS).
- **Read in:** `crates/gdk-gpu/src/replay/record.rs`

### `MACBOX_RECORD_ALWAYS`

With `0`, the frame recorder writes lists down only from a few frames (8) before the frame asked for instead of from the start, which saves work in a long session; a list the title recorded earlier and submits in the captured frame is then missing from the capture.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On: command lists are recorded from the start of the run
- **Notes:** Only read when MACBOX_RECORD is set. The code comment says recording from the start is the default because a capture that lacks a list costs another run of the title.
- **Read in:** `crates/gdk-gpu/src/replay/record.rs`

### `MACBOX_RECORD_AT`

Chooses which frame the frame recorder captures.

- **Values:** `f<n>` (the frame of present number n), `w<n>` (n presents after the first frame that ran 500 or more draws), a plain number of seconds (float) after the host device was made; anything else, including empty, waits for the trigger file
- **When unset:** No automatic capture; the recorder waits for a file named `go` to appear in the MACBOX_RECORD folder
- **Notes:** Only read when MACBOX_RECORD is set. The frame actually captured can be up to four frames later than asked, until one whose predecessor's lists were all recorded. docs/replay.md says the `go` file is looked for every 16 presents whatever else is set.
- **Read in:** `crates/gdk-gpu/src/replay/record.rs`

### `MACBOX_RECORD_FRAMES`

Sets how many frames the frame recorder captures.

- **Values:** An unsigned integer (trimmed); a value that does not parse, or 0, counts as 1
- **When unset:** 1
- **Notes:** Only read when MACBOX_RECORD is set.
- **Read in:** `crates/gdk-gpu/src/replay/record.rs`

### `MACBOX_REFUSED_DUMP`

The original bytes of every shader that fails to translate are written to `<dir>/<hash>.dxbc`, so the translation can be reproduced offline with the project's translate command.

- **Values:** A directory path (as the runtime process sees it), outside the repository
- **When unset:** Nothing is written
- **Notes:** The files are title data: if the directory is inside the repository or cannot be created, the dump is silently disabled. Shaders whose translation came from the cache path are handled by the same call. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`

### `MACBOX_REFUSED_DUMP_ALL`

With MACBOX_REFUSED_DUMP set, the bytes of every shader are written to the dump directory, not only those that fail to translate.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off (only shaders that fail to translate are dumped)
- **Notes:** Does nothing without a valid MACBOX_REFUSED_DUMP directory. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`

### `MACBOX_SHADER_DUMP_DIR`

On the native Metal backend, each translated compute shader is written once to the directory as `<hash>.dxil`, plus `<hash>.metal` when Metal source was produced, in the same format MACBOX_SHADER_OVERRIDE_DIR reads back, so a single shader can be edited and tested.

- **Values:** A directory path (created if missing); empty is treated as unset
- **When unset:** Nothing is written
- **Notes:** Existing files are never overwritten. If the directory cannot be created a warning is logged and nothing is written. The doc comment says the directory must be outside the repository; this reader does not enforce that. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/metal.rs`

### `MACBOX_SNAP`

An alternative name for MACBOX_SNAP_DIR, used only when MACBOX_SNAP_DIR is unset or empty: it enables the single-frame snapshot dumper and names its output directory.

- **Values:** A directory path (under Wine a Z:\... path); empty means unset
- **When unset:** The frame snapshot dumper is off (unless MACBOX_SNAP_DIR is set)
- **Notes:** See MACBOX_SNAP_DIR. The name also appears as a prefix in the dumper's log messages.
- **Read in:** `crates/gdk-gpu/src/snap.rs`

### `MACBOX_SNAP_DIR`

Enables the on-demand frame snapshot dumper. While enabled, creating a file named `go` in the directory makes the runtime capture the next full frame into a sub-folder (images, binary dumps and a summary text) and then write a file named `done`.

- **Values:** A directory path (under Wine a Z:\... path); empty means unset
- **When unset:** Off, with no overhead
- **Notes:** The code warns if the path starts with `/` under Wine, because the runtime would then not see `<dir>/go`. Works with both the native Metal and the D3D12 backend according to the module comment. MACBOX_SNAP is accepted as a fall-back name.
- **Read in:** `crates/gdk-gpu/src/snap.rs`

### `MACBOX_SNAP_PIPES`

Selects the shader passes whose outputs (the textures and buffers they write and their first render target) are dumped by the frame snapshot dumper.

- **Values:** A comma list of tokens: a hex string (optionally prefixed 0x) is matched as a shader hash prefix; any other token is matched as a case-insensitive substring of a shader stage name; empty tokens are skipped
- **When unset:** No shader passes are singled out
- **Notes:** Only read when the snapshot dumper is enabled (MACBOX_SNAP_DIR or MACBOX_SNAP). A token made only of hex digits is always treated as a hash prefix, never as a name.
- **Read in:** `crates/gdk-gpu/src/snap.rs`

### `MACBOX_SNAP_SHADOWS`

Controls whether the frame snapshot dumper includes depth-only shadow maps in a snapshot.

- **Values:** `0`, `false`, `off` or `no` (case-insensitive, trimmed) turn it off; anything else, or unset, leaves it on
- **When unset:** On
- **Notes:** Only read when the snapshot dumper is enabled (MACBOX_SNAP_DIR or MACBOX_SNAP).
- **Read in:** `crates/gdk-gpu/src/snap.rs`

### `MACBOX_SNAP_TRACE`

Adds optional trace sections to the frame snapshot dumper's output.

- **Values:** A comma list (case-insensitive) of `shadow`/`shadows`, `rg11`/`reflect`/`reflections`, `used`, or `all`/`1` for all three; unknown words are ignored
- **When unset:** No trace sections
- **Notes:** Only read when the snapshot dumper is enabled (MACBOX_SNAP_DIR or MACBOX_SNAP). Not established from the code: what each trace section contains; only the parsing of the tags was read.
- **Read in:** `crates/gdk-gpu/src/snap.rs`

## Crash handling and debugging aids

### `MACBOX_CRASH_BREAKPOINTS`

Also appends every first-chance breakpoint exception (a title's `int3` assert seen before any handler deals with it) to the crash log file, with its stack and the title's last debug output.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off: breakpoint exceptions that some handler may still take are only printed, not written to the crash log.
- **Notes:** Only works in builds made with the `diagnostics` Cargo feature (MACBOX_DIAGNOSTICS=1 / macbox.sh --diagnostics); a plain build ignores it. The crash log is `crashes.log` in the title's folder under the data directory.
- **Read in:** `crates/gdk-loader/src/crash.rs`

### `MACBOX_CRASH_SAVE`

On a reported crash, writes each named range of the title's executable image (offset from its load address, length) to `crash-<rva>.bin` in the cache directory, so engine data can be inspected afterwards.

- **Values:** Comma-separated `<rva>:<len>` pairs in hex (`0x` prefix optional); pairs that do not parse or reach past the end of the executable image are dropped
- **When unset:** Nothing extra is saved on a crash.
- **Notes:** Only read in builds made with the `diagnostics` Cargo feature, and only when the title is executed. The ranges must be readable title memory.
- **Read in:** `apps/gdk-run/src/run.rs`

### `MACBOX_D3D12_DEBUG`

Enables the Direct3D 12 debug layer on the host device and collects its messages, so that a host GPU failure report can name the offending command.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off.
- **Notes:** Only honoured in builds with the `diagnostics` feature. If the debug layer is not available a warning is logged. Prerequisite for MACBOX_D3D12_GBV.
- **Read in:** `crates/gdk-gpu/src/host.rs`

### `MACBOX_D3D12_DRED`

Turns on Direct3D 12 device-removed extended data (automatic breadcrumbs and page-fault reporting), so that when the GPU device is lost the report can include the command that faulted, the faulting address and the allocations involved.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off.
- **Notes:** Only honoured in builds with the `diagnostics` feature. With it on, commands are also noted so MACBOX_GPU_TIMING can log slow lists with their commands.
- **Read in:** `crates/gdk-gpu/src/host.rs`

### `MACBOX_D3D12_GBV`

Enables Direct3D 12 GPU-based validation, so out-of-range descriptor heap indices and similar errors become debug-layer messages naming the command instead of page faults.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off.
- **Notes:** Only checked when the debug layer is on, i.e. a `diagnostics` build with MACBOX_D3D12_DEBUG set. Resource state tracking in the validation is disabled.
- **Read in:** `crates/gdk-gpu/src/host.rs`

### `MACBOX_D3D12_WARP`

Creates the host D3D12 device on the software adapter (WARP), so a shader's wild memory access becomes an access violation in this process (a crash report with address and instruction) instead of a GPU fault and driver reset.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off: the host D3D12 device is created on the default (hardware) adapter.
- **Notes:** Only honoured in builds with the `diagnostics` feature; ignored otherwise. Also disables zero-copy buffer aliasing (MACBOX_ALIAS_BUFFERS) and its start-up probe.
- **Read in:** `crates/gdk-gpu/src/host.rs`, `crates/gdk-gpu/src/alias.rs`

### `MACBOX_METAL_ERROR_INFO`

1 asks Metal to record which encoder of a command buffer failed, labels each encoder, adds debug markers, and logs that information when the GPU reports an error. 2 additionally splits compute work into one encoder per pipeline, so a fault names the single pipeline or helper that caused it.

- **Values:** An integer (parsed with atoi; negative counts as 0): 0, 1, or 2 and above
- **When unset:** 0 (no overhead).
- **Notes:** The bridge warns at start that level 2 and above can significantly reduce performance and should be disabled for benchmarks.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_PEEK`

Logs the bytes at the given title memory addresses, as 32-bit words and floats, after each submission of a frame listed for capture.

- **Values:** `<address>[:<bytes>],...` with hexadecimal addresses (optional `0x`), bytes a decimal count defaulting to 16; at most 256 bytes per entry are read
- **When unset:** Empty list: nothing is logged.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature. Entries that do not parse or addresses that cannot be read are skipped silently.
- **Read in:** `crates/gdk-gpu/src/capture.rs`

### `MACBOX_POKE`

A background thread writes the given byte at each given offset in the title's executable image twice a second. The code comment gives the use: keeping a title's watchdog flag set so it runs on through very slow frames instead of ending itself.

- **Values:** Comma-separated `<rva>:<byte>` pairs in hex (`0x` optional); pairs that do not parse, whose byte is above ff, or whose offset is outside the executable image are dropped
- **When unset:** Nothing is written.
- **Notes:** Only read in builds made with the `diagnostics` Cargo feature, when the title is executed. The comment states the address must be writable title data.
- **Read in:** `apps/gdk-run/src/run.rs`

### `MACBOX_QUEUE_OBSERVER`

Starts a thread that checks once a second whether the frame counter moved. From frame 300 on, when it has not moved for 4, 8 and 12 seconds, it logs a snapshot of the Metal submission and completion workers (`macbox queue observer frame unchanged ...`: what each worker is doing, queued jobs, pending presents, which locks are held and the submission sequence numbers), and when frames move again after such a stall it logs `macbox queue observer frame advanced`.

- **Values:** Exactly `1` turns it on; anything else is off
- **When unset:** Off.
- **Notes:** Metal backend. The observer never waits for a lock or sends GPU work; a value it could not read without waiting is printed as `None`. Read once, when the Metal queue workers start.
- **Read in:** `crates/gdk-gpu/src/metal/queue.rs`

### `MACBOX_SKIP_TITLE_INT3`

When the title hits a breakpoint instruction at one of the listed offsets, the runtime steps over it and lets the title continue, the way a debugger would, so one can see how far start-up gets past a known assert. Each time is logged as a warning.

- **Values:** Comma-separated offsets into the title image in hex (`0x` optional); entries that do not parse are left out
- **When unset:** Every assert (`int3` breakpoint) of the title stops the run as usual.
- **Notes:** Only compiled into builds with the `diagnostics` Cargo feature. Asserts at other offsets still stop the run. MACBOX_STEP_OVER does a similar thing in all builds.
- **Read in:** `crates/gdk-loader/src/crash.rs`

### `MACBOX_STACKS`

At each listed time after start-up, prints the call stack of every thread in the process as `module+offset` lines, to find out what a title is waiting on.

- **Values:** Comma-separated times in seconds (decimals allowed); negative times mean now, entries that do not parse or are not finite are left out
- **When unset:** No stack dumps are scheduled.
- **Notes:** Only read in builds made with the `diagnostics` Cargo feature, when the title is executed. With MACBOX_STACKS_FILE the dumps go to a file instead.
- **Read in:** `crates/gdk-loader/src/stacks.rs`

### `MACBOX_STACKS_FILE`

Sends the stack dumps scheduled by MACBOX_STACKS to this file in a raw form: a table of loaded modules is written at start, and each dump lists raw addresses, written without taking locks another thread might hold.

- **Values:** A file path (the file is created or overwritten)
- **When unset:** The scheduled stack dumps are printed to the console.
- **Notes:** Only read when MACBOX_STACKS is set, in `diagnostics` builds. The code comment gives the reason: in a freeze the normal dump never printed, as if a stuck thread held a lock it needed. If the file cannot be created, the dumps fall back to the console. Not in run.sh's list of path variables converted to Wine Z: paths.
- **Read in:** `crates/gdk-loader/src/stacks.rs`

### `MACBOX_STUB_DEVICE_QUERY`

Makes those three unimplemented device calls write a null result and report success instead of failing, to probe how the calling title behaves.

- **Values:** Any value turns it on, including empty and `0` (only presence is checked)
- **When unset:** Off: the three console-specific pipeline derivation/deserialisation device calls return a not-implemented error.
- **Notes:** Only compiled into builds with the `diagnostics` feature. The title receives a null object on success, which it may not expect.
- **Read in:** `crates/gdk-gpu/src/device.rs`

### `MACBOX_WATCH`

A background thread reads the 32-bit value at each listed offset every 5 ms and prints a line whenever it changes, for following an engine's state.

- **Values:** Comma-separated offsets into the title's executable image in hex (`0x` optional); entries that do not parse or lie outside the image are dropped
- **When unset:** Nothing is watched.
- **Notes:** Only read in builds made with the `diagnostics` Cargo feature, when the title is executed.
- **Read in:** `apps/gdk-run/src/run.rs`

## Audio

### `MACBOX_AUDIO_DIAG`

Logs an 'audio diag' line roughly every 2.5 seconds with audio timing: how often the title's mixer polls, the longest gap between polls, counts of gaps over 6 ms and 10 ms, mixer thread CPU use, and time spent in Opus decoding and DSP commands.

- **Values:** `1` turns it on (exact match); anything else is off
- **When unset:** Off.
- **Notes:** Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/apu.rs`

### `MACBOX_XMA_DUMP`

Saves the decoder state (`<n>-<index>.ctx`) and the first input buffer (`<n>-<index>.xma`) of the first 32 XMA audio voices the title enables into that folder, so the audio decoder can be tested on a title's streams outside the title.

- **Values:** A directory path; any set value turns it on
- **When unset:** Off: nothing is saved.
- **Notes:** Only compiled into builds with the `diagnostics` Cargo feature. The folder is created if missing; write errors are ignored.
- **Read in:** `crates/gdk-hle/src/modules/audio.rs`

## Descriptors

### `MACBOX_HEAP_REPORTS_COPIES`

With MACBOX_HEAP_REPORTS on, controls whether the title's memory-copy routines also report the descriptor slots they write. `0` stops them reporting, to see in the `check` form what those reports are needed for.

- **Values:** `0` (exact match) turns it off; any other value or unset leaves it on
- **When unset:** On.
- **Notes:** Has no effect when MACBOX_HEAP_REPORTS is off.
- **Read in:** `crates/gdk-gpu/src/descriptor/reports.rs`

## Display

### `MACBOX_PRESENT_TARGET`

Shows on screen, instead of the title's final image, a render target of the given size and format that the frame rendered to or wrote, to inspect an intermediate pass. Frames without a matching texture are presented as usual.

- **Values:** `<width>x<height>:<format>[:<n>]` where format is a DXGI format number and n (default 0) picks the n-th matching texture in first-use order
- **When unset:** The title's own image is shown.
- **Notes:** Only compiled into Windows builds with the `diagnostics` feature. A malformed value is ignored with a warning. Only single-sampled 2D textures in formats the window can show are used; otherwise a warning suggests MACBOX_DUMP_TARGETS. No overlay is blended over the shown target.
- **Read in:** `crates/gdk-gpu/src/capture.rs`

## Input

### `MACBOX_INPUT_WATCH`

Logs one 'input watch' line a second while a controller is off its rest position or a key is down: each such pad's sticks, triggers and buttons, how long its values and its packet number have been unchanged, the keys held, and the rumble the title set.

- **Values:** Any value other than empty, `0` or `off` (whitespace trimmed) turns it on
- **When unset:** Off.
- **Notes:** The module comment states it changes nothing about input handling.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

### `MACBOX_KEYS`

Presses keys automatically at given times after input starts, whether or not the title's window has focus, so an unattended run can get past the title's prompts. Each key is held for 0.2 seconds unless a hold time is given.

- **Values:** A list of `<seconds>:<key>[:<held seconds>]` entries separated by commas or new lines; a key is a letter, a digit, or `Enter`, `Esc`, `Tab`, `Back`, `Up`, `Down`, `Left`, `Right`
- **When unset:** No scripted keys.
- **Notes:** Entries that cannot be parsed are silently left out. Available in every build; in builds with the `diagnostics` Cargo feature the scripted keys are additionally applied to the first connected controller. tools/macos/play-bench.sh removes it from the environment and uses MACBOX_KEYS_FILE instead.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

### `MACBOX_KEYS_FILE`

Presses the keys written in that file, timed from when the file was first read or last changed, so a test driver can send keys to a running title without focusing its window. The file is checked every 100 ms.

- **Values:** A file path; the file holds entries in the MACBOX_KEYS format
- **When unset:** No key file.
- **Notes:** Its keys are added to those of MACBOX_KEYS. A missing or unreadable file gives no keys.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

## Memory

### `MACBOX_ALIAS_VERIFY_CHECKS`

Caps how many buffer bindings per presented frame the verify modes of MACBOX_ALIAS_PHYSICAL check against the title's memory; bindings beyond the budget are counted as skipped.

- **Values:** Any unsigned integer (checks per presented frame); anything that does not parse falls back to the default
- **When unset:** 20000
- **Notes:** Only relevant with MACBOX_ALIAS_PHYSICAL set to one of the `verify*` modes.
- **Read in:** `crates/gdk-gpu/src/alias_verify.rs`

### `MACBOX_PHYSICAL_MAP_STATS`

Logs every 5 seconds, while the title maps physical memory pages, how much of each physical-page section is mapped: bytes mapped now, the peak, bytes ever mapped, and how many 64 MiB and 256 MiB chunks of the section hold a mapped page.

- **Values:** `1` turns it on (whitespace trimmed); anything else is off
- **When unset:** Off in the runtime; tools/macos/profile-harness.sh sets it to 1 unless already set.
- **Notes:** Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/xmem/map_stats.rs`

## Shader cache

### `MACBOX_METAL_NO_CACHE`

Runs without the on-disk Metal pipeline cache: no cache folder is passed to the bridge, so converted shaders and compiled pipelines are neither loaded from disk nor saved.

- **Values:** Any value turns it on, including an empty one or 0 (only presence is checked)
- **When unset:** The cache folder from MACBOX_METAL_CACHE or MACBOX_CACHE_DIR is used
- **Notes:** Takes precedence over MACBOX_METAL_CACHE. Its value is part of the tag that decides whether a pre-built pipeline list is still valid.
- **Read in:** `crates/gdk-gpu/src/metal/mod.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_METAL_PREBUILT_IGNORE`

On the native Metal backend, the saved list of title pipelines that an earlier pre-build pass already compiled is treated as empty, so a pre-build no longer skips them and processes every pipeline again.

- **Values:** `1` (exact match) is on; anything else is off
- **When unset:** Off
- **Notes:** The list is also treated as empty when no Metal binary archive shards are loaded. Read once, when the list is first consulted.
- **Read in:** `crates/gdk-gpu/src/pipeline/library.rs`

## Shaders

### `MACBOX_DXIL`

Chooses the dxil.dll whose validator checks translated shaders in `gdk-run translate --validate` and in the shader tests.

- **Values:** A file path (dxil.dll, the DXIL validator library)
- **When unset:** The newest Windows SDK's bin/<version>/x64/dxil.dll under C:/Program Files (x86)/Windows Kits/10/bin, else whatever the DLL search path finds
- **Notes:** The validator is for tests and the offline batch only; translated shaders do not need it at run time. Its folder is also where a PC dxc.exe is looked for when MACBOX_PC_DXC is unset. One test validates only when the variable is set.
- **Read in:** `crates/gdk-shader/src/emit/validator.rs`, `crates/gdk-shader/src/emit/valu_tests.rs`

### `MACBOX_EMIT_DUMP`

`gdk-run translate` writes shaders that fail validation (up to three per distinct error) into the directory, and with `--list` every translated shader as a .dxil file. Several shader tests also write their compiled and translated shaders there.

- **Values:** A directory path
- **When unset:** Nothing is dumped
- **Notes:** `gdk-run translate` refuses to start if the directory is inside the repository, because dumped shaders are game-derived. The directory must already exist (files are written without creating it).
- **Read in:** `apps/gdk-run/src/translate.rs`, `crates/gdk-shader/src/emit/diff_tests.rs`

### `MACBOX_PAIRS`

For the `translate` subcommand: the translated shaders whose labels contain the given substrings are kept, and after the walk a GPU pipeline is built from each pair (a mesh pipeline when the first shader is a mesh shader). One line per pair reports `pipeline created`, the error, or `not emitted`.

- **Values:** Comma-separated `<vertex>+<pixel>` pairs, each side a substring of a shader's label; entries without a `+` are ignored
- **When unset:** The `translate` subcommand builds no extra pipelines.
- **Notes:** Creating the pipelines needs a working host GPU device; if none can be opened the command fails.
- **Read in:** `apps/gdk-run/src/translate.rs`

### `MACBOX_SHADER_LOOP_LIMIT`

Changes the number of iterations after which a loop in a translated shader is forcibly left. A lower value shows whether runaway loops are what makes a frame slow; a higher one shows whether the limit is cutting a genuine loop short.

- **Values:** An integer of at least 1, decimal or hex with a 0x prefix (surrounding whitespace ignored); 0 or unparseable values fall back to the default
- **When unset:** 16384 iterations (2^14)
- **Notes:** Only read in builds with the `diagnostics` Cargo feature; other builds always use the default. The limit is part of the shader cache key, and a warning is logged when it differs from the default.
- **Read in:** `crates/gdk-shader/src/emit/mod.rs`

## Storage

### `MACBOX_READ_STATS`

Logs every 30 seconds the number of read requests and bytes read from each of the title's files (through DirectStorage and ordinary file reads), the 30 most-read files first. The module comment gives the use: finding which files a slow share serves most, to copy those to fast local storage.

- **Values:** Any value other than `0` turns it on
- **When unset:** Off.
- **Notes:** Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/read_stats.rs`

### `MACBOX_TEST_TITLES`

Adds further folders of title files that the `census`, `shader-info` and `translate` subcommands scan, after the game directory, when no path is given on the command line. `config` lists them and checks them against the asset policy.

- **Values:** A list of paths joined with the platform's path-list separator (`;` in the Windows build that runs under Wine, `:` on Unix); empty entries are skipped, an empty value counts as unset
- **When unset:** The `test_titles` list of the config file, else empty.
- **Notes:** The config struct describes them as other titles used to exercise platform-level code. The environment variable replaces the config file's list. It is not in run.sh's list of path variables converted to Wine Z: paths. Despite the name it is read by the normal program, not only by tests.
- **Read in:** `crates/gdk-core/src/config.rs`
