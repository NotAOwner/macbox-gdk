# Configuration reference

Every launcher flag and `MACBOX_*` environment variable, checked against the code that reads it. The reference is split by who needs it:

- **This file:** how settings are applied, the `macbox.sh` launcher (commands, presets, flags), what `tools/macos/run.sh` sets on its own, and the settings someone running a title may reasonably change.
- **[configuration-diagnostics.md](configuration-diagnostics.md):** 89 variables for logging, profiling, capture and debugging.
- **[configuration-experimental.md](configuration-experimental.md):** 256 switches that change how the runtime works (opt-in trials, A/B switches, kill switches for a fix), plus the 63 variables that only scripts and tests use.

Each entry gives the accepted values as the code parses them, what happens when the variable is unset, what the scripts set on their own, and the source files that read it. Parsing is not uniform: for some switches only the exact string `1` turns them on, for others any value except `0` does, and a few only check that the variable exists. The **Values** line of each entry says which applies.

To see what a launch would actually set without starting anything:

```sh
./macbox.sh --dry-run
```

## How a setting reaches the runtime

A variable can get its value in four places. The first that applies wins:

1. **A `macbox.sh` flag**, for the variables that have one (`--window 1280x720` sets `MACBOX_WINDOW_MAX`).
2. **Your environment** (`MACBOX_WINDOW_MAX=1280x720 ./macbox.sh`). A value already in the environment beats the preset.
3. **The `macbox.sh` preset**, chosen with `--preset` or picked from the Mac's RAM.
4. **`tools/macos/run.sh`**, which sets 69 variables when they are still unset (the table below).

When none of them sets it, the runtime's own default applies. That default is often different from what `run.sh` sets: many switches are off in the code and on in `run.sh`. So "unset" means one thing when a title is started through the scripts and another when `gdk-run.exe` is started directly. Each entry lists both.

The optional graphical **MacBox Launcher** (`tools/macos/launcher`, built by `setup.sh` or `tools/macos/build-launcher.sh`) starts `macbox.sh` with flags for the options picked in it, and also gives these variables an explicit value in `macbox.sh`'s environment, so a value inherited from your own environment does not apply: `MACBOX_FULLSCREEN`, `MACBOX_WINDOW_MAX` (removed in full-screen mode), `MACBOX_METAL_RETINA`, `MACBOX_METALFX_FG`, `MACBOX_METAL_MAX_TEX_DIM`, `MACBOX_FPS_HUD` and `MACBOX_METAL_FPS_OVERLAY`, `MACBOX_METAL_HW_RT` and `MACBOX_METAL_HW_RT_SHADERS` (both from its ray-tracing option), `MACBOX_PAIRED_WAVES`, `MACBOX_PAIRED_MAX_VGPRS` (`36` for `balanced` and `high`, `64` for `quality` when paired waves are on; removed otherwise), `MACBOX_FIDELITYFX_SPATIAL` (`0` with its upscaler off, else `1`) and `MACBOX_FIDELITYFX_METALFX` (its upscaler choice; removed with the upscaler off). Its presets are the four RAM-based ones of `macbox.sh` (no `bench`), with retina off, the temporal upscaler, the FPS HUD on and ray tracing off.

## The launcher: `macbox.sh`

`macbox.sh` turns flags and presets into environment variables and then calls `tools/macos/run.sh`.

| Command | What it does |
|---|---|
| `./macbox.sh` | Launches the last title again, or opens a file picker when there is none. The path is remembered in `~/.config/macbox-gdk/last-title.txt`. |
| `./macbox.sh <title.exe>` | Launches that executable with the preset picked from the Mac's RAM. |
| `./macbox.sh run [flags] <title.exe> [-- <title args>]` | The same, spelled out. Flags may also be given without `run`. |
| `./macbox.sh precompile [--jobs N] [--paired-waves \| --no-paired-waves] [--cache-dir <dir>] <game-dir>` | Translates the title's shaders into the cache ahead of time (`run.sh translate --cache`). |
| `./macbox.sh inspect <title.exe>` | Prints the executable's headers, imports and metadata without running it. |
| `./macbox.sh config` | Prints the resolved runtime configuration and paths. |
| `./macbox.sh test` | Runs `cargo xtask policy` and the Metal test suite. |
| `./macbox.sh --help` | Prints the flag list. |

### Presets

Without `--preset`, the preset comes from the Mac's RAM: `low-ram` up to 18 GiB, `balanced` up to 36 GiB, `high` up to 48 GiB, `quality` above that, and `balanced` when the amount cannot be read. `bench` is never picked automatically.

A preset only fills in what is not already set: a variable present in the environment keeps its value, and a flag overrides both.

| Setting | `low-ram` | `balanced` | `high` | `quality` | `bench` |
|---|---|---|---|---|---|
| Console profile (`--console`) | `series-s` | `series-s` | `series-s` | `series-x` | `series-s` |
| `MACBOX_WINDOW_MAX` | `1280x720` | `1280x720` | `1600x900` | `1920x1080` | `1280x720` |
| `MACBOX_METAL_RETINA` | `0` | `0` | `0` | `0` | `0` |
| `MACBOX_METAL_RT_COMPRESS` | `0` | `0` | `0` | `0` | `0` |
| `MACBOX_METAL_HW_RT` | `0` | `0` | `0` | `0` | `0` |
| `MACBOX_METAL_MAX_TEX_DIM` | `128` | `256` | `0` | `0` | `256` |
| `MACBOX_METALFX_FG` | `0` | `1` | `1` | `1` | `0` |
| `MACBOX_PAIRED_WAVES` | `0` | `1` | `1` | `1` | `0` |
| `MACBOX_RENDER_SCALE` | `0.75` | `0.75` |  | `1.0` |  |
| `MACBOX_SPILL_SHADERS` | `1` |  |  |  |  |
| `MACBOX_METAL_LAZY_CPU_WRAPS` | `1` |  |  |  |  |
| `MACBOX_COLD_UNRESIDENT` | `0` |  |  |  |  |
| `MACBOX_METAL_RESIDENCY_DETACH` | `1` |  |  |  |  |
| `MACBOX_MLOCK_XMEM` | `0` |  |  |  |  |
| `MACBOX_TIGHT_HEAPS` | `1` |  |  |  |  |
| `MACBOX_TEXTURE_UNUSED_MB` | `32` |  |  |  |  |
| `MACBOX_SPLIT_WRAPS_MB` | `32` | `32` |  |  |  |
| `MACBOX_METAL_BUDGET_GB` | `2` |  |  |  |  |
| `MACBOX_METAL_PHYS_CHUNK_MB` | `16` |  |  |  |  |
| `MACBOX_DSTORAGE_WORKERS` | `3` |  |  |  |  |
| `MACBOX_PIPELINE_WORKERS` | `3` |  |  |  |  |
| `MACBOX_PAIRED_MAX_VGPRS` |  | `36` | `36` | `64` |  |
| `MACBOX_METAL_STATS` |  |  |  |  | `2` |
| `MACBOX_LOG` |  |  |  |  | `info` |

### Flags

| Flag | Sets | Meaning |
|---|---|---|
| `--preset <name>` | the preset table above | `low-ram`, `balanced`, `high`, `quality` or `bench`. |
| `--console <series-s\|series-x>` | passed to `gdk-run` as `--console` | The console profile reported to the title. Overrides the preset's. |
| `--gpu <metal\|d3d12>` | `MACBOX_GPU` | GPU backend. |
| `--arm64` / `--no-arm64` | `MACBOX_WINE_ARM64` | Use the native ARM64 Wine build; see [macos-arm64.md](macos-arm64.md). |
| `--arm64ec` / `--no-arm64ec` | `MACBOX_ARM64EC` | Run the ARM64EC build of `gdk-run.exe` under ARM64 Wine. |
| `--execute` / `--no-execute` | passed to `gdk-run` | Whether the title is executed after loading. On by default. |
| `--window <WxH>` | `MACBOX_WINDOW_MAX` | Largest window size. |
| `--fullscreen` / `--no-fullscreen` | `MACBOX_FULLSCREEN` | Borderless window over the whole display. |
| `--retina` / `--no-retina` | `MACBOX_METAL_RETINA` | Retina (HiDPI) backing for the window. |
| `--fg` / `--no-fg` | `MACBOX_METALFX_FG` | MetalFX frame generation. |
| `--fg-auto` | `MACBOX_FG_AUTO=1`, and `MACBOX_METALFX_FG=1` unless `--fg`/`--no-fg` or the environment sets it | Frame generation for titles that never run their FidelityFX upscaler. If frame generation ends up off (`--no-fg`, or `0`, `false` or `off` in the environment), `--fg-auto` is dropped with a message. |
| `--fps-hud` / `--no-fps-hud` | `MACBOX_FPS_HUD` and `MACBOX_METAL_FPS_OVERLAY` | The in-window FPS and memory overlay at launch. |
| `--max-tex-dim <px>` | `MACBOX_METAL_MAX_TEX_DIM` | Size cap for streamed compressed textures. |
| `--rt-compress` / `--no-rt-compress` | `MACBOX_METAL_RT_COMPRESS` | Render-target compression. |
| `--texback <1\|0\|spec>` | `MACBOX_TEXTURE_BACK` | Copying textures the GPU wrote back to the title's memory. |
| `--serial-compute <value>` | `MACBOX_METAL_SERIAL_COMPUTE` | Compute barrier mode. |
| `--fast-ir <value>` | `MACBOX_METAL_FAST_IR` | Fast mode of the Metal shader converter. |
| `--paired-waves` / `--no-paired-waves` | `MACBOX_PAIRED_WAVES` | Paired lowering of 64-lane compute waves. |
| `--render-scale <value>` | `MACBOX_RENDER_SCALE` | Render resolution scale for the native upscaler. |
| `--shader-dir <dir>` | `MACBOX_SHADER_OVERRIDE_DIR` | Folder of replacement shaders. |
| `--read-watch` / `--no-read-watch` | `MACBOX_READ_WATCH` | No code in this tree reads the variable, so the flag currently does nothing. |
| `--fault-tracking` / `--no-fault-tracking` | `MACBOX_FAULT_TRACKING` | Write-fault tracking of memory pages. |
| `--dstorage-workers <N>` | `MACBOX_DSTORAGE_WORKERS` | DirectStorage worker threads. |
| `--prewarm` | `MACBOX_PREWARM_ALL=1` | Translate and compile every pipeline as the title creates it. |
| `--cache-dir <dir>` | `MACBOX_CACHE_DIR` | Shader and pipeline cache folder. |
| `--metal-cache <dir>` | `MACBOX_METAL_CACHE` | Metal binary archive cache folder. |
| `--data-dir <dir>` | `MACBOX_DATA_DIR` | Folder for runtime data and saves. |
| `--game-dir <dir>` | `MACBOX_GAME_DIR` | Game folder override. |
| `--config <file>` | `MACBOX_CONFIG` | Configuration file. |
| `--keymap <pc\|legacy>` | `MACBOX_KEYMAP` | Keyboard layout. |
| `--mouse-sens <float>` | `MACBOX_MOUSE_SENS` | Mouse look sensitivity. |
| `--mouse-deadzone <float>` | `MACBOX_MOUSE_DEADZONE` | Right-stick deadzone compensation for mouse look. |
| `--steer-ramp` / `--no-steer-ramp` | `MACBOX_STEER_RAMP` | Smooth analog steering on A/D. |
| `--one-pad` | `MACBOX_ONE_PAD=1` | The title sees one pad fed by the keyboard, the mouse and every controller. |
| `--stats <0\|1\|2\|3>` | `MACBOX_METAL_STATS` | Metal statistics level. |
| `--log <level>` | `MACBOX_LOG` | Log level. |
| `--quiet` | `MACBOX_METAL_STATS=0`, `MACBOX_LOG=error` | Both of the above at once. |
| `--mute` | `MACBOX_MUTE=1` | Silences the title's audio. |
| `--diagnostics` | `MACBOX_DIAGNOSTICS=1` | Builds with the `diagnostics` Cargo feature. |
| `--dry-run` | nothing | Prints the resolved variables and the command, and starts nothing. |

`MACBOX_CACHE_DIR` and `MACBOX_METAL_CACHE` are always exported by `macbox.sh`, to `~/Library/Caches/macbox-gdk/cache` and `~/Library/Caches/macbox-gdk/metal-cache` unless set.

## What `run.sh` sets when a variable is unset

`tools/macos/run.sh` gives these variables a value only when they are not already in the environment. It also converts POSIX paths in `MACBOX_GAME_DIR`, `MACBOX_CACHE_DIR`, `MACBOX_DATA_DIR`, `MACBOX_FIDELITYFX_DIR`, `MACBOX_BCPACK_TABLES`, `MACBOX_CONFIG`, `MACBOX_TITLE_HOOKS`, `MACBOX_KEYS_FILE`, `MACBOX_PLUGINS_DIR` and `MACBOX_HOME_DIR` to Wine `Z:` paths, and sets `MACBOX_HOME_DIR` to `~/macbox` when that folder exists. Outside the table it also exports `MACBOX_HELPER_DXC` and `MACBOX_MSC_LIB` when they are unset or empty, and decides `MACBOX_ARM64EC` and `MACBOX_BRIDGE_ARCH` for its own build steps when they are unset (see their entries).

Where a variable appears twice, the earlier row applies first and the later one only if the variable is still unset.

| Variable | Value | When |
|---|---|---|
| `MACBOX_GPU` | `metal` | always |
| `MACBOX_METAL_DLL` | path of the built bridge DLL | Metal backend |
| `MACBOX_METAL_CACHE` | `~/Library/Caches/macbox-gdk/metal-cache` | Metal backend |
| `MACBOX_METAL_ARCHIVE_WRITE` | `0` | Metal backend, Wine from an installed CrossOver app |
| `MACBOX_UNIX_WATCH` | `0` | Metal backend |
| `MACBOX_METAL_RETINA` | `0` | Metal backend |
| `MACBOX_METAL_RT_COMPRESS` | `0` | Metal backend |
| `MACBOX_METAL_AMORTIZE_VIEW_PRUNE` | `1` | Metal backend |
| `MACBOX_METAL_CLEAN_VERIFY` | `1` | Metal backend |
| `MACBOX_METAL_MAX_TEX_DIM` | `128` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_WINDOW_MAX` | `1280x720` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_METALFX_FG` | `0` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_SPILL_SHADERS` | `1` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_METAL_LAZY_CPU_WRAPS` | `1` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_MLOCK_XMEM` | `0` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_TIGHT_HEAPS` | `1` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_TEXTURE_UNUSED_MB` | `32` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_SPLIT_WRAPS_MB` | `32` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_DSTORAGE_WORKERS` | `3` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_PIPELINE_WORKERS` | `3` | Metal backend, 18 GiB of RAM or less |
| `MACBOX_METAL_LAZY_CPU_WRAPS` | `0` | Metal backend |
| `MACBOX_FAULT_TRACKING` | `1` | macOS 27 or later |
| `MACBOX_FAULT_TRACKING` | `0` | macOS older than 27 |
| `MACBOX_NMT_PAGES` | `1` | Metal backend with fault tracking on |
| `MACBOX_VETTED_PAGES` | `1` | always |
| `MACBOX_OPENED_FAULTS` | `1` | always |
| `MACBOX_WATCH_RUNS` | `1` | always |
| `MACBOX_NMT_COPIES` | `locks` | always |
| `MACBOX_ALIAS_BUFFERS` | `1` | always |
| `MACBOX_COPY_ORDER` | `split` | always |
| `MACBOX_DSTORAGE_ORDER` | `1` | always |
| `MACBOX_DSTORAGE_WORKERS` | `6` | always |
| `MACBOX_DSTORAGE_OPTIONS` | `1` | always |
| `MACBOX_SCREEN_PASS_WAIT` | `15` | always |
| `MACBOX_PRESENT_COMPOSITE` | `1` | always |
| `MACBOX_HALVES_LOCAL` | `1` | always |
| `MACBOX_HALVES_SHARED_LDS` | `1` | always |
| `MACBOX_PAIRED_WAVES` | `0` | always |
| `MACBOX_HALVES_LDS_ORDER` | `1` | always |
| `MACBOX_HALVES_ORDER` | `1` | always |
| `MACBOX_HALVES_EXCHANGE` | `1` | always |
| `MACBOX_HALVES_WALK` | `1` | always |
| `MACBOX_HALVES_LDS_ROUNDS` | `1` | always |
| `MACBOX_HALVES_WHOLE_WAVE` | `1` | always |
| `MACBOX_HALVES_GROUP_SKIP` | `1` | always |
| `MACBOX_HALVES_COALESCE` | `1` | always |
| `MACBOX_HALVES_FAST_FIRST` | `1` | always |
| `MACBOX_UAV_SIZE_LEVEL0` | `1` | always |
| `MACBOX_CODE_TABLE_LOADS` | `1` | always |
| `MACBOX_SHADER_CLEAN` | `1` | always |
| `MACBOX_FAST_MATH` | `1` | always |
| `MACBOX_FAST_FLUSH` | `1` | always |
| `MACBOX_F16_HOST` | `1` | always |
| `MACBOX_DESCRIPTOR_AS_DATA` | `1` | always |
| `MACBOX_SHADER_OPT` | `64` | always |
| `MACBOX_QUAD_SWAP` | `1` | always |
| `MACBOX_BVH_BUILDER` | `1` | always |
| `MACBOX_DISPATCH_CLAMPS` | `1` | always |
| `MACBOX_BATCH_CLAMPS` | `1` | always |
| `MACBOX_METAL_BC_CASTS` | `1` | always |
| `MACBOX_METAL_FAST_IR` | `nobounds` | always |
| `MACBOX_METAL_DIRECT_INDIRECT_COMPUTE` | `3` | always |
| `MACBOX_METAL_INDIRECT_COMPUTE_CUT` | `1` | always |
| `MACBOX_NULL_PAGE` | `1` | always |
| `MACBOX_PLACED_TWIN` | `1` | always |
| `MACBOX_VIEW_INLINE` | `all` | always |
| `MACBOX_INPUT_LATCH` | `1` | always |
| `MACBOX_INPUT_REFOCUS` | `1` | always |
| `MACBOX_KEYMAP` | `pc` | always |
| `MACBOX_TEXTURE_BACK` | `1` | always |
| `MACBOX_METAL_OPT_CB_STORES` | `1` | always |
| `MACBOX_METAL_BUFFER_CACHE` | `1` | always |
| `MACBOX_MLOCK_XMEM` | `1` | always |

# Settings

Sections:

- [Backend, Wine and toolchain](#backend-wine-and-toolchain) (7)
- [Display](#display) (15)
- [Upscaling](#upscaling) (6)
- [Frame generation](#frame-generation) (4)
- [Textures](#textures) (4)
- [Memory](#memory) (14)
- [Performance, shaders and pipelines](#performance-shaders-and-pipelines) (16)
- [Shader cache](#shader-cache) (8)
- [Ray tracing](#ray-tracing) (2)
- [Input](#input) (13)
- [Audio](#audio) (3)
- [Storage, paths and configuration](#storage-paths-and-configuration) (6)
- [Title options and plugins](#title-options-and-plugins) (7)

## Backend, Wine and toolchain

### `MACBOX_ARM64EC`

Builds and runs gdk-run.exe as a native ARM64EC Windows program (Rust target arm64ec-pc-windows-msvc) instead of the x86-64 one. test-wine.sh uses the same switch to pick the target the tests are built for.

- **Values:** 1 turns it on; any other value (including 0 or an empty value) turns it off
- **When unset:** The scripts turn it on by themselves when the Wine binary is a native ARM64 one, the cached ARM64EC SDK is present (crt/lib/arm64ec/msvcrt.lib under the SDK folder) and the Rust toolchain has the arm64ec-pc-windows-msvc target installed; otherwise off.
- **Launcher flag:** `--arm64ec / --no-arm64ec`
- **Notes:** The scripts exit with an error when it is 1 but Wine is not a native ARM64 build (they tell you to set MACBOX_WINE_ARM64=1) or when the ARM64EC SDK is missing (run tools/macos/fetch-arm64ec-sdk.sh). Only the shell scripts read it; the Rust code does not.
- **Read in:** `tools/macos/run.sh`, `tools/macos/test-wine.sh`

### `MACBOX_ARM64EC_SDK`

Names the folder that holds the Microsoft ARM64EC C runtime and Windows SDK import libraries. fetch-arm64ec-sdk.sh downloads into it, the linker wrapper adds its lib folders to the link, and run.sh / test-wine.sh look in it to decide whether an ARM64EC build is possible.

- **Values:** A directory path
- **When unset:** $HOME/Library/Caches/macbox-macos-arm64/arm64ec-sdk
- **Notes:** Build-time setting read only by shell scripts (also tools/macos/test-wine.sh). The linker wrapper fails with 'ARM64EC SDK not found' when <dir>/crt/lib/arm64ec does not exist.
- **Read in:** `tools/macos/run.sh`, `tools/macos/arm64ec-lld-link.sh`, `tools/macos/fetch-arm64ec-sdk.sh`

### `MACBOX_GPU`

Chooses the rendering backend: with `metal` the runtime renders through its own Metal bridge and the D3D12 host is disabled; otherwise it renders through D3D12 (D3DMetal under Wine). It also changes the default of many shader and memory switches and lets the runtime's MetalFX provider answer the title's FidelityFX upscaler interface.

- **Values:** `metal` selects the native Metal backend (compared case-insensitively in the GPU crate, but as the exact lowercase string in the launcher scripts and in the upscaler check); any other value, for example `d3d12`, selects the D3D12 host path
- **When unset:** Unset in the runtime itself means the Metal backend is off (D3D12 host). tools/macos/run.sh exports `metal` when it is unset, so launches through run.sh or macbox.sh use Metal by default.
- **`run.sh` sets it when unset:** `metal`
- **Launcher flag:** `--gpu <metal|d3d12>`
- **Notes:** run.sh stops with an error if the value is not `metal` and D3DMetal is missing, or if it is `metal` and no Metal shader converter library is found. macbox.sh passes the --gpu value through without validating it. If the Metal bridge or device cannot be opened an error is logged ('no Metal backend'). The upscaler check is case-sensitive and can be turned off separately with MACBOX_FIDELITYFX_SPATIAL=0. The name is also the prefix of unrelated variables (MACBOX_GPU_BUDGET_MB, MACBOX_GPU_TIMING, MACBOX_GPU_SPLIT_UAV_SRV_PRELUDE).
- **Read in:** `crates/gdk-gpu/src/metal/mod.rs`, `crates/gdk-hle/src/modules/fidelityfx/spatial.rs`, `tools/macos/run.sh`

### `MACBOX_LLD_LINK`

Chooses the linker program the ARM64EC linker wrapper runs when gdk-run is built for the arm64ec-pc-windows-msvc target.

- **Values:** A path to an `lld-link` executable; empty counts as unset
- **When unset:** The wrapper tries $MACBOX_LLVM_MINGW/bin/lld-link, then target/llvm-mingw/bin/lld-link in the checkout, then the copy under $HOME/Library/Caches/macbox-macos-arm64/target/llvm-mingw, then Homebrew's lld (/opt/homebrew/opt/lld/bin, /opt/homebrew/bin), then `lld-link` on PATH.
- **Notes:** Build-time setting read only by tools/macos/arm64ec-lld-link.sh; it takes precedence over MACBOX_LLVM_MINGW and is used without checking that the file is executable.
- **Read in:** `tools/macos/arm64ec-lld-link.sh`

### `MACBOX_LLVM_MINGW`

Tells the ARM64EC compiler wrapper and linker wrapper where the llvm-mingw toolchain is, so they take `arm64ec-w64-mingw32-clang` and `lld-link` from its `bin` folder.

- **Values:** A directory path (the root of an llvm-mingw toolchain, with a `bin` folder)
- **When unset:** The wrappers use target/llvm-mingw in the checkout, then $HOME/Library/Caches/macbox-macos-arm64/target/llvm-mingw, then tools found on PATH.
- **Notes:** Build-time setting. It is only used when the expected executable exists in <dir>/bin; otherwise the wrappers silently fall back to the next location. For the linker, MACBOX_LLD_LINK wins over it.
- **Read in:** `tools/macos/arm64ec-cc.sh`, `tools/macos/arm64ec-lld-link.sh`

### `MACBOX_METAL_CC`

Chooses the Windows-targeting C compiler that run.sh passes to tools/macos/metal-bridge.sh when it (re)builds the Metal bridge, the pair of libraries through which the program reaches Apple's Metal graphics API from inside Wine.

- **Values:** A path or command name of a C compiler that produces Windows binaries (llvm-mingw clang); empty counts as unset
- **When unset:** For an ARM64 bridge, `arm64ec-w64-mingw32-clang` from target/llvm-mingw, then from the cache under $HOME/Library/Caches/macbox-macos-arm64, then from PATH; for an x86-64 bridge, $CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER if set, else tools/macos/gnullvm-cc.sh.
- **Notes:** Build-time setting. Only consulted with the Metal backend (MACBOX_GPU=metal) and only when the bridge is missing or older than its build scripts.
- **Read in:** `tools/macos/run.sh`

### `MACBOX_WINE_ARM64`

In the launcher and test scripts, picks the native ARM64 Wine binary instead of the x86-64 one that runs under Rosetta (unless WINE is set explicitly). In the runtime, forces the answer to whether it is running on native ARM64 Wine rather than under Rosetta, which decides Rosetta-specific behaviour such as the default of MACBOX_FAULT_TRACKING.

- **Values:** In the scripts: exactly `1` selects native ARM64 Wine, anything else (or unset) the x86-64 Wine. In the runtime: `1` or `0` override detection, any other value is treated as unset
- **When unset:** The scripts use the x86-64 (Rosetta) Wine build; the runtime detects native ARM64 Wine itself (an ARM64EC build, or the system reporting an ARM64 native machine)
- **Launcher flag:** `--arm64 / --no-arm64`
- **Notes:** The runtime only consults it when running under Wine on macOS. run.sh and test-wine.sh refuse MACBOX_ARM64EC=1 unless the Wine binary in use is ARM64 and print a hint to set this variable. Also read by tools/macos/test-metal.sh. macbox.sh points to docs/macos-arm64.md.
- **Read in:** `crates/gdk-gpu/src/watch.rs`, `tools/macos/run.sh`, `tools/macos/test-wine.sh`

## Display

### `MACBOX_FPS_HUD`

Sets whether the in-window FPS/RAM overlay is visible at start. The backtick key (or fn+F7) toggles it while running.

- **Values:** 0 starts with the HUD hidden; any other value starts with it shown
- **When unset:** Shown.
- **Launcher flag:** `--fps-hud / --no-fps-hud`
- **Notes:** The bridge reads it only when MACBOX_METAL_FPS_OVERLAY is unset; macbox.sh exports both with the same value. Only the exact value 0 hides the overlay.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FPS_HUD_CORNER`

Picks the corner of the window in which the FPS overlay is drawn.

- **Values:** Tl, tr, bl or br (letter case ignored): a first letter b puts it at the bottom, a second letter r on the right
- **When unset:** Tl (top left)
- **Notes:** If the window is too small for the overlay box plus its margins on an axis, the overlay stays at the top/left margin on that axis. Checked by tools/macos/tests/fps-hud-corner.sh.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FRAME_LOCK`

Makes the title's waits for the next frame tick never time out early, so its frame rate is capped at the frame interval's rate.

- **Values:** `1` (exact match) turns it on; anything else is off
- **When unset:** Off: a title whose frame wait times out can start its next frame early.
- **Read in:** `crates/gdk-gpu/src/frame.rs`

### `MACBOX_FRAME_RATE`

Overrides the frame-rate value of the selected title-hooks preset: the number is written into the frame-rate fields of the title's graphics settings block that the profile lists (`frame_rate_field_offsets`).

- **Values:** An unsigned integer from 15 to 240; anything else is ignored
- **When unset:** The `frame_rate` of the selected preset in the title-hooks profile, if it has one; otherwise the title's own setting is left alone.
- **Notes:** Only has an effect when MACBOX_TITLE_HOOKS names a profile whose hash matches the executable, the profile is not disabled by MACBOX_TITLE_PRESET, and the profile provides the settings hook and the field offsets. Not established from the code: whether the title treats the written number as a frame-rate cap or a target; the code only writes the field.
- **Read in:** `apps/gdk-run/src/title_hooks.rs`

### `MACBOX_FULLSCREEN`

Shows the title in a borderless window covering a whole display, menu bar included: the display MACBOX_WINDOW_SECONDARY names, else the one under the mouse pointer, else the primary one. If the window is moved to another display it covers that one.

- **Values:** `1` turns it on (exact match); anything else is off
- **When unset:** Off: the title is shown in a normal window fitted to the screen.
- **Launcher flag:** `--fullscreen / --no-fullscreen`
- **Notes:** MACBOX_WINDOW_MAX has no effect while it is on. The title's own render resolution is unchanged; per the macbox.sh help only upscaling and frame generation output grow. If no display can be found a warning is logged and a normal window is shown.
- **Read in:** `crates/gdk-hle/src/modules/lifecycle.rs`

### `MACBOX_METAL_FPS_OVERLAY`

Sets whether the in-window FPS overlay is visible at start. The backtick key (or fn+F7) toggles it while running.

- **Values:** 0 starts with the overlay hidden; any other value (including off) starts with it shown
- **When unset:** When unset the bridge reads MACBOX_FPS_HUD instead; with both unset the overlay is shown.
- **Launcher flag:** `--fps-hud / --no-fps-hud`
- **Notes:** Takes precedence over MACBOX_FPS_HUD. tools/macos/test-concurrent-metal-options.sh checks that the value off does not hide it.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_RETINA`

On: the window's drawing surface uses the full pixel resolution of a Retina (2x) display. Off: the surface keeps its own scale, so on a 2x display it has half the pixels in each direction and the system scales the picture up.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On in the bridge. tools/macos/run.sh sets 0 when it is unset, every macbox.sh preset sets 0, and tools/macos/prewarm.sh sets 0.
- **`run.sh` sets it when unset:** `0` (Metal backend)
- **Launcher flag:** `--retina / --no-retina`
- **Notes:** Through the launcher scripts the effective default is off.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_STRETCH`

Stretches the presented picture to fill the whole window. By default the picture keeps its aspect ratio and is centred with black bars.

- **Values:** Exactly 1 turns it on; anything else (including true) is off
- **When unset:** Off.
- **Notes:** tools/macos/test-concurrent-metal-options.sh checks that true does not turn it on.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_VSYNC`

Off stops presentation from waiting for the display's refresh (the layer's display sync is disabled), so the frame rate is not capped by it. The window's surface then also keeps at least 3 drawables.

- **Values:** 0, off or false (lower case only) turn it off; any other value leaves it on
- **When unset:** On.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_OUTPUT_RES`

Overrides the output resolution of the selected title-hooks preset: the size is written into the title's graphics settings block at the offsets the profile gives.

- **Values:** `<width>x<height>` (x or X), width 640 to 7680 and height 360 to 4320; `off`, `stock`, `default` or a value that does not parse mean the title's own output size
- **When unset:** Unset or empty: the `output_resolution` of the selected preset in the title-hooks profile, if it has one; otherwise the title's own output size.
- **Notes:** Only has an effect when MACBOX_TITLE_HOOKS names a matching profile. A non-empty value that does not parse replaces the preset's resolution with none. A size other than the console's stock one (1920x1080 on the Series S profile, 3840x2160 on Series X) also needs the profile's UI memory-pool patch; if that patch is missing or fails, a warning is logged and the stock output size is kept.
- **Read in:** `apps/gdk-run/src/title_hooks.rs`

### `MACBOX_PRESENT_COMPOSITE`

When the title presents two image planes (for example a scene and a separate UI layer at another resolution), blends the other plane over the shown picture. `0` shows only the selected plane.

- **Values:** `0` (off) or `1` (on), trimmed; unset, empty or any other value uses the default
- **When unset:** Depends on the console profile: on for the Series S profile, off otherwise. The macOS launcher script sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** The overlay uses straight alpha and nearest-texel sampling. Only applies when exactly two planes are presented and they are different resources.
- **Read in:** `crates/gdk-gpu/src/composite.rs`

### `MACBOX_PRESENT_MAX`

Shrinks the final presented picture to fit inside the given size while keeping its aspect ratio. The title's own render targets and upscaler inputs keep their sizes.

- **Values:** `<WIDTH>x<HEIGHT>`, both positive integers
- **When unset:** The final picture keeps its size.
- **Notes:** An invalid value logs a warning and is ignored. Pictures already within the limit are not changed.
- **Read in:** `crates/gdk-gpu/src/composite.rs`

### `MACBOX_PRESENT_PLANE`

When the title presents several image planes at once (for example a scene plus an overlay), picks which plane is shown in the window.

- **Values:** An unsigned integer plane index counted from 0 (parsed without trimming; anything else is ignored)
- **When unset:** Plane 0 when the console profile is Series S and the present has two or more planes with a known first-plane size; otherwise the plane whose first image has the most pixels (ties keep the earlier plane)
- **Notes:** An index past the planes actually presented is ignored and the largest plane is shown. Read once. Only one plane is ever shown (the code notes this as a shortcut: no scaling or placement of several planes).
- **Read in:** `crates/gdk-gpu/src/queue.rs`

### `MACBOX_WINDOW_MAX`

Limits the size of the title's window (its client area) to at most this size, keeping the title's aspect ratio and centring the window. It does not change the resolution the title renders at.

- **Values:** `WIDTHxHEIGHT` with positive integers, for example `1280x720` (`x` or `X`, whitespace trimmed)
- **When unset:** No extra limit in the runtime: a title window larger than the screen's work area is shrunk to fit it, keeping its proportions. The launchers set one: macbox.sh presets use 1280x720 (low-ram, balanced, bench), 1600x900 (high) or 1920x1080 (quality); tools/macos/run.sh sets 1280x720 on Macs with 18 GiB of RAM or less with the Metal backend; tools/macos/prewarm.sh defaults to 1280x720.
- **`run.sh` sets it when unset:** `1280x720` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher flag:** `--window <WxH>`
- **Notes:** An invalid value is ignored with a warning. Has no effect with MACBOX_FULLSCREEN=1. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/lifecycle.rs`

### `MACBOX_WINDOW_SECONDARY`

Puts the title's window on a secondary display, fitted and centred in that display's work area. With MACBOX_FULLSCREEN=1 it names the display to cover.

- **Values:** `1` (the one non-primary display) or `x,y` (two integers: the display that contains that desktop point)
- **When unset:** The title window is placed on the primary display.
- **Notes:** With `1`, there must be exactly one non-primary display; if there is none or more than one, or the `x,y` point is on no display, an error is logged and the title window is not shown at all (the form `x,y` is for layouts with several extra displays). When it is set and no title window exists, the GPU presenter refuses to create a window of its own ('secondary title window unavailable').
- **Read in:** `crates/gdk-hle/src/modules/lifecycle.rs`, `crates/gdk-gpu/src/host.rs`

## Upscaling

### `MACBOX_FIDELITYFX_DIR`

Names a folder with the user's own PC build of AMD FidelityFX. If it offers an upscaler for the host GPU, the title's FidelityFX upscaling calls are served by it on the host GPU instead of by the title's console build.

- **Values:** A directory path (the folder holding a PC build of the FidelityFX upscaler DLL); an empty value counts as unset
- **When unset:** The `fidelityfx_dir` entry under `[paths]` in the config file, else none: the title's own FidelityFX DLLs run.
- **Notes:** Not used when the native Metal upscaler is selected (MACBOX_GPU=metal and MACBOX_FIDELITYFX_SPATIAL not 0); macbox.example.toml says it is only used with MACBOX_GPU=d3d12. Only the upscaler is served; other effects such as frame generation are refused. If the DLL is missing or fails to load, a warning is logged and the title's own DLLs run. tools/macos/run.sh converts a POSIX path to a Wine path. An integration test also reads it and is skipped when it is unset.
- **Read in:** `crates/gdk-core/src/config.rs`, `crates/gdk-hle/src/modules/fidelityfx.rs`, `crates/gdk-hle/tests/fidelityfx.rs`

### `MACBOX_FIDELITYFX_METALFX`

Chooses how the native Metal upscaler scales the title's image: MetalFX temporal (uses several frames, with camera jitter), MetalFX spatial (single frame), or plain bilinear filtering. In the spatial and bilinear modes the title is told to use no jitter.

- **Values:** `spatial` | `bilinear` (whitespace trimmed); any other value means temporal
- **When unset:** Temporal (MetalFX temporal upscaling).
- **Notes:** Only matters when the native Metal upscaler is in use (MACBOX_GPU=metal and MACBOX_FIDELITYFX_SPATIAL not 0). The Metal bridge prints that when the process has no valid code signature, temporal upscaling is refused and spatial is used while the title still jitters, so the image shimmers; it suggests running ./setup.sh or setting this to `spatial` for a steady image. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/fidelityfx/spatial.rs`

### `MACBOX_FIDELITYFX_NATIVE`

With `1`, every upscaler quality mode renders at the full output resolution (ratio 1.0), so the upscaler only smooths edges (antialiasing) and does not enlarge the image.

- **Values:** `1` turns it on (whitespace trimmed); anything else is off
- **When unset:** Off: each FidelityFX quality mode uses its usual upscale ratio (1.0, 1.5, 1.7, 2.0 or 3.0).
- **Notes:** Part of the native Metal upscaler, so only relevant when that is in use (MACBOX_GPU=metal and MACBOX_FIDELITYFX_SPATIAL not 0). Overrides MACBOX_RENDER_SCALE. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/fidelityfx/spatial.rs`

### `MACBOX_METALFX_SHARPNESS`

Forces the strength of the sharpening applied after MetalFX upscaling, whatever the title asked for.

- **Values:** A decimal number (parsed with strtof); 0 or more overrides, limited to at most 1; a negative number is treated as unset
- **When unset:** The title's own sharpness when the title turned sharpening on, otherwise 0.
- **Notes:** A non-empty value that is not a number parses as 0, which forces sharpening off.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_RENDER_SCALE`

Lowers the resolution the title renders at before the native Metal upscaler enlarges the image to the output size. For example 0.75 makes the title render at 75% of the width and height it would otherwise use for the chosen quality mode.

- **Values:** A positive number (whitespace trimmed), clamped to 0.35 to 1.0
- **When unset:** 1.0 in the runtime (also for zero, negative or unparsable values). The macbox.sh low-ram and balanced presets set 0.75; the quality preset sets 1.0.
- **Launcher flag:** `--render-scale <value>`
- **Notes:** Works by changing the render resolution reported through the FidelityFX query calls, so it only applies when the native Metal upscaler is in use and the title uses FidelityFX upscaling. The final upscale ratio is kept between 1.0 and 3.0 (MetalFX temporal's limit). Has no effect with MACBOX_FIDELITYFX_NATIVE=1. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/fidelityfx/spatial.rs`

### `MACBOX_UPSCALER_SCALE`

Overrides the upscaler ratio of the selected title-hooks preset: the title's internal render size becomes the output size times this ratio, rounded to a 16-pixel grid, and the title's built-in temporal upscaler mode is routed to its FidelityFX/MetalFX path when the title reports support for it.

- **Values:** A mode name (any letter case): native or dlaa (1.0), ultra-quality (0.77), quality (2/3), balanced (0.58), performance or perf (0.5), ultra-performance (1/3), with `-`, `_` or no separator; or a number from 0.25 to 1.0; `off`, `stock`, `default` or a value that does not parse leave the title's own calculation
- **When unset:** Unset or empty: the `upscaler_scale` of the selected preset in the title-hooks profile, if it has one; otherwise the title's own calculation.
- **Notes:** Only has an effect when MACBOX_TITLE_HOOKS names a matching profile that provides the render-size and upscaler-mode hook sites. A non-empty value that does not parse replaces the preset's ratio with none.
- **Read in:** `apps/gdk-run/src/title_hooks.rs`

## Frame generation

### `MACBOX_FG_AUTO`

Enables frame generation for titles that do their own anti-aliasing and never hand depth and motion vectors to an upscaler: the runtime finds the scene depth and motion-vector render targets by their size and format and snapshots them each frame for the frame interpolator.

- **Values:** Any value other than empty, `0`, `off` or `false` (trimmed) turns it on (documented as `1`)
- **When unset:** Off.
- **Launcher flag:** `--fg-auto` (sets 1 and also turns MACBOX_METALFX_FG on, see the Flags table)
- **Notes:** Metal backend only, and meant to be used together with MACBOX_METALFX_FG=1 (the interpolation itself). It logs `fg auto:` reports of candidate targets after 300 frames and then every 1800 frames so a wrong guess can be diagnosed. UI drawn into the presented image is handled according to MACBOX_FG_AUTO_UI (see [configuration-experimental.md](configuration-experimental.md#frame-generation)). The Metal bridge reads it with the same rule only to word its note when frame generation stays idle for 60 s.
- **Read in:** `crates/gdk-gpu/src/fg_auto.rs`, `tools/macos/metal-bridge.sh`

### `MACBOX_FG_AUTO_DEPTH_REV`

For MACBOX_FG_AUTO, tells the frame interpolator whether the scene depth buffer is reversed (near is 1, far is 0) in the case where the runtime did not see the depth target being cleared.

- **Values:** `0` (normal depth) or `1` (reversed depth), trimmed; anything else counts as unset
- **When unset:** Reversed depth (as `1`) when the depth target's clear was not observed.
- **Notes:** Ignored when a clear of the depth target was seen: a clear value below 0.5 is then taken as reversed depth.
- **Read in:** `crates/gdk-gpu/src/fg_auto.rs`

### `MACBOX_FG_AUTO_MV`

For MACBOX_FG_AUTO, states the units of the title's motion vectors so they can be scaled to pixels: already pixels, fractions of the image, or clip-space units (half the image size, vertical axis flipped); the minus sign reverses their direction.

- **Values:** `px` (also `pixel`, `pixels`) | `uv` | `ndc` (also `clip`), case-insensitive, optionally followed by `,-` (or a trailing `-`) to negate; any other non-empty word is treated as `uv`
- **When unset:** Unset or empty: the Metal bridge calibrates the motion-vector units itself.
- **Notes:** Setting it skips the automatic calibration.
- **Read in:** `crates/gdk-gpu/src/fg_auto.rs`

### `MACBOX_METALFX_FG`

Turns on MetalFX frame generation: the bridge shows an extra, interpolated frame between each two frames the title renders, using the depth and motion data the title hands its temporal upscaler.

- **Values:** Any non-empty value other than 0, false or off (false/off in any letter case) turns it on
- **When unset:** Off in the bridge. The macbox.sh presets balanced, high and quality set 1, low-ram and bench set 0; tools/macos/run.sh sets 0 on Macs with 18 GiB of RAM or less when it is not already set.
- **`run.sh` sets it when unset:** `0` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher flag:** `--fg / --no-fg`; `--fg-auto` also sets it to 1 when neither `--fg`/`--no-fg` nor the environment gives a value, over a preset's 0
- **Notes:** Needs the system frame interpolator (macOS 26 or later and a supported GPU, bridge built with an SDK that has it); otherwise the bridge logs that it falls back. A title that never runs a temporal upscale with depth and motion vectors leaves it idle, and the bridge says so once after 60 s of presented frames; the launcher help says some titles use their upscaler only with --console series-s or another in-title setting.
- **Read in:** `tools/macos/metal-bridge.sh`

## Textures

### `MACBOX_METAL_MAX_TEX_DIM`

Caps the size of streamed block-compressed textures that have more than four mip levels: the largest levels are dropped until width and height fit under the cap, which saves memory at the cost of texture sharpness.

- **Values:** Any unsigned integer (pixels); 0 disables the cap; a non-empty value that is not a number also counts as 0
- **When unset:** Unset or empty: 256 when the GPU's recommended working set is 14 GiB or less, 512 when it is 20 GiB or less, otherwise 0 (no cap). The launcher presets and run.sh usually set an explicit value
- **`run.sh` sets it when unset:** `128` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher flag:** `--max-tex-dim <px>`
- **Notes:** Textures with four or fewer mip levels (such as interface art) and uncompressed textures are never capped. The function's doc comment mentions only the 512 default; the code also has the 256 tier.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_TEXTURE_BACK`

Textures of the named sizes and formats that shaders write on the GPU are copied back into the title's own memory after each command list has run, so that title code reading them on the CPU sees the GPU's results (on the console CPU and GPU share that memory).

- **Values:** Empty, `0` or `off` (off); `1` or `on` (a built-in set of four texture kinds); or a comma list of kinds written `<width>x<height>f<DXGI format number>`, for example `256x256f41,64x64f16`. A list with any malformed entry turns it off with a warning
- **When unset:** Unset in the runtime: off. `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Launcher flag:** `--texback <1|0|spec>`
- **Notes:** Selection is by kind, not by texture: every texture of a named kind that shaders write is copied back whether or not the title reads it (about a megabyte per list for the built-in set, per the module comment). Writes made through views that shaders pick from the descriptor heap themselves are not seen. With it on, textures the title maps for reading are also copied back while recently read (see MACBOX_TEXTURE_BACK_GRACE). The module comment describes the case it fixes as CPU-side read-back of a GPU water simulation.
- **Read in:** `crates/gdk-gpu/src/texback.rs`

### `MACBOX_TEXTURE_DROP`

Overrides the texture-drop value of the selected title-hooks preset. When above 0, the title's function that picks a streaming band (0 to 3) from an object's distance is replaced by one that returns the band lowered by this many steps, never below 0.

- **Values:** An unsigned integer from 0 to 3; anything else is ignored
- **When unset:** The `texture_drop` of the selected preset in the title-hooks profile, else 0 (off).
- **Notes:** Only has an effect when MACBOX_TITLE_HOOKS names a matching profile that provides the `stream_band` hook site. Not established from the code: what a lower band means inside the title (the setting's name suggests lower-resolution streamed textures, but the code only shows the band number being reduced).
- **Read in:** `apps/gdk-run/src/title_hooks.rs`

### `MACBOX_TEXTURE_UNUSED_MB`

Sets an explicit limit on how much memory may be held by textures that nothing currently references but that are kept for reuse; above it they are freed down to half the limit, and they are also aged out after 30 frames (5 under memory pressure).

- **Values:** Any unsigned integer (MiB); 0 or unparseable means no explicit cap
- **When unset:** 0: the limits are derived automatically from the console profile's RAM and the GPU's working-set size. tools/macos/run.sh sets 32 on Macs with 18 GiB of RAM or less
- **`run.sh` sets it when unset:** `32` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

## Memory

### `MACBOX_FAULT_TRACKING`

Turns on write tracking of title memory by page protection: the runtime notices which pages the title wrote and copies only those to the GPU-side copies. When off, the copies take their memory whole every time, which is far more copying.

- **Values:** `1` (on) or `0` (off); any other value is treated as unset
- **When unset:** Unset in the runtime: on, except under Rosetta (x86-64 Wine on macOS without native ARM64 Wine), where it is off. `tools/macos/run.sh` sets 1 on macOS 27 or later and 0 on earlier versions unless already set
- **`run.sh` sets it when unset:** `1` (macOS 27 or later)
- **`run.sh` sets it when unset:** `0` (macOS older than 27)
- **Launcher flag:** `--fault-tracking / --no-fault-tracking`
- **Notes:** The code comment explains the Rosetta default: Rosetta cannot resume some vector stores that fault on a protected page and the process hangs; on macOS 27 the affected stores are rewritten at load time when tracking is on, while earlier Rosetta also stops on a plain 32-byte store across pages. Turning it on under Wine on macOS therefore also patches masked stores in the title's code. run.sh additionally sets MACBOX_NMT_PAGES=1 when this is 1 on the Metal backend. The launcher prints a `fault tracking` line with the state.
- **Read in:** `crates/gdk-gpu/src/watch.rs`, `apps/gdk-run/src/run.rs`, `tools/macos/run.sh`

### `MACBOX_GPU_BUDGET_MB`

Sets the GPU memory budget under which the runtime keeps its host textures: when usage goes over, textures the title has not used recently are freed and recreated from title memory on next use.

- **Values:** A finite number of MB above zero (float, trimmed); anything else is ignored
- **When unset:** The budget the graphics device reports (under D3DMetal about four fifths of the Mac's memory)
- **Notes:** Textures used within the last few frames are never freed for the budget: a code comment reports that on a 16 GB Mac with a 4096 MB budget over half of the freed textures were recreated at once and the picture flickered before that rule. Logged once when set.
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_METAL_BUDGET_GB`

Sets the amount of GPU memory the runtime may allocate for itself before it treats the system as under memory pressure and starts evicting unused textures, trimming staging pools and unpinning idle memory.

- **Values:** A positive number of GiB (decimals allowed); off (any case) or 0 disables the budget; empty or unparseable counts as unset
- **When unset:** Automatic: 70% of the GPU's recommended working-set size, at most 24 GiB; in automatic mode the process's physical footprint reaching the working-set size also counts as pressure
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Read by both the Rust side and the native bridge, which are meant to apply the same rule. Memory that merely wraps the title's own RAM is not counted against the budget. With off/0 the pressure reaction is disabled entirely.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`, `tools/macos/metal-bridge-submit.sh`

### `MACBOX_METAL_LAZY_CPU_WRAPS`

When on, title memory that was committed for CPU use only is not registered with Metal (and so not pinned in RAM) until GPU work first touches it. Off registers it immediately.

- **Values:** 0 | off | false turn it off (surrounding whitespace ignored); any other value or unset leaves it on
- **When unset:** On in the code. tools/macos/run.sh sets 1 on Macs with 18 GiB of RAM or less and 0 on larger ones (Metal backend), unless already set
- **`run.sh` sets it when unset:** `1` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **`run.sh` sets it when unset:** `0` (Metal backend)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** MACBOX_MLOCK_XMEM and the deferred half of MACBOX_SPLIT_WRAPS_MB only act on memory deferred by this switch.
- **Read in:** `crates/gdk-gpu/src/metal/memory.rs`

### `MACBOX_METAL_PHYS_CHUNK_MB`

Sets the largest piece in which the title's physical-page memory allocations are backed by Metal heaps; bigger allocations are split into pieces of this size. Smaller pieces let untouched parts stay out of the memory Metal keeps resident. Chunking is opt-in: an allocation cut into pieces is several Metal buffers instead of one, and memory that crosses a piece boundary no longer has one GPU address range.

- **Values:** A positive unsigned integer (MiB, whitespace trimmed); `0`, empty or a value that does not parse means no chunking
- **When unset:** No chunking: each allocation is one piece unless Metal refuses that size (see Notes). The macbox.sh low-ram preset sets 16.
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Only used when physical pages are backed by Metal heaps (the Metal backend). If a piece cannot be allocated, the code retries with half the size regardless of this setting. The code comment says that with the earlier default of 32 MiB, GPU work stopped completing about two minutes into streaming and the title's watchdog ended the process. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/xmem.rs`

### `MACBOX_METAL_RT_COMPRESS`

Creates plain render-target textures without the extra 'writable from shaders' capability, which lets Apple GPUs keep their lossless render-target compression and so use less memory.

- **Values:** 1 turns it on (exact match); anything else is off
- **When unset:** Off (the launcher presets and run.sh also set 0)
- **`run.sh` sets it when unset:** `0` (Metal backend)
- **Launcher flag:** `--rt-compress / --no-rt-compress`
- **Notes:** RT here means render target, not ray tracing. By default render targets get the capability up front so that a later compute-writable view of the same texture never forces it to be recreated; with this switch on, only textures declared compute-writable and one packed HDR format keep it. Not established from the code: the code does not say what happens when a title later needs a writable view of such a target.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_MLOCK_MAX_MB`

Caps how much memory the bridge will pin in RAM (lock so it cannot be paged out). Once the cap is reached, further memory is left pageable.

- **Values:** A positive integer number of MiB (parsed with strtoull); 0 or a non-number means no extra limit
- **When unset:** No extra limit: the budget is what remains of a cap derived from installed RAM and the system wired-memory limit after the GPU's current allocations.
- **Notes:** It can only lower the budget, never raise it above the built-in cap. The bridge logs once when the cap is reached.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_MLOCK_XMEM`

Pins CPU-only title memory whose Metal registration was deferred into physical RAM, so macOS cannot compress or swap it out.

- **Values:** 1 | on | true turn it on (surrounding whitespace ignored); anything else is off
- **When unset:** Off in the code. tools/macos/run.sh sets 0 on Macs with 18 GiB of RAM or less and 1 on larger ones, unless already set
- **`run.sh` sets it when unset:** `0` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **`run.sh` sets it when unset:** `1`
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** The only place it is consulted is the deferred-registration path, which is skipped when MACBOX_METAL_LAZY_CPU_WRAPS is off; run.sh sets that to 0 on Macs above 18 GiB, so with the launcher defaults this switch has no effect there. Pinning is limited by a free-memory headroom cap in the bridge.
- **Read in:** `crates/gdk-gpu/src/metal/memory.rs`

### `MACBOX_RAM_FREE`

Once free memory has dropped below the MACBOX_RAM_LOW share, the runtime frees unused host textures until this share of the computer's memory would be free again.

- **Values:** A share of the computer's memory as a float from 0 to 0.5 (trimmed); anything else is ignored
- **When unset:** 0.15, or MACBOX_RAM_LOW + 0.05 (capped at 0.5) when only MACBOX_RAM_LOW is set; never below MACBOX_RAM_LOW
- **Notes:** Only acts where the GPU's memory is the computer's own (unified memory, as on Apple silicon; see MACBOX_TEXTURE_TRIM for the case where that is not detected). Free memory is as Wine counts it. With MACBOX_RELEASE_COPIES in its Wine-count mode the same marks also drive the freeing of idle host copies. Logged once when the marks differ from the defaults.
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_RAM_LOW`

Sets how low the free share of the computer's memory must fall before the runtime starts freeing unused host textures (it then frees until the MACBOX_RAM_FREE share is free).

- **Values:** A share of the computer's memory as a float from 0 to 0.5 (trimmed); anything else is ignored
- **When unset:** 0.10
- **Notes:** Only acts where the GPU's memory is the computer's own (unified memory). The code comment says a tenth can be too late on a Mac the title fills: with 24 GB, macOS was already compressing heavily while 14 % still counted as free. 0.5 is the largest accepted value so that room is left for the title itself.
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_SPILL_SHADERS`

The shader bytecode the title hands over is written to a `shader-containers` folder next to the pipeline cache and dropped from memory until a shader actually needs translating. The comment measured about 700 MB saved on an 8 GB Mac, because a title creates far more shaders than it draws with.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off in the runtime; the launchers turn it on for low-memory Macs (see set_by)
- **`run.sh` sets it when unset:** `1` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Only takes effect if the folder can be created. Read when the pipeline cache directory is set up.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`

### `MACBOX_SPLIT_WRAPS_MB`

Registers large blocks of title memory with Metal in pieces of this size instead of as one block, so only the pieces the GPU actually uses need to stay pinned in RAM.

- **Values:** Any unsigned integer (MiB); 0 or unparseable disables; values above 512 are treated as 512 and the size is rounded up to a power of two
- **When unset:** 0 (each memory commit is registered as one piece). tools/macos/run.sh sets 32 on Macs with 18 GiB of RAM or less
- **`run.sh` sets it when unset:** `32` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Only commits larger than one piece and aligned to 64 KiB are split. It also sets the piece size used when deferred CPU-only memory is first touched by the GPU, and, if smaller than 32 MiB, the step size of MACBOX_METAL_LAZY_RESIDENCY.
- **Read in:** `crates/gdk-gpu/src/metal/memory.rs`

### `MACBOX_TEXTURE_TRIM`

When the graphics device reports a GPU memory budget larger than the computer's whole memory, treats GPU memory as the computer's own, so host textures are freed when RAM runs low (MACBOX_RAM_LOW) instead of never.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** The code comment gives the case: under D3DMetal on a 24 GB Mac the device offered 38 GB local against 19 GB non-local, which read as a separate card, nothing was freed and the system swapped. Where the device already reports one budget for both memory segments the switch changes nothing. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_TIGHT_HEAPS`

Switches GPU memory allocation to a memory-saving mode: only small textures (512 KiB or less) share heaps while larger ones get their own allocation that is returned to macOS as soon as it is freed, buffer heaps are 8 MiB instead of 64 MiB, and the runtime does not keep a pool of large 16 MiB upload buffers.

- **Values:** In the bridge a value starting with 1 turns it on. In the Rust runtime any value other than 0 (including an empty one) turns it on. Use 1.
- **When unset:** Off. tools/macos/run.sh sets 1 on Macs with 18 GiB of RAM or less (Metal backend) when it is unset, and the macbox.sh low-ram preset sets 1.
- **`run.sh` sets it when unset:** `1` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** The two readers parse differently: a value such as true turns on only the Rust half. Also makes the bridge flush released resources out of its residency set promptly.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `crates/gdk-gpu/src/metal/texture.rs`

## Performance, shaders and pipelines

### `MACBOX_COMPUTE_BUDGET_MS`

Sets how long per frame, during gameplay (after the first 300 frames), the title may wait for a compute pipeline that is still compiling. Setting it also allows a dispatch to be skipped when that budget runs out, as MACBOX_PIPELINE_SKIP=1 does.

- **Values:** Any unsigned integer (milliseconds, trimmed)
- **When unset:** Unset or not a number: no override; a compute dispatch waits until its pipeline is compiled (up to internal caps of 120 seconds of waiting summed over all threads in a frame and, from frame 300 on, 10 seconds by the clock from the frame's first wait; past either limit the frame's remaining uses are skipped) unless skipping is enabled, in which case built-in budgets of 6 ms or 4 ms apply after frame 300
- **Notes:** During the first 300 frames the budget is a fixed 500 ms regardless. The comment warns that a title runs some passes only once (for example tables computed at load), and a skipped one stays missing for the session. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/make.rs`

### `MACBOX_EFFICIENCY_MODE`

With `1`, the runtime leaves the operating system its default choice about throttling the process's execution speed instead of opting out.

- **Values:** `1` turns it on (exact match); anything else is off
- **When unset:** Off: the process opts out of the operating system's efficiency mode (reduced clock speed or slower cores, for example while unfocused).
- **Notes:** Independently of this switch the process always opts out of timer-resolution throttling and requests 1 ms timers. The setting is made through the Windows process power-throttling API; Not established from the code: what effect that call has under Wine on macOS.
- **Read in:** `crates/gdk-hle/src/runtime.rs`

### `MACBOX_GRAPHICS_BUDGET_MS`

Sets how long per frame, during gameplay (after the first 300 frames), the title may wait for a graphics pipeline (other than full-screen passes) that is still compiling. Setting it also allows a draw to be skipped when that budget runs out, as MACBOX_PIPELINE_SKIP=1 does.

- **Values:** Any unsigned integer (milliseconds, trimmed)
- **When unset:** Unset or not a number: no override; a draw waits until its pipeline is compiled (up to internal caps of 120 seconds of waiting summed over all threads in a frame and, from frame 300 on, 10 seconds by the clock from the frame's first wait; past either limit the frame's remaining uses are skipped) unless skipping is enabled, in which case built-in budgets of 4 ms or 2 ms apply after frame 300
- **Notes:** During the first 300 frames the budget is a fixed 500 ms regardless. Full-screen pass pipelines have their own wait (MACBOX_SCREEN_PASS_WAIT). A skipped draw of a pass that is drawn only once stays missing for the session. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/make.rs`

### `MACBOX_METAL_COMPILER_JOBS`

Caps how many shader and pipeline compile requests the bridge sends to the system Metal compiler service at the same time.

- **Values:** An integer (parsed with strtol), limited to 1..16
- **When unset:** The number of online CPUs minus 2 when there are more than 4 CPUs, otherwise 4; never more than 12.
- **Notes:** The comment says the cap keeps bursts from making the compiler service drop connections, and that pipelines found in the on-disk archive are not throttled. A non-numeric value parses as 0 and becomes 1.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_FAST_IR`

Chooses how much safety instrumentation the Metal shader converter adds to converted shaders. Mode 3 (`nan`) keeps per-load bounds checks but drops loop yielding; mode 4 (`nobounds`) and modes 1 and 2 drop the bounds checks for speed; mode 2 additionally drops the position and NaN-to-zero fix-ups; mode 0 keeps everything.

- **Values:** In the Metal bridge: `nan` or `safe` (mode 3), `nobounds_compute` (mode 3 with per-load checks removed only for compute shaders unless explicitly protected by `MACBOX_METAL_BOUNDS_SHADERS`), `nobounds` (mode 4 on GPUs of family Apple10 or newer or of unknown family, mode 3 on older ones), `nobounds_force` (mode 4 on any GPU), otherwise an integer read with atoi (`0`, `1`, `2`, `3`, `4`; a non-numeric word reads as 0). In the direct Metal-shader emitter (case-insensitive, trimmed): `nobounds`, `1`, `2`, `4`, `fast`, `max` or `aggressive` mean no bounds checks
- **When unset:** Unset or empty: mode 3 in the bridge (bounds checks kept). `tools/macos/run.sh` sets `nobounds` unless already set
- **`run.sh` sets it when unset:** `nobounds`
- **Launcher flag:** `--fast-ir <value>`
- **Notes:** A bridge comment says dropping bounds checks on Apple 7/8/9 GPUs corrupted indirect draw counts and gave a black 3D scene, hence the automatic fall-back of `nobounds` to mode 3 there. The direct Metal-shader emitter decides from the string alone and has no such GPU-family fall-back. Individual compute shaders can keep their bounds checks at any level through MACBOX_METAL_BOUNDS_SHADERS. The value is part of the pipeline pre-build tag, and of the shader-cache key whenever Metal source is made for compute shaders (MACBOX_METAL_DIRECT_MSL=1, MACBOX_SHADER_DUMP_DIR or MACBOX_SHADER_OVERRIDE_DIR on the Metal backend), so changing it then retranslates shaders.
- **Read in:** `tools/macos/metal-bridge.sh`, `crates/gdk-shader/src/emit/bitcode/msl.rs`, `crates/gdk-gpu/src/shader_cache.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_NO_APPNAP`

Controls whether and when the bridge tells macOS not to throttle this process (App Nap) by declaring a latency-critical, user-initiated activity. 0 leaves App Nap alone.

- **Values:** 0, off or false (off/false in any letter case) -> never; unset or empty -> once a game window is attached; any other value -> already when the bridge starts
- **When unset:** App Nap is suppressed from the moment a presentation window is attached.
- **Notes:** The suppression is per process (the comment says the global system setting is never touched) and still allows idle system sleep. The bridge logs a line when it takes effect.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_PAIRED_MAX_VGPRS`

When the 'paired waves' way of translating large compute shaders is enabled, shaders that use more vector registers than this are not translated that way and use the alternative translation instead. Lower values avoid stalls on very large shaders.

- **Values:** An unsigned integer from 0 to 65535 (a count of vector registers a shader uses); 0 means no cap; unparseable values fall back to the default
- **When unset:** 64
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Only applies when paired waves (MACBOX_PAIRED_WAVES) is on and the alternative translation is available. A value other than 64 becomes part of the shader cache key, so changing it retranslates the affected shaders.
- **Read in:** `crates/gdk-shader/src/emit/lockstep.rs`, `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_PAIRED_WAVES`

Compute shaders whose thread groups span several 64-lane console waves run each console wave in one 32-thread host group, each host thread executing two console lanes (n and n+32). Operations that look across lanes are then exact without thread-group barriers or shared-memory hand-overs.

- **Values:** 1 (matched exactly, not trimmed) turns it on; 0 or anything else is off
- **When unset:** Off in the runtime. The launchers fill it in when it is unset: macbox.sh presets use 0 for low-ram and bench and 1 for balanced, high and quality; tools/macos/run.sh on its own exports 0.
- **`run.sh` sets it when unset:** `0`
- **Launcher flag:** `--paired-waves / --no-paired-waves`
- **Notes:** Part of the shader cache key (together with MACBOX_PAIRED_MAX_VGPRS when that is not 64), so changing it re-translates the affected shaders. The comment on the related MACBOX_PAIRED_FIRST switch says pairing costs GPU time, citing one measurement of a frame's GPU time rising from about 30 ms to 49 ms.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_PCORE_QOS`

The threads that submit and present frames are raised once to the highest interactive priority class, so macOS schedules them on performance cores rather than efficiency cores. 0 leaves their priority as it is.

- **Values:** 0, off or false (off/false in any letter case) turn it off; any other value leaves it on
- **When unset:** On.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_PIPELINE_SKIP`

A draw or compute dispatch whose pipeline is not compiled within the frame's wait budget is skipped instead of waited for. This keeps frames short while shaders compile but can leave things missing on screen until the pipeline is ready.

- **Values:** `1` (trimmed) is on; anything else is off
- **When unset:** Off (a draw or dispatch waits until its pipeline is compiled, up to internal caps of 120 seconds of waiting summed over all threads in a frame and, from frame 300 on, 10 seconds by the clock from the frame's first wait; past either limit the frame's remaining uses are skipped)
- **Notes:** Skipping is also turned on, per pipeline kind, by setting MACBOX_GRAPHICS_BUDGET_MS or MACBOX_COMPUTE_BUDGET_MS. The comment warns that a pass the title runs only once (for example tables computed at load) stays missing for the session if skipped. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/make.rs`

### `MACBOX_PIPELINE_WORKERS`

Sets the number of background threads that translate and compile pipelines (other than full-screen passes, which have their own two workers). Fewer workers lowers peak memory use during shader compilation; more workers finish compilation sooner.

- **Values:** A positive integer (trimmed), clamped to the range 1 to 16; `0` or a non-number behaves as unset
- **When unset:** Derived from the CPU count: on the native Metal backend one less than the core count, limited to 2..16, or 2..4 when the GPU working set is 12 GiB or less; on other backends two thirds of the core count, limited to 2..8
- **`run.sh` sets it when unset:** `3` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** The comment gives the reason for the low-memory cap: parallel compiler runs can spike memory by more than 1 GiB. Read once, when the first worker pool is started.
- **Read in:** `crates/gdk-gpu/src/pipeline/make.rs`

### `MACBOX_PROCESS_PRIORITY`

With `normal` or `0`, the runtime does not raise its own process priority. By default it runs above normal so the title's low-priority streaming and audio threads are not starved by other programs on the host.

- **Values:** `normal` or `0` (exact match) keep the inherited priority; anything else (or unset) raises it
- **When unset:** The process is raised to the 'above normal' priority class.
- **Notes:** The result is logged as 'process runs above normal priority'.
- **Read in:** `crates/gdk-hle/src/runtime.rs`

### `MACBOX_SCREEN_PASS_WAIT`

Sets how long, between two presented frames, the title may wait for full-screen pass pipelines that are still compiling; these pipelines also get two compile workers of their own. With `0` they are treated like any other pipeline.

- **Values:** A whole number of seconds (trimmed), capped at 25; `0` disables it; a non-number uses the default
- **When unset:** 15 seconds (tools/macos/run.sh also exports 15 when the variable is not already set)
- **`run.sh` sets it when unset:** `15`
- **Notes:** Once a wait runs out, the draws of those passes are dropped and full-screen passes wait like other pipelines until all queued ones are compiled, after which the long wait applies again. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/screen.rs`

### `MACBOX_TASKPOLICY`

With 0, run.sh starts Wine directly. Otherwise it starts Wine through `taskpolicy -l 0 -t 0`, which the script comment says keeps Wine and title threads on the performance cores and stops macOS from lowering their clock-speed floor while the run is limited by the GPU.

- **Values:** 0 turns it off; unset, empty or any other value leaves it on
- **When unset:** On, when /usr/sbin/taskpolicy exists.
- **Read in:** `tools/macos/run.sh`

### `MACBOX_TEXTURE_WORKERS`

Sets the number of worker threads that read, hash and convert changed textures and that share the parallel buffer copies.

- **Values:** An unsigned integer of 2 or more (trimmed), capped at the number of CPUs; anything else is treated as unset
- **When unset:** Half of the CPUs, at least 1 and at most 8; if that comes to fewer than 2 there are no workers and the work runs on the submitting thread
- **Notes:** Two doc comments in texture.rs still say the default is a quarter of the CPUs, four at most; the rule actually applied (mac_switches.rs `texture_workers`) is half of the CPUs, eight at most. Values 0 and 1 do not disable the workers; they fall back to the default. Logged once when set.
- **Read in:** `crates/gdk-gpu/src/texture.rs`

## Shader cache

### `MACBOX_CACHE_DIR`

Sets the root folder for derived data: prepared executable images (`images`) and the translated shader cache (`shaders`). When MACBOX_METAL_CACHE is not set, the Metal backend also uses this folder for its pipeline cache.

- **Values:** A directory path; an empty value counts as unset
- **When unset:** The `cache_dir` key of the config file if present, else %LOCALAPPDATA%\macbox\cache (or $XDG_CACHE_HOME/macbox/cache, or $HOME/.cache/macbox/cache). macbox.sh always exports it, using $HOME/Library/Caches/macbox-gdk/cache when it is not already set.
- **Launcher flag:** `--cache-dir <dir>`
- **Notes:** The folder must be outside the repository: creating a sub-folder inside it fails the asset-policy check otherwise. The environment variable wins over the config file. tools/macos/run.sh converts a POSIX path to a Wine Z: path. Diagnostics builds also write MACBOX_CRASH_SAVE files here.
- **Read in:** `crates/gdk-core/src/config.rs`, `crates/gdk-gpu/src/metal/mod.rs`, `macbox.sh`

### `MACBOX_METAL_ARCHIVE_WRITE`

With 0, compiled GPU pipelines already in the on-disk Metal pipeline cache are still used, but newly compiled ones are not saved to it.

- **Values:** 0 makes the cache read-only; any other value or unset allows writes
- **When unset:** Writes allowed (tools/macos/run.sh sets 0 when the Wine in use is an installed CrossOver app)
- **`run.sh` sets it when unset:** `0` (Metal backend, when the Wine in use is the one inside an installed CrossOver app)
- **Notes:** The comparison is with the exact string 0. The bridge log shows `(read only: MACBOX_METAL_ARCHIVE_WRITE=0)`. The value is also part of the tag that decides whether a pre-built pipeline list is still valid. Writes are also off whenever MTL_SHADER_VALIDATION is set.
- **Read in:** `crates/gdk-gpu/src/metal/mod.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_METAL_CACHE`

Chooses the folder where the Metal bridge keeps converted shaders and compiled pipeline archives between runs.

- **Values:** A directory path (POSIX, or a Wine Z: path); must be absolute and shorter than 1024 bytes
- **When unset:** Unset or empty: MACBOX_CACHE_DIR is used instead; if that is unset too, pipelines are not cached. The launcher scripts set ~/Library/Caches/macbox-gdk/metal-cache
- **`run.sh` sets it when unset:** ~/Library/Caches/macbox-gdk/metal-cache (Metal backend)
- **Launcher flag:** `--metal-cache <dir>`
- **Notes:** Ignored when MACBOX_METAL_NO_CACHE is set. The bridge creates a sub-folder named for the GPU family and compile settings, and refuses a folder inside the source tree (pipelines are then not cached). tools/macos/prune-cache.sh reads the same variable.
- **Read in:** `crates/gdk-gpu/src/metal/mod.rs`, `tools/macos/prune-cache.sh`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_PREWARM_ALL`

Every pipeline is queued for background translation and compilation as soon as the title creates it, whether or not it is ever used, so the on-disk shader caches can be filled completely before playing.

- **Values:** `1` (exact match, not trimmed) is on; anything else is off
- **When unset:** Off (only pipelines an earlier run actually used, and on the Metal backend single-shader compute pipelines, are started at creation)
- **Launcher flag:** `--prewarm`
- **Notes:** Intended for a dedicated warm-up run (macbox.sh help: run once after a rebuild that changed the shader translator and wait at the title screen until compilation finishes), not for normal play. The Metal bridge reads it too (exactly `1`): a prewarm run moves a warm Metal 3 pipeline cache to Metal 4 instead of keeping it (see MACBOX_METAL_MTL4_COMPILER). Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/make.rs`, `tools/macos/metal-bridge.sh`

### `MACBOX_PREWARM_TIMEOUT`

Sets how long tools/macos/prewarm.sh waits for the title to finish creating and compiling its pipelines before it stops the run and reports a timeout.

- **Values:** A positive whole number of seconds (digits only)
- **When unset:** 600
- **Notes:** A value that is not a positive whole number makes the script exit with an error before launching. On timeout the script exits with status 1 and warns that the caches may be incomplete.
- **Read in:** `tools/macos/prewarm.sh`

### `MACBOX_PRUNE_CACHE`

At launch, also cleans the Metal pipeline cache folder (MACBOX_METAL_CACHE, default $HOME/Library/Caches/macbox-gdk/metal-cache): cache variant folders not modified for more than 7 days are deleted, except the most recently modified one, and leftover `*.tmp.*` files older than 10 minutes are removed.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off: only stale GPU-archiver scratch folders are removed at launch; the Metal cache folder is left alone.
- **Notes:** The script and run.sh warn that other Wine/Metal processes can share these folders and that timestamps do not prove a cache is unused, so this should only be requested while other users of the cache are stopped. MACBOX_SKIP_CACHE_PRUNE=1 overrides it. tools/macos/run.sh runs the script before every launch.
- **Read in:** `tools/macos/prune-cache.sh`

### `MACBOX_SHADER_CACHE_PRUNE`

When the shader cache is opened, a background thread deletes old shader-cache folders left by other builds of the translator: it keeps the current one, the three most recently modified others, and any modified within the last 7 days. `0` disables this clean-up.

- **Values:** `0` turns pruning off; unset or any other value leaves it on
- **When unset:** On
- **Notes:** Only sibling folders whose names are 16 lowercase hex digits are considered.
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_SKIP_CACHE_PRUNE`

Makes tools/macos/prune-cache.sh exit at once, so nothing is cleaned at launch: neither the default removal of GPU-archiver scratch folders older than one minute in the per-user macOS cache folder, nor the opt-in Metal cache pruning.

- **Values:** 1 turns the skip on; anything else is off
- **When unset:** Off: the launch-time cleanup runs.
- **Notes:** Wins over MACBOX_PRUNE_CACHE=1.
- **Read in:** `tools/macos/prune-cache.sh`

## Ray tracing

### `MACBOX_METAL_HW_RT`

Makes the runtime intercept the title's calls to the console's ray-tracing structure builder library and build matching Metal hardware ray-tracing structures alongside the originals. On its own this only shadows the builds; shaders keep using the software traversal unless MACBOX_METAL_HW_RT_SHADERS is also on.

- **Values:** 1 or true (true case-insensitive) turns it on; anything else is off
- **When unset:** Off (every macbox.sh preset also sets 0)
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Opt-in everywhere. A comment in tools/macos/run.sh records that on an M3 Max it made one scene's compute about 3.4 times slower, while an M4 measured a small gain.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`, `crates/gdk-shader/src/emit/sites.rs`

### `MACBOX_METAL_RT_BLAS_MAX_MB`

Sets the memory limit for the hardware ray-tracing geometry structures kept alive at once; above it the oldest unused ones are discarded until usage is back to about 80% of the limit.

- **Values:** An unsigned integer of at least 64 (MiB); smaller or unparseable values are ignored
- **When unset:** Depends on the GPU's recommended working set: 3 GiB at 32 GiB or more, 1.5 GiB at 20 GiB or more, otherwise 768 MiB
- **Notes:** Only matters when hardware ray tracing (MACBOX_METAL_HW_RT) is on.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`

## Input

### `MACBOX_HID_PADS`

With `0`, the runtime stops reading DualSense controllers directly over HID. By default, a controller slot in which the standard gamepad interface (XInput) finds no pad takes the next DualSense found this way, which matters when Wine lists such a pad only as a plain HID device.

- **Values:** `0` turns it off (exact match); any other value (or unset) leaves it on
- **When unset:** On.
- **Notes:** The module comment says pads read this way have no rumble and the PS button is not passed on. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_hid.rs`

### `MACBOX_HOST_PADS`

With `0`, every controller slot is reported empty, so the title only sees the stand-in gamepad driven by the keyboard (and mouse and scripted keys).

- **Values:** `0` turns host pads off (exact match); any other value (or unset) leaves them on
- **When unset:** On: connected controllers are passed to the title.
- **Notes:** The comment gives benchmark runs as the reason: a controller waking up over Bluetooth took over from the scripted keys and paused the title. The check is the first thing in the pad read, so it applies to natively read controllers, XInput and HID pads alike. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

### `MACBOX_INPUT_LATCH`

Keeps short button presses from being lost when the title reads the controller only a few times a second: a press or release that happened between two readings is shown in the next reading. Triggers show their highest value since the last reading; sticks show the latest value.

- **Values:** Any value other than empty, `0` or `off` (whitespace trimmed) turns it on
- **When unset:** Off in the runtime; tools/macos/run.sh sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Applies to host controllers and to the keyboard's stand-in gamepad. Readings taken within 15 ms of each other agree, and the latch lets go after 2 seconds without a reading so no button stays stuck.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

### `MACBOX_INPUT_REFOCUS`

When the title's window regains focus, keys that are already reported as held are ignored until they are seen released. This stops keys from appearing stuck after switching apps (for example Cmd after Cmd-Tab).

- **Values:** Any value other than empty, `0` or `off` (whitespace trimmed) turns it on
- **When unset:** Off in the runtime; tools/macos/run.sh sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** The module comment explains the cause: Wine's macOS driver only delivers a key's release while the app is active, so a key let go in another app stays reported as down until pressed again.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

### `MACBOX_KEYMAP`

Chooses which keyboard keys drive the stand-in gamepad. `pc`: WASD is the left stick (Left Alt walks), Shift/Enter = A, Space = X, F = Y, R/Backspace = B, Tab = left shoulder, Q/E = right shoulder, Ctrl/C and Z = stick clicks, Esc/P = Menu, arrows = D-pad, with triggers on the mouse buttons. Legacy: WASD left stick, IJKL right stick, Z and C triggers, Enter/Space = A, Esc/Backspace = B, Tab = Menu.

- **Values:** `pc` (case-insensitive, whitespace trimmed) selects the PC layout; any other value, including `legacy`, selects the legacy layout
- **When unset:** Legacy layout in the runtime; tools/macos/run.sh sets `pc` unless already set.
- **`run.sh` sets it when unset:** `pc`
- **Launcher flag:** `--keymap <pc|legacy>`
- **Notes:** The PC layout also turns on the keyboard steering ramp unless MACBOX_STEER_RAMP turns it off. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

### `MACBOX_MOUSE_DEADZONE`

Sets the minimum right-stick deflection produced as soon as the mouse moves, so that small aiming movements get past the title's own stick dead zone. Higher values make slow mouse movement register more strongly.

- **Values:** A non-negative number (whitespace trimmed), clamped to 0 to 0.45
- **When unset:** 0.16 (also used for negative or unparsable values).
- **Launcher flag:** `--mouse-deadzone <float>`
- **Notes:** Only relevant while mouse-to-gamepad look is on (MACBOX_MOUSE_PAD). Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

### `MACBOX_MOUSE_PAD`

Controls mouse-to-gamepad look: clicking the game window captures the cursor, mouse movement drives the gamepad's right stick, left/right buttons are the right/left triggers, the middle button is the right-stick click and the scroll wheel is the shoulder buttons. F8 or Option+Esc releases the cursor. Turning it off disables all of this.

- **Values:** `0`, `off` or `false` turn it off; anything else (or unset) leaves it on
- **When unset:** On.
- **Notes:** Read both by the Rust input code (value trimmed) and by the Metal bridge's native cursor capture (exact string compare, no trimming). The bridge comment adds that Cmd shortcuts, system overlays, trackpad gestures, Space switches and losing focus also release the capture.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`, `tools/macos/metal-bridge.sh`

### `MACBOX_MOUSE_SENS`

Scales how far the gamepad's right stick is pushed for a given mouse speed when the mouse is used to look around.

- **Values:** A positive number (whitespace trimmed), used as a multiplier clamped to 0.1 to 8.0; values below 0.1 are treated as old-style values and divided by 0.025 first
- **When unset:** 1.0 (also used for zero, negative or unparsable values).
- **Launcher flag:** `--mouse-sens <float>`
- **Notes:** At 1.0, a mouse speed of 700 pixels per second gives full stick deflection. Only relevant while mouse-to-gamepad look is on (MACBOX_MOUSE_PAD). Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

### `MACBOX_ONE_PAD`

The title sees exactly one gamepad that is always connected, fed by the keyboard, the scripted keys and every connected controller together (all buttons, and for each stick axis and trigger whichever input is pushed furthest). The title's rumble goes to every connected controller.

- **Values:** Any value other than empty, `0` or `off` (whitespace trimmed) turns it on
- **When unset:** Off: each connected controller is its own device, next to the keyboard's stand-in gamepad.
- **Launcher flag:** `--one-pad` (sets 1; there is no flag to turn it off)
- **Notes:** The module comment gives the reason: a title that keeps to the pad it started with reported the controller as disconnected when a real controller was switched on and the stand-in went away. Read when the input hub starts.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

### `MACBOX_PAD_EFFECTS`

With an off value, the title's extra controller effects (adaptive trigger resistance and vibration, and the controller's light colour) are not passed on to the host's controller. The two rumble motors are not affected.

- **Values:** `0`, `off` or `false` (surrounding spaces ignored) turn it off; unset or anything else leaves it on
- **When unset:** On, when the title-hooks profile has a `[pad_effects]` section; without that section there is nothing to pass on.
- **Notes:** Needs MACBOX_TITLE_HOOKS with a matching profile that names where the title hands over these effects; the hook is refused (with a warning) if the profile's slot does not hold the expected function.
- **Read in:** `apps/gdk-run/src/pad_effects.rs`

### `MACBOX_PAD_RUMBLE_FLOOR`

Core Haptics maps a nonzero motor speed x to floor + (1 − floor) × x. Zero still stops the motor. The default floor is 0.10 on DualSense and 0 elsewhere. Set a value from 0 to 0.5. Zero disables the floor.

- **Read in** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_PAD_USB_RUMBLE`

Set to `0` or `off` to disable USB HID rumble for wired Xbox controllers. By default supported devices use HID with Core Haptics as fallback. See [controller matching limits](macos.md#controllers--keyboardmouse).

- **Read in** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_PAD_AUDIO_HAPTICS`

With `0` or `off`, a DualSense on a USB cable takes the title's rumble through Core Haptics, as every other controller does. By default the two motors play as tones on the pad's haptic audio channels instead (the third and fourth output channel of the pad's USB audio device; the speaker and headphone channels stay silent).

- **Values:** `0` or `off` (exactly) turn it off; anything else (or unset) leaves it on
- **When unset:** On for a wired DualSense or DualSense Edge that can be told apart from every other connected DualSense; any other controller is not affected.
- **Notes:** Wired only: over Bluetooth the pad has no audio device. Core Haptics turns the pad's audio haptics off, so a pad in this mode never gets a Core Haptics engine, and the bridge sends it an output report with every enable bit clear, which turns audio haptics back on (again every 2 s). The strong motor plays at 55 Hz on the left, the weak one at 120 Hz on the right, with the floor of MACBOX_PAD_RUMBLE_FLOOR (default 0.10). If two DualSense pads are connected, no audio device with four output channels is found for the pad, or setting up the audio output or the report fails, the slot uses Core Haptics and the log says why. Read once per process. Checked by tools/macos/tests/pad-audio-haptics.sh.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_PAD_RUMBLE`

With `0` or `off`, the rumble (vibration) the title asks for is dropped and never sent to any controller.

- **Values:** `0` or `off` (whitespace trimmed) turn rumble off; anything else (or unset) leaves it on
- **When unset:** On: the title's rumble is sent to the controller, natively where the Metal backend reads the pad, else through XInput.
- **Notes:** The module comment explains why one might turn it off: on the SDL path a rumble write that blocks can stop the pad's input with no disconnect. It adds that SDL still writes to the pad at open, and that `SDL_JOYSTICK_HIDAPI_PS4_RUMBLE=0` in the environment keeps a freshly connected pad out of the mode that sends keep-alive writes. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

### `MACBOX_STEER_RAMP`

When on, holding a keyboard steering key moves the left stick's horizontal axis smoothly (about 110 ms to full, about 60 ms back to centre) instead of jumping straight to full deflection. Turning it off restores the instant jump.

- **Values:** `0`, `off` or `false` (whitespace trimmed) turn it off; anything else (or unset) leaves it on
- **When unset:** On, but only with the PC keyboard layout (MACBOX_KEYMAP=pc); with the legacy layout there is no ramp.
- **Launcher flag:** `--steer-ramp / --no-steer-ramp`
- **Notes:** Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/gameinput.rs`

### `MACBOX_STICK_DEADZONE`

Controller sticks within that share of full travel from the centre read as exactly centred, and the remaining travel is rescaled to the full range. This hides the small off-centre drift of a stick at rest, more so on a worn controller.

- **Values:** A number from 0 up to but not including 0.9 (a share of full stick travel, for example 0.15; whitespace trimmed); empty, `0` or `off` mean none
- **When unset:** No extra dead zone.
- **Notes:** A round dead zone per stick, applied to host controllers before the title's own dead zone. A value outside the range or one that does not parse is ignored with a warning.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

## Audio

### `MACBOX_AUDIO_FOLLOW_DEFAULT`

With 0, the patched Wine audio driver keeps each playback stream pinned to the output device that was active when the stream started, as stock Wine does, instead of following the macOS default output when it changes (for example when headphones are connected mid-session).

- **Values:** 0 turns it off; unset or any other value leaves it on
- **When unset:** On: playback streams opened on the current macOS default output device follow later changes of that default.
- **Notes:** Read with getenv inside Wine's CoreAudio driver, so it only exists in a Wine built with this patch; the patch says it is applied by tools/macos/build-crossover-wine.sh (the ARM64 Wine build uses a different patch folder and no occurrence of the name was found there). Streams explicitly opened on a non-default output device stay pinned either way; capture streams are not affected.
- **Read in:** `tools/macos/patches/coreaudio-follow-default-output.patch`

### `MACBOX_DSP_GAIN`

Sets the factor that the computed DSP convolution output (reverb and in-world sound sources routed through the DSP) is scaled by, i.e. how loud those sounds are relative to the rest of the mix.

- **Values:** Any floating-point number (whitespace trimmed)
- **When unset:** 2.0 (also used when the value does not parse).
- **Notes:** The comment says the real hardware's scaling is unknown and the default of 2 was chosen by ear. The value is not range-checked. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/dsp.rs`

### `MACBOX_MUTE`

Makes the title play silence, for automated runs. Audio streams, clocks and buffer pacing keep working exactly as without it; only the data is replaced by silence.

- **Values:** `1`, `true`, `on` or `yes` (case-insensitive, whitespace trimmed) turn it on; anything else is off
- **When unset:** Off: the title's audio is played.
- **Launcher flag:** `--mute`
- **Notes:** The module comment explains the session volume is deliberately not used, because under Wine muting a session would silence the whole Mac and leave it so after the run. Set up before the title starts, waiting up to 5 seconds; a failure is only logged at debug level and never stops the run.
- **Read in:** `crates/gdk-hle/src/modules/audio/mute.rs`

## Storage, paths and configuration

### `MACBOX_BCPACK_TABLES`

Makes the runtime load the constant tables of the BCPack texture compression format from this file instead of the built-in ones; they are needed to decompress BCPack data a title reads through DirectStorage. Two ignored tests also require it to name the table file they decode with.

- **Values:** A file path; an empty value counts as unset in the runtime
- **When unset:** The runtime uses the constant tables built into the gdk-formats crate.
- **Notes:** The tables are parsed once per process. If the file cannot be read or parsed, every BCPack request fails (one warning, then debug-level messages). tools/macos/run.sh converts a POSIX path in it to a Wine Z: path. macbox.example.toml calls it optional and environment-only (no config-file key).
- **Read in:** `crates/gdk-hle/src/modules/dstorage.rs`, `crates/gdk-formats/src/bcpack.rs`, `crates/gdk-formats/tests/gdk_bcpack.rs`

### `MACBOX_CONFIG`

Names the config file that supplies game_dir, cache_dir, data_dir, test_titles and fidelityfx_dir when the matching environment variables are not set.

- **Values:** A file path (a TOML file with a [paths] table); an empty value counts as unset
- **When unset:** `macbox.toml` in the current directory is read if it exists; otherwise no config file is used.
- **Launcher flag:** `--config <file>`
- **Notes:** If it names a file that does not exist, loading the configuration fails with an error (a missing default macbox.toml is not an error). Unknown keys in the file are rejected. tools/macos/run.sh converts a POSIX path to a Wine Z: path.
- **Read in:** `crates/gdk-core/src/config.rs`

### `MACBOX_DATA_DIR`

Sets where the things a title writes and must keep are stored: each title gets `<data>/<title id>/storage` (its persistent storage), `<data>/<title id>/temp` (its temporary drive) and a `crashes.log`. If `<data>/shaders` exists and MACBOX_SHADER_OVERRIDE_DIR is not set, that folder is also used as the shader override directory.

- **Values:** A directory path; an empty value counts as unset
- **When unset:** The `data_dir` key of the config file if present, else %LOCALAPPDATA%\macbox\data (or $XDG_CACHE_HOME/macbox/data, or $HOME/.cache/macbox/data).
- **Launcher flag:** `--data-dir <dir>`
- **Notes:** Must be outside the repository (asset-policy check when sub-folders are created). The environment variable wins over the config file. tools/macos/run.sh converts a POSIX path to a Wine Z: path. bench-scenes.sh uses it as the default for its required --data-dir and copies a scene's saved data over it before every run.
- **Read in:** `crates/gdk-core/src/config.rs`, `crates/gdk-gpu/src/pipeline/metal.rs`, `tools/macos/bench-scenes.sh`

### `MACBOX_DSTORAGE_WORKERS`

Sets how many DirectStorage worker threads read and decompress the title's files in parallel. The comment suggests more workers for storage with a long wait per read, such as a network share.

- **Values:** An integer from 1 to 256 (whitespace trimmed)
- **When unset:** In the runtime: one worker per logical CPU core (4 if that cannot be determined); also used for unparsable or out-of-range values. tools/macos/run.sh sets 6, or 3 on Macs with 18 GiB of RAM or less when the Metal backend is used; the macbox.sh low-ram preset sets 3.
- **`run.sh` sets it when unset:** `3` (Metal backend, on a Mac with 18 GiB of RAM or less)
- **`run.sh` sets it when unset:** `6`
- **Launcher flag:** `--dstorage-workers <N>`
- **Notes:** The started count is logged as 'dstorage: workers'. Read once, when the first DirectStorage queue work starts.
- **Read in:** `crates/gdk-hle/src/modules/dstorage.rs`

### `MACBOX_GAME_DIR`

Names the folder of the user's title files that the `census`, `shader-info` and `translate` subcommands scan when no path is given on the command line. `config` prints it and checks it against the asset policy.

- **Values:** A directory path; an empty value counts as unset
- **When unset:** The `game_dir` key of the config file if present, else not set.
- **Launcher flag:** `--game-dir <dir>`
- **Notes:** The environment variable wins over the config file. Running a title does not use it (the executable path is given on the command line). tools/macos/run.sh converts a POSIX path to a Wine Z: path. `config` reports a policy violation if the folder is inside the repository.
- **Read in:** `crates/gdk-core/src/config.rs`

### `MACBOX_PACKAGE_OVERLAY`

Layers a read-only folder in front of the title's package drive (G:): when the title opens a file whose relative path also exists in the overlay folder, the overlay's copy is used; everything else comes from the package folder.

- **Values:** A directory path; an empty value counts as unset
- **When unset:** The title sees only its own package folder as drive G:.
- **Notes:** The start-up output prints `package overlay <dir>` when active. It is not in the list of path variables that tools/macos/run.sh converts from POSIX to Wine Z: paths. Not established from the code: whether a plain POSIX path works under Wine without that conversion.
- **Read in:** `apps/gdk-run/src/run.rs`

## Title options and plugins

### `MACBOX_HOME_DIR`

Names the user's MacBox folder whose `plugins/*.dll` and `titles/<title id>/plugins/*.dll` are loaded as user plugins. It is only used when MACBOX_PLUGINS_DIR is not set.

- **Values:** A directory path; ignored if empty or not an existing directory
- **When unset:** The plugin loader falls back to `%USERPROFILE%\macbox` (or `$HOME/macbox`) if that directory exists; otherwise no plugins are loaded.
- **Notes:** The folder must be outside the repository or plugin loading is skipped. tools/macos/run.sh converts a POSIX path to a Wine Z: path. MACBOX_PLUGINS=0 disables plugin loading altogether.
- **Read in:** `apps/gdk-run/src/plugins.rs`, `tools/macos/run.sh`

### `MACBOX_LOD_SCALE`

Overrides the level-of-detail scale of the selected title-hooks preset. The number is written into the settings field the profile names and into a global value in the title's data, and it is written back whenever the title overwrites it.

- **Values:** A decimal number from 0.1 to 4.0; anything else is ignored
- **When unset:** The `lod_scale` of the selected preset in the title-hooks profile, if it has one; otherwise the title's own value is left alone.
- **Notes:** Only has an effect when MACBOX_TITLE_HOOKS names a matching profile that provides `lod_scale_rva` and/or `lod_scale_field_offset`. If the profile has no hook to hold the value, a background thread rewrites it every 500 ms. Not established from the code: whether a larger number means more or less geometric detail; the code only stores the value.
- **Read in:** `apps/gdk-run/src/title_hooks.rs`

### `MACBOX_PLUGINS`

With an off value, no user plugin DLLs are searched for or loaded, and the start-up output prints `plugins disabled`.

- **Values:** `0`, `off`, `false` or `no` (any letter case, surrounding spaces ignored) turn plugins off; unset or anything else leaves them on
- **When unset:** On: plugin DLLs found in the user's plugin folders are loaded.
- **Notes:** Plugins are only loaded when a title is executed. See MACBOX_PLUGINS_DIR and MACBOX_HOME_DIR for where they are looked up.
- **Read in:** `apps/gdk-run/src/plugins.rs`

### `MACBOX_PLUGINS_DIR`

Sets the root folder for user plugins. Every `plugins/*.dll` under it is loaded for all titles, then every `titles/<8-digit hex title id>/plugins/*.dll` for the running title, each group in file-name order.

- **Values:** A directory path; an empty value counts as unset
- **When unset:** MACBOX_HOME_DIR is used if it names an existing directory, else `%USERPROFILE%\macbox` (or `$HOME/macbox`) if it exists, else no plugins are loaded.
- **Notes:** Takes precedence over MACBOX_HOME_DIR and is used as given, without checking that it exists. A root inside the repository is refused and plugin loading is skipped. tools/macos/run.sh converts a POSIX path to a Wine Z: path.
- **Read in:** `apps/gdk-run/src/plugins.rs`

### `MACBOX_TITLE_ARGV`

With `1`, the title's program arguments are its own executable path followed by the arguments given after `--`, instead of the runtime's whole command line. For a title that reads a switch from its first argument.

- **Values:** `1` turns it on (exact match); anything else is off
- **When unset:** Off: the title sees the runtime's own command line, so its first argument is `run`.
- **Notes:** Described in the code as opt-in. The arguments used are logged as 'the title's argv'.
- **Read in:** `apps/gdk-run/src/main.rs`

### `MACBOX_TITLE_HOOKS`

Loads an external profile for one specific build of a title and installs the run-time hooks and graphics-setting overrides it describes (output resolution, upscaler render scale, frame rate, texture and level-of-detail settings, controller effects) before the title starts.

- **Values:** A file path to a TOML profile; unset, empty, `0`, `off` or `false` mean off
- **When unset:** Off: no title-specific hooks are installed.
- **Notes:** The profile is skipped with a warning if it cannot be read or parsed, or if the BLAKE3 hash it names does not match the executable; each hook site's first bytes are also checked before it is patched. The profile is kept outside the repository. tools/macos/run.sh converts a POSIX path to a Wine Z: path. MACBOX_TITLE_PRESET selects a preset within the profile or turns everything off.
- **Read in:** `apps/gdk-run/src/title_hooks.rs`

### `MACBOX_TITLE_PRESET`

Chooses which named group of settings from the MACBOX_TITLE_HOOKS profile is applied. An off value disables the whole profile, including its hooks.

- **Values:** The name of a preset defined in the profile, or `off`, `0`, `false`, `none` (surrounding spaces ignored) to disable all title hooks
- **When unset:** Unset or empty: the profile's `default_preset`, else the preset named `perf`.
- **Notes:** Only read when MACBOX_TITLE_HOOKS is set. If the named preset is not in the profile, a warning is logged and empty defaults are used (the hooks are still installed). MACBOX_OUTPUT_RES, MACBOX_UPSCALER_SCALE, MACBOX_FRAME_RATE, MACBOX_TEXTURE_DROP and MACBOX_LOD_SCALE override single values of the chosen preset.
- **Read in:** `apps/gdk-run/src/title_hooks.rs`
