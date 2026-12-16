# Configuration reference: experimental and internal switches

Switches that change how the runtime translates shaders, tracks memory or submits GPU work. Most are opt-in trials, A/B switches or kill switches for one fix, kept for developers; many are already turned on by `tools/macos/run.sh`, and turning them off can bring back the problem they fix. Change them only when you are testing that specific behaviour.

The everyday settings and the launcher flags are in [configuration.md](configuration.md); logging and profiling are in [configuration-diagnostics.md](configuration-diagnostics.md).

Sections:

- [Shaders](#shaders) (41)
- [Compute](#compute) (30)
- [Memory](#memory) (41)
- [Textures](#textures) (27)
- [Descriptors](#descriptors) (17)
- [Frame generation](#frame-generation) (17)
- [Upscaling](#upscaling) (4)
- [Display](#display) (4)
- [Rendering](#rendering) (3)
- [Mesh shaders](#mesh-shaders) (2)
- [Ray tracing](#ray-tracing) (13)
- [Submission](#submission) (6)
- [Asynchronous submission](#asynchronous-submission) (15)
- [Performance](#performance) (8)
- [Shader cache](#shader-cache) (4)
- [Storage](#storage) (4)
- [Audio](#audio) (6)
- [Input](#input) (2)
- [CPU compatibility](#cpu-compatibility) (8)
- [A/B comparison](#ab-comparison) (2)

- [Set by the scripts and the runtime](#set-by-the-scripts-and-the-runtime) (6)
- [Tests and benchmarks](#tests-and-benchmarks) (57)
- [Names that are not variables](#names-that-are-not-variables) (21)

## Shaders

### `MACBOX_AGX_FAST_VALU`

Selects extra floating-point shortcuts in translated shaders for Apple GPUs. 1 relies on the GPU's own handling of denormal numbers, uses min/max forms that ignore the sign of zero and tracks which values are known to be finite; 2 additionally translates the console's legacy multiply without its zero guards, except near values that may be infinite or NaN.

- **Values:** 1 or 2 (surrounding whitespace trimmed); any other value is 0 (off)
- **When unset:** 0 (off). It is also forced to 0 whenever MACBOX_FAST_FP is off, whatever this variable says.
- **Notes:** The doc comment says it is opt-in until a compute GPU regression observed in-world with mode 1 is isolated. Only acts when MACBOX_FAST_FP is on. Part of the shader cache key, so changing it re-translates shaders.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_ATOMIC_LOCKS`

Controls whether translated shaders perform 64-bit atomic operations on images under software locks instead of relying on the host's own atomics.

- **Values:** `0` (off) or `1` (on); any other value is treated as unset
- **When unset:** Depends on the host: on when running under Wine, except on the native Metal backend with a GPU of family Apple9 or newer (which has hardware atomics on the needed texture format); off outside Wine
- **Notes:** The code comment says D3DMetal under Wine claims to support these atomics but leaves the texels untouched, hence the default. Changes shader translation, so translations with and without it are separate shader-cache entries.
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_ATOMIC_LOCK_ROUNDS`

With the atomic locks on, the threads of a shader wave first try the locks together in rounds before the ones still waiting take turns; `0` goes back to taking turns only.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On wherever the atomic locks (MACBOX_ATOMIC_LOCKS) are on; never on without them
- **Notes:** A kill switch: the code comment reports the rounds cut a heavy frame from 7.9 s to 2.5 s, 5.29 s to 0.71 s and 2.9 s to 0.88 s on three Apple silicon machines and left no GPU resets. Changes shader translation (separate shader-cache entries).
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_ATOMIC_LOCK_WRITERS`

Controls which shader lanes skip the lock loop that emulates 64-bit atomic image operations. `helpers` lets only the helper lanes of pixel shaders (whose writes the host drops anyway) skip it; `1` also lets lanes skip it whose unsigned-maximum value cannot change the stored texel; `0` makes every lane take the lock.

- **Values:** 0 | helpers | 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** Under Wine both parts are on (as with 1); elsewhere both are off. It only acts where 64-bit image atomics are emulated with locks at all (MACBOX_ATOMIC_LOCKS rule: by default under Wine on D3DMetal, or on native Metal GPUs without hardware atomics for that texture format).
- **Notes:** Each part is in the shader cache key. Under Wine is detected by ntdll exporting wine_get_version.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_ATOMIC_UMAX`

With the atomic lock rounds on, a 64-bit atomic unsigned-maximum first reduces the values of all shader threads in a wave that target the same texel to their maximum, so only one of them takes the lock.

- **Values:** `1` turns it on; anything else is off
- **When unset:** Off
- **Notes:** Only has an effect when MACBOX_ATOMIC_LOCK_ROUNDS (and so the atomic locks) are on. The code comment calls it opt-in while it is being measured. Changes shader translation (separate shader-cache entries).
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_BIAS_AS_GRADIENTS`

Controls whether texture samples with a level-of-detail bias in compute shaders are rewritten as samples with explicitly scaled gradients.

- **Values:** `0` (off) or `1` (on); any other value is treated as unset
- **When unset:** On under Wine when the native Metal backend is not used (the D3D12/D3DMetal path); off on the native Metal backend and outside Wine
- **Notes:** The code comment says D3DMetal ignores the bias in compute shaders (hence on there), while on native Metal the converter supports the bias directly and the rewrite breaks compute threads that are not in quads and cube-map face edges. Changes shader translation (separate shader-cache entries).
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_COALESCE_READ_MISSES`

When a translated shader reads title memory the host has no copy of yet (a read miss), it records the miss in one per-thread slot that is written out once before the shader returns, instead of an atomic write at every read site. This removes rarely taken branches and memory writes from inner loops while the host still learns which pages it needs.

- **Values:** 0 or 1 (whitespace trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **Notes:** First miss wins; per the emitter comment, misses in the first block (entry below 4096) are ignored. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_CODE_TABLE_LOADS`

When a shader builds a buffer descriptor around a constant table embedded in its own code and loads from it, the translation reads the table's values (0 past its end). Without it such a load is a missing value, which the comments say can leave a program running without its table (the example given is a display lookup table of a single value).

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off
- **`run.sh` sets it when unset:** `1`
- **Notes:** Programs that contain such a load are logged once when translated, whether or not the switch is on (crates/gdk-gpu/src/pipeline.rs). Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_CROSS_PAGE_READS`

A shader read of title memory wider than 4 bytes that runs over the end of a 64 KiB page also looks up the next page and reads the part that lies there from that page's host copy. Without it those bytes are read through the first page's copy and come back as 0 where the next page belongs to a different copy.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_DESCRIPTOR_AS_DATA`

A shader that reads the raw words of a resource descriptor as plain numbers is translated so that those numbers come from the descriptor's source, instead of the shader being refused; the host also fills in a buffer's record count for such reads.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Unset in the runtime: off. `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** Changes shader translation, so the shader cache keys on it (a test in shader_cache.rs asserts this). The offline `translate` tool prints a line when it is on. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_EARLY_DEPTH`

Pixel shaders whose console state asks for the depth test before shading are translated with the early depth-stencil flag, so fragments that fail the depth test never run the shader.

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** On under Wine (detected by ntdll exporting wine_get_version), off otherwise
- **Notes:** The translation differs, so the shader cache keys on it. The resolved state is logged once at info level.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_F16_HOST`

16-bit float results in translated shaders use the host GPU's own 32-to-16-bit float conversion (and a 32-bit fused multiply-add in place of the fused 16-bit one) instead of a much longer exact emulation in integer code. Shorter shaders, but results only match where the host rounds to nearest even and keeps 16-bit denormals.

- **Values:** 1 (every shader) | 0 or empty (off) | a comma-separated list of 16-hex-digit shader hashes (only those shaders); whitespace trimmed, hashes case-insensitive. Any other value, or a list with a malformed entry, is off.
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds of the GPU crate.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Hashes are the first 16 hex digits of the Blake3 hash of the shader container. MACBOX_F16_HOST_DENY excludes shaders. For a linked mesh+pixel pair, listing either stage enables both. Even on a conforming host a fused multiply-add can differ by one 16-bit float step. Part of the shader cache key. In the shader crate's own test builds, the exact value 1 forces the switch on for every translation (and some comparisons are skipped). The doc comment says a measurement on one Apple GPU found D3DMetal's conversion truncating, 'so the switch is not exact here and must stay off by default', yet the code default is on under native Metal and run.sh exports 1; Not established from the code: whether that comment is stale or applies only to the D3DMetal route.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`, `crates/gdk-shader/src/emit/lower/host16.rs`

### `MACBOX_F16_HOST_DENY`

Excludes the listed shaders from the host 16-bit float conversion that MACBOX_F16_HOST enables, so those shaders keep the exact emulation.

- **Values:** A comma-separated list of 16-hex-digit shader hashes (whitespace trimmed, case-insensitive); malformed entries are silently dropped
- **When unset:** Empty: no shader is excluded
- **Notes:** Only has an effect when MACBOX_F16_HOST is on (explicitly or by default) or lists hashes. For a linked mesh+pixel pair, denying either stage falls back to the exact form for both.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_FAST_FLUSH`

The console flushes 32-bit denormal floats to zero, which the translation emulates with extra instructions. With this on that step is left out where the value cannot be a denormal (results of minimum, maximum or median, clamped or already flushed values, values converted from integers, constants). The comments state the results are the same bit for bit.

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_FAST_FP`

Allows selected fast-math optimisations in translated shaders on Apple GPUs: relaxed floating-point flags that still honour NaN and infinity, fusing a multiply and add in the same block, and reusing a reciprocal in ray/triangle tests. Outputs such as position, depth, clip and cull distances and NaN/infinity checks stay exact.

- **Values:** 0 or 1 (whitespace trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **Notes:** MACBOX_AGX_FAST_VALU only acts when this is on. Unlike MACBOX_FAST_MATH and MACBOX_FAST_FLUSH, the comments do not claim bit-identical results. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_FAST_MATH`

Leaves out fix-up code in the float translation that a known operand makes unnecessary: the signed-zero fix-up of a minimum or maximum with a non-zero constant or of one value with itself, a redundant denormal flush, and the zero tests of the console's legacy multiply with a constant, of a square, or of a value converted from an integer. The comments state the results are the same bit for bit.

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_LOCAL`

On a host GPU whose shader waves are 32 threads wide, a console shader written for 64-thread waves that reads values across the two 32-thread halves is translated with each half answering from its own threads only, instead of being refused.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Unset in the runtime: off (such shaders are refused). `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** The code comment calls it an approximation, never on by itself. With it (or MACBOX_HALVES_SHARED_LDS) on, the ray-tracing structure builder is held back unless it has exact forms of its own (pipeline/builder.rs: run as halves its programs hung a GPU within two minutes). Changes shader translation (separate shader-cache entries) and cannot be flipped at run time with MACBOX_AB.
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_HALVES_SHARED_LDS`

On a host GPU with 32-thread waves, a compute group that is one 64-thread console wave and shares group-local memory (LDS) between its two halves is translated with nothing ordering the halves' accesses, instead of being refused.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Unset in the runtime: off (such shaders are refused). `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** The code comment states the halves race, so it is `a test, not a fix`. Other switches (MACBOX_HALVES_LDS_ORDER, MACBOX_HALVES_LDS_ROUNDS) give an exact order where they apply; this is what runs for programs they cannot order. Together with MACBOX_HALVES_LOCAL it holds the ray-tracing structure builder back. Changes shader translation (separate shader-cache entries).
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_LINK_MESH_OUTPUTS`

A mesh shader whose outputs exceed a size mark is translated again together with its pixel shader, so that outputs the pixel shader never reads are removed and the pair fits under Metal's 32 KiB limit on mesh shader output.

- **Values:** On for any value other than `0` (including empty); `0` is off
- **When unset:** On when running under Wine, off otherwise; always on whenever MACBOX_MERGE_MESH_ROWS is non-zero (which is itself the default under Wine)
- **Notes:** Under Wine, setting `0` has no effect unless MACBOX_MERGE_MESH_ROWS=0 is set as well. The comment says an over-limit mesh pipeline under the macOS Direct3D translation layer is created but draws nothing and its submission never completes. The value feeds the tag of the Metal pre-build list. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`

### `MACBOX_LINK_MESH_OVER`

Sets the mesh shader output size, in bytes as the runtime counts it, above which a mesh shader is translated again together with its pixel shader to shrink its outputs.

- **Values:** Any unsigned 32-bit integer (bytes; not trimmed)
- **When unset:** Unset or not a number: 32768 on the native Metal backend (MACBOX_GPU=metal), 24576 otherwise; always 32768 when MACBOX_MERGE_MESH_ROWS is 0 (the variable is then not read)
- **Notes:** Only read when row merging (MACBOX_MERGE_MESH_ROWS) is non-zero, and only matters when mesh output linking is on. The value feeds the tag of the Metal pre-build list. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`

### `MACBOX_MERGE_MESH_ROWS`

Chooses how the output rows of a mesh shader translated together with its pixel shader are packed to fit Metal's output size limit. `0` is off; `1` to `8` are successive packing strategies (merging rows, reordering them, dropping components the pixel shader never reads, dropping clip distances that clip nothing).

- **Values:** An integer `0` to `8` (not trimmed); values above 8 or non-numbers fall back to the default
- **When unset:** 8 when running under Wine, 0 (off) otherwise
- **Notes:** Any non-zero level also forces mesh output linking on (see MACBOX_LINK_MESH_OUTPUTS). The comments describe levels 4 and 5 as tests, level 7 as not exact and costly where it applies (the pixel shader loses its early depth test), and level 8 as exact. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`

### `MACBOX_MESH_EXACT`

Mesh shaders are translated to declare the exact number of vertices and primitives they output at run time, recovered from the console shader's own allocation request, instead of reserving the declared maximum.

- **Values:** 0 or 1 (whitespace trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **Notes:** The emitter comment gives the purpose as not reserving declared maxima on tile-based GPUs. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_MESH_OVER_LIMIT`

Decides what happens to a mesh pipeline whose outputs are still above Metal's 32 KiB limit after shrinking: by default under Wine it is refused and its draws are dropped; with this switch on it is created anyway.

- **Values:** Any value other than `0` (including empty): create such pipelines anyway; `0`: refuse them
- **When unset:** Refuse them when running under Wine, create them otherwise
- **Notes:** The comment warns that creating such a pipeline under the macOS Direct3D translation layer hangs the GPU queue for good, after which the title's own watchdog ends the run. The value feeds the tag of the Metal pre-build list. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`, `crates/gdk-gpu/src/pipeline/host.rs`

### `MACBOX_METAL_BOUNDS_SHADERS`

On the native Metal backend, the listed compute shaders keep the shader converter's out-of-bounds checks even when the MACBOX_METAL_FAST_IR level drops them for speed. This is for shaders that read past the end of a buffer and rely on getting zeros there.

- **Values:** A list of compute shader hashes separated by commas or whitespace (case-insensitive), or `*` for all compute shaders
- **When unset:** Empty list
- **Notes:** A listed shader is also excluded from the MACBOX_METAL_DIRECT_MSL path. The variable's text is mixed into the tag of the pre-build pipeline list. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/metal.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_METAL_DIRECT_MSL`

On the native Metal backend, compute pipelines are compiled from Metal shading language source produced directly by the project's translator, when it produced one, instead of going through the intermediate bytecode and Apple's converter. If that compile fails the normal path is used, with a warning.

- **Values:** `1` (exact match, not trimmed) is on; anything else is off
- **When unset:** Off
- **Notes:** Not used for a shader that has an external override file or is listed in MACBOX_METAL_BOUNDS_SHADERS. README.md mentions MACBOX_MSL_MAX_REDUCIBLE_BLOCKS as applying only with this switch. The setting is part of the tag of the pre-build pipeline list. With it on (as with MACBOX_SHADER_DUMP_DIR or MACBOX_SHADER_OVERRIDE_DIR), compute shaders are also translated to Metal source and their shader-cache entries are kept apart from those made without it. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/metal.rs`

### `MACBOX_METAL_EXTRA_FLAGS`

On GPUs older than Apple family 8 (the M1 generation), keeps the shader converter's texture level-of-detail bias compatibility flag, which the bridge otherwise leaves out on those GPUs.

- **Values:** A value starting with 1 turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The comment says the flag can cause flat-colour rendering on Apple 7 GPUs, which is why it is omitted there. No effect on Apple 8 and later, or when MACBOX_METAL_IR_FLAGS is set (that overrides all flags). The Rust side includes the value in the tag of its list of pre-built pipelines, so changing it invalidates that list.
- **Read in:** `tools/macos/metal-bridge.sh`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_METAL_IR_FLAGS`

Replaces the whole set of compatibility flags the native Metal backend passes to Apple's shader converter when compiling translated shaders (bits for bounds checks, NaN handling, level-of-detail clamps and bias, position invariance and others).

- **Values:** An integer bit mask parsed by C strtoull with base 0 (decimal, 0x-prefixed hex or 0-prefixed octal); empty is treated as unset
- **When unset:** The mask is computed from the Apple GPU family and the MACBOX_METAL_FAST_IR level
- **Notes:** Read in the C bridge code embedded in tools/macos/metal-bridge.sh. The flags are part of the Metal shader cache directory name, and the Rust side also mixes the variable's text into the tag of the pre-build pipeline list (crates/gdk-gpu/src/pipeline/library.rs), so changing it invalidates both. The code comments note that some bits cause wrong rendering on older Apple GPU families, which the automatic default avoids; an explicit value bypasses that. Per-call adjustments (extra bits, per-shader bounds checks) are still applied on top.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_MSL_MAX_INSTS`

Limits how large a compute shader (counted in live instructions) may be for the direct Metal-shader source path; larger ones fall back to the other conversion path (DXIL through the Metal shader converter).

- **Values:** An unsigned integer (trimmed); 0 removes the instruction limit; a value that does not parse counts as the default
- **When unset:** 8000
- **Notes:** The code comment says oversized shaders compile slowly through Apple's source compiler and can crash its compiler service. A separate cap on the emitted source size, derived from this value (at least 320 KiB), still applies even with 0. The value is part of the shader-cache key whenever Metal source is made for compute shaders (MACBOX_METAL_DIRECT_MSL=1, MACBOX_SHADER_DUMP_DIR or MACBOX_SHADER_OVERRIDE_DIR on the Metal backend).
- **Read in:** `crates/gdk-shader/src/emit/bitcode/msl.rs`, `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_MSL_MAX_REDUCIBLE_BLOCKS`

Sets the largest compute shader, measured in control-flow blocks, that the direct Metal-shader-source generator will still emit using its fallback for hard-to-structure control flow; larger shaders go through the shader converter instead.

- **Values:** Any unsigned integer (number of basic blocks); 0 means no limit; unparseable values fall back to the default
- **When unset:** 16
- **Notes:** The code comment says the default was measured on one M5 Max workload and other GPU families may want another value. Some unit tests assume it is unset.
- **Read in:** `crates/gdk-shader/src/emit/bitcode/msl.rs`

### `MACBOX_NARROW_WAVES`

Controls whether console shaders written for 64-thread waves are translated to run in host waves of 32 threads.

- **Values:** `0` (off) or `1` (on); any other value is treated as unset
- **When unset:** On when running under Wine, off otherwise
- **Notes:** The code comment says D3DMetal under Wine reports 32-thread waves and ignores a request for 64. Changes shader translation (separate shader-cache entries).
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_PAIRED_FIRST`

When both paired waves and half-local reads (MACBOX_HALVES_LOCAL) are on, a shader is first translated without the half-local approximation, so that pairing can run the console's 64 threads exactly in one host wave; the approximation is only the fall-back for shaders pairing refuses.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** Has no effect unless paired waves and half-local reads are both on. The code comment says pairing costs GPU time: on a 24 GB Apple silicon machine a frame's GPU time rose from about 30 ms to 49 ms. Part of the shader-cache key.
- **Read in:** `crates/gdk-gpu/src/shader_cache.rs`

### `MACBOX_QUAD_SWAP`

Makes the shader translator turn certain reads of neighbouring pixels within a 2x2 pixel block (swaps and broadcasts) into one operation instead of four reads and a select. The result is stated to be exactly the same; it only shortens the shader.

- **Values:** 0 or 1; any other value counts as the default
- **When unset:** Off in the code; tools/macos/run.sh sets 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** Part of the shader cache key. In the shader crate's own test builds, the value 1 forces the option on for every translation and the tests that compare on against off are skipped.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`, `crates/gdk-shader/src/emit/lower/quad_swap.rs`

### `MACBOX_READ_MARKS`

Controls how translated shaders record which texture views they read through the descriptor heap, which the runtime uses to create views on demand and to decide what textures are still in use. `0` records nothing (a measurement mode), `host` lets the runtime compute most of these records itself at each draw, and `verify` does both and counts disagreements.

- **Values:** `0` (off) | `host` | `verify` (trimmed); any other value, including `1`, means marks are set in the shader
- **When unset:** Off on the native Metal backend (MACBOX_GPU=metal), set in the shader elsewhere
- **Notes:** With `0` off the Metal backend, views that are left empty until first read stay empty and the texture eviction pass sees no reads (logged as a warning). The setting is part of the shader cache key, so changing it retranslates shaders. Read once.
- **Read in:** `crates/gdk-gpu/src/marks.rs`

### `MACBOX_SHADER_CLEAN`

Runs clean-up passes over every translated shader module before it is written: removing unused instructions, folding constants, reusing duplicate computations, using what a taken branch already proves, and removing repeated reads. The comments call every pass exact: fewer instructions, the same results.

- **Values:** 1 (whitespace trimmed) turns it on; any other set value (0, empty, `on`, ...) turns it off
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Which passes run is chosen by MACBOX_SHADER_CLEAN_PASSES. It changes every translation, so the first run after changing it translates every shader again; the set of passes is in the shader cache key. The doc comment says 'off by default' although the code turns it on under native Metal when unset. MACBOX_AB refuses to flip it.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_SHADER_CLEAN_PASSES`

Chooses which of the shader clean-up passes run when the clean-up of MACBOX_SHADER_CLEAN is enabled, whether explicitly or by its default on native Metal.

- **Values:** An unsigned 32-bit bit mask, decimal or 0x-prefixed hex (whitespace trimmed): 1 dead code, 2 constants and identities, 4 one instruction for one value, 8 what a taken branch says, 16 one read for one place within a block. Bits outside the known passes are ignored, an unparseable value means every pass, and 0 means none.
- **When unset:** Every pass (whenever the clean-up itself is enabled)
- **Notes:** Has no effect when the clean-up is off. The resulting mask is part of the shader cache key, so each combination has its own cached translations.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_SHADER_OPT`

With bit 64 set, a console load of several consecutive 32-bit words from a buffer is translated as one host load for every four words instead of one load per word, where that is exact.

- **Values:** An unsigned 32-bit number, decimal or 0x-prefixed hex (whitespace trimmed); only bit 64 (0x40) is read. An unparseable value counts as off.
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off
- **`run.sh` sets it when unset:** `64`
- **Notes:** The other bits belong to another fork and are not read by this code. The doc comment says 'off by default' although the code turns it on under native Metal when unset; any set value without bit 64 (for example 0) turns it off. The comment cites a third-party measurement of 19 to 29 ms less GPU time out of about 150 ms in one recorded frame on the Wine and D3DMetal route. Part of the shader cache key; MACBOX_AB refuses to flip it.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_SHADER_OVERRIDE_DIR`

On the native Metal backend, a compute shader is replaced by a file from this directory when one named `<hash>.metal` (Metal source, optionally starting with a `// threads: X,Y,Z` line) or `<hash>.dxil` exists. A file that fails to compile is ignored with a warning and the translated shader is used.

- **Values:** A path to an existing directory; empty is treated as unset
- **When unset:** `<MACBOX_DATA_DIR>/shaders` is used if MACBOX_DATA_DIR is set and that folder exists; otherwise no overrides
- **Launcher flag:** `--shader-dir <dir>`
- **Notes:** If the given path is not a directory it is ignored (there is no fallback to the data-dir folder in that case). The variable's text is mixed into the tag of the pre-build pipeline list. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/metal.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_SKIP_PIPELINES`

Any pipeline that uses one of the listed shaders is never created on the host, so all its draws and compute dispatches are dropped, exactly as for a shader that fails to translate.

- **Values:** Comma-separated 16-hex-digit shader hashes (trimmed, case-insensitive); entries of any other form are dropped with a warning
- **When unset:** Unset or empty: nothing is skipped
- **Notes:** Available in every build. Meant for leaving out a costly or wrongly rendered pass; the passes simply disappear, so results that depend on them are missing. Checked once per pipeline the title creates, not per draw. The value feeds the tag of the Metal pre-build list. Read once at start-up.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_UAV_SIZE_LEVEL0`

A shader's size query on a writable image explicitly asks for mip level 0 instead of leaving the level undefined. According to the comments D3DMetal and the Metal shader converter answer the undefined level with a size of 0, which breaks tiled bounds calculations.

- **Values:** 1 (every shader) | 0 or empty (off) | a comma-separated list of 16-hex-digit shader hashes (those shaders only); whitespace trimmed, hashes case-insensitive. Any other value, or a list with a malformed entry, is off.
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off
- **`run.sh` sets it when unset:** `1`
- **Notes:** A hash list is meant for trying the change on one shader at a time; the hashes are the 16 digits printed on the `shader translated` log lines. A writable view has a single level, so the comments call it the same query. Part of the shader cache key; MACBOX_AB refuses to flip it.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_WALK_PARTIAL`

Changes how certain compute shaders written for 64-wide execution are translated when the exact translation of cross-thread reads does not work everywhere: with `auto`, shaders without atomic operations or shared local memory are translated with a partial form of it; `all` or a listed hash allows this for any shader (described as for tests).

- **Values:** Comma-separated list (trimmed, lower-cased) of `auto`, `all` and/or shader hashes; in the offline translate command only the single values `auto` or `all` are recognised
- **When unset:** Unset or empty: off
- **Notes:** The trimmed value is mixed into the shader cache key, so changing it causes retranslation. Read once in the runtime.
- **Read in:** `crates/gdk-gpu/src/pipeline.rs`, `crates/gdk-gpu/src/shader_cache.rs`, `apps/gdk-run/src/translate.rs`

### `MACBOX_WRITE_MARKS`

Controls whether translated shaders record which memory pages they write through buffer views taken from the descriptor heap, so those pages can be copied back into the title's memory. With `0` nothing is recorded and such writes are copied back only where a command list declared them.

- **Values:** `0` (trimmed) turns it off; any other value is on
- **When unset:** Off on the native Metal backend (MACBOX_GPU=metal), on elsewhere
- **Notes:** `0` is described as a measurement mode and logs a warning. The setting is part of the shader cache key. Read once.
- **Read in:** `crates/gdk-gpu/src/marks.rs`

## Compute

### `MACBOX_DISPATCH_BATCH`

Before an indirect compute dispatch runs, a small helper dispatch bounds (clamps) its GPU-written arguments so garbage cannot hang the GPU. With this on, the clamps for a run of consecutive indirect dispatches are done by one helper dispatch recorded at the first of the run, instead of one helper dispatch plus barriers before each of them.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** A run ends at the title's next barrier, pipeline sync, copy, clear or immediate write. Only dispatches of one record without a count buffer, whose records lie in one of four tracked buffers, are batched; others are clamped alone and end the run. Where MACBOX_DISPATCH_CLAMPS moves a clamp ahead, that comes first. MACBOX_AB can flip it per list. Module notes measured the per-dispatch clamps at roughly 10 ms of 139 ms GPU work in one replayed frame.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_DISPATCH_CLAMPS`

Moves the helper dispatches that bound (clamp) the arguments of a run of indirect compute dispatches into the host command list that runs before the title's, as MACBOX_BATCH_CLAMPS does for indirect draws, so no helper work and barriers sit between the title's own dispatches.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** Does nothing (a warning is logged) unless MACBOX_BATCH_CLAMPS is `1` or `hoist`: with `1` a run's clamps become one dispatch, with `hoist` each stays a dispatch of its own. A run ends at the title's next barrier, pipeline sync, copy, clear or immediate write. MACBOX_AB can flip it per list, and refuses when batch clamps are not hoisted.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_DRAIN_BEFORE`

With the Metal backend, before each indirect compute dispatch of a program whose shader hash starts with one of the prefixes, the work recorded so far is committed to the GPU and the dispatch starts in a fresh command buffer. `wait` additionally blocks the CPU until the committed work has finished; `max=N` limits how many such splits happen per frame.

- **Values:** `<hash prefix>[,<hash prefix>...][:cut|:wait][:max=N]` where each prefix is 4 to 16 hexadecimal digits of a shader hash, `cut` is the default mode and N is a positive integer; modifiers in any order
- **When unset:** Unset or empty: nothing changes.
- **Notes:** An unknown modifier or an invalid `max` turns the whole switch off with a warning; invalid prefixes are left out with a warning. The hashes are the 16-digit prefixes the log prints when a shader is translated; which program to name depends on the title and none ships with the repository. tools/macos/test-wine.sh unsets it before running tests.
- **Read in:** `crates/gdk-gpu/src/drain_before.rs`

### `MACBOX_FREE_LOCKS`

The lock words used to emulate 64-bit atomic operations in shaders are released after every GPU submission in which some shader threads gave up waiting for a lock, not only after a submission the host GPU aborted. A log line every 5 seconds reports how many locks were found stuck and freed.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Opt-in fix for the case where macOS ends one command buffer inside a submission that otherwise completes, leaving locks held for the rest of the run. Cannot be combined with MACBOX_LANDER=2 or verify2: with this switch on the lander mode is forced off with a warning. Read once.
- **Read in:** `crates/gdk-gpu/src/host/free_locks.rs`

### `MACBOX_GPU_SPLIT_UAV_SRV_PRELUDE`

When a command list needs a texture switched from being written by shaders to being read by them before it starts, the batch of lists is cut at that point and sent to the host GPU as separate queue calls, so the earlier writes are visible to the reader. Such cut submissions are also waited for rather than left running.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off.
- **Notes:** The comment says this can make a preceding producer's writes visible on D3DMetal. Ignored while MACBOX_GPU_TIMING is on (lists are then already sent one by one). MACBOX_AB refuses to flip it. An ignored hardware test reads it to exercise both layouts.
- **Read in:** `crates/gdk-gpu/src/host.rs`, `crates/gdk-gpu/src/draw/tests/r16_volume_fixture.rs`

### `MACBOX_HALVES_ACROSS`

The console runs shader lanes in waves of 64, which the host runs as two halves of 32. In shaders translated with half-local reads (MACBOX_HALVES_LOCAL=1), a lane reading another lane's value across the two halves is first handed the real value through group-shared memory between two group barriers where that is possible, and is only otherwise answered from the reader's own half.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Unset, a translation with half-local reads is unchanged. Without half-local reads this hand-over is always made, whatever the switch says. The hand-over of MACBOX_HALVES_EXCHANGE still comes first. Part of the shader cache key; MACBOX_AB refuses every MACBOX_HALVES_ switch because it changes shader translation.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_COALESCE`

When several hand-overs between the two 32-lane halves of a 64-lane console wave follow each other with only arithmetic in between, they share one thread-group barrier instead of one each. The comments call this exact.

- **Values:** 0 or 1 (whitespace trimmed); any other value behaves as unset
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** The doc comment says 'off by default until measured', while run.sh turns it on. When on, the Metal frame log reports how many barriers translations left out. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_EXCHANGE`

A shader lane that reads another lane's value across the two 32-lane halves of a 64-lane console wave gets the exact console value, passed through thread-group shared memory at a group barrier, in code every lane runs exactly once. Without it such a read makes the shader untranslatable, or with MACBOX_HALVES_LOCAL=1 is answered from the reader's own half.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** MACBOX_HALVES_WALK and MACBOX_HALVES_WHOLE_WAVE only act when this is on. A read it does not cover stays refused or half-local. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_FAST_FIRST`

With MACBOX_HALVES_WHOLE_WAVE on, reading the value of the first active lane across the two 32-lane halves of a console wave takes one thread-group barrier instead of two. The comments state the value is the same.

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Only meaningful together with MACBOX_HALVES_WHOLE_WAVE. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_GROUP_SKIP`

With MACBOX_HALVES_WHOLE_WAVE on, a console branch that skips code when no lane is active is kept as a real branch that the whole thread group takes together, instead of being flattened, so thread groups with no active lane skip the body.

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** On when the native Metal backend is selected (MACBOX_GPU=metal), otherwise off. Always off by default in unit-test builds.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Only meaningful together with MACBOX_HALVES_WHOLE_WAVE. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_LDS_ORDER`

A compute thread group of one 64-lane console wave that shares group-local memory in a way the default barriers cannot order gets finer barriers, placed where every lane runs, when that reproduces the console's order exactly.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** A program it cannot order stays untranslatable, or runs unsynchronised with MACBOX_HALVES_SHARED_LDS=1. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_LDS_ROUNDS`

For a compute thread group of one console wave that shares group-local memory across the iterations of a loop while some lanes leave the program early, group barriers are added where every still-running thread meets, when that orders the shared memory exactly as the console does.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** Relies on a thread that has finished not holding up a group barrier, which the comment says was measured on D3DMetal. A program it does not order stays as it was (refused, or racing with MACBOX_HALVES_SHARED_LDS=1). Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_ORDER`

In 64-lane compute shaders of more than 32 threads, a lane may load from a writable buffer or texture after another lane stored to it with no barrier in between; the console orders this by running the wave in lockstep, two 32-lane host waves do not. With this on, group barriers are added where every lane of the group runs together. The doc comment says distant geometry stops popping between frames with it, at unchanged frame rate.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** Costs a group barrier per such site, also in programs whose lanes only read back their own stores (addresses are not looked at). A load in divergent code that only divergent stores reach stays as it was. Affected programs are logged at translation either way. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_UNIFORM_STRICT`

Makes the analysis that decides which values are the same in every lane of a console wave more cautious: three kinds of lane-dependent inputs are no longer treated as uniform. A read of the first lane's copy of such a value is then handed over across the two 32-lane halves, or the shader is refused, where before the host wave's first lane was used.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** The comments describe it as more conservative only. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_WALK`

For 64-lane shaders whose hand-overs between the two 32-lane halves sit in code only some lanes execute, the translation removes those skips and makes every lane walk the code with its active bit cleared, so the hand-overs can be made exactly. A program this does not make exact is translated as without it.

- **Values:** 0 or 1 (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** Does nothing (a warning is logged) unless MACBOX_HALVES_EXCHANGE=1; alone it is also left out of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_WHOLE_WAVE`

Extends the walk of MACBOX_HALVES_WALK to regions that contain code meant to run over the whole wave, and hands over first-lane reads made while only some lanes are active. Whole-wave counting and binning computations then count over all 64 console lanes instead of each 32-lane half alone, and one-wave groups with unsynchronised group-local memory across branches get barriers.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** The doc comment says it only applies where MACBOX_HALVES_EXCHANGE=1 and MACBOX_HALVES_WALK=1 are on; the function that reads it checks only its own variable, so that dependency is applied in the shader emitter. MACBOX_HALVES_WHOLE_WAVE_LDS can limit its group-local-memory part to listed shaders; MACBOX_HALVES_FAST_FIRST and MACBOX_HALVES_GROUP_SKIP refine it. A program it does not make exact stays as it was. Part of the shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HALVES_WHOLE_WAVE_LDS`

Limits, shader by shader, the part of MACBOX_HALVES_WHOLE_WAVE that adds barriers to order unsynchronised group-local memory in one-wave thread groups: only the listed shaders keep that part, or none with `0`.

- **Values:** Empty (every shader) | 0 (no shader) | a comma-separated list of 16-hex-digit shader hashes (those shaders only); whitespace trimmed, case-insensitive. A list with any malformed entry is treated as unset (every shader).
- **When unset:** The group-local-memory part of MACBOX_HALVES_WHOLE_WAVE applies to every shader
- **Notes:** Only meaningful with MACBOX_HALVES_WHOLE_WAVE on. Hashes are the first 16 hex digits of the Blake3 hash of the shader container. A shader left out gets its own shader cache key.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_INDIRECT_WIDE`

Sets the largest group count in the first dimension that an indirect compute dispatch is allowed to run before it is clamped: 1,048,576 with `1`, 65,535 (Direct3D 12's own limit) with `0`.

- **Values:** `0` or `1` (exact match, not trimmed); any other value behaves as unset
- **When unset:** Wide (as `1`) when running under Wine, otherwise narrow (as `0`)
- **Notes:** The comment explains the narrow limit cuts off the last tiles of large tile-based passes at high resolutions, and that the macOS Direct3D translation layer was measured to run the wider counts. Read once.
- **Read in:** `crates/gdk-gpu/src/indirect.rs`

### `MACBOX_METAL4_CMD`

Makes the Metal bridge record and submit GPU commands through the Metal 4 command interfaces instead of the Metal 3 ones, including Metal 4's built-in upscalers.

- **Values:** Any non-empty value except 0, off or false (off/false case-insensitive) turns it on
- **When unset:** Off
- **Notes:** Opt-in; documented in the script as for macOS 26+ on Apple Silicon. If the Metal 4 set-up fails the bridge logs it and falls back to Metal 3. In a bridge built without Metal 4 support it is always inactive. Tests set it to 1 for child processes.
- **Read in:** `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METAL_ASYNC_COMPUTE`

Creates a second Metal command queue; work the runtime marks as coming from one of the title's compute queues is committed there instead of on the main queue.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off.
- **Notes:** Read once, when the Metal device is created.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_CONTENTION_RELIEF`

With 1/none, compute pipelines are created with Metal's contention-relief option set to that value.

- **Values:** 0 | auto (leave the system default) or 1 | none; empty and unknown values count as 0
- **When unset:** 0 (nothing is set on the pipeline)
- **Notes:** Only applied on macOS 27 or later and only if the pipeline descriptor supports the option. The value is part of the pipeline cache folder's name, so changing it starts a separate cache. Not established from the code: the code does not explain what the option does to GPU scheduling.
- **Read in:** `tools/macos/metal-bridge-mtl4.sh`

### `MACBOX_METAL_DIRECT_INDIRECT_COMPUTE`

An indirect compute dispatch (one whose work size the GPU reads from a buffer) with a single record and no count buffer is issued directly instead of going through the bridge's GPU-side argument-clamping batch. Modes 2 and 3 start a new compute encoder first where needed so the dispatch sees arguments written by earlier compute work.

- **Values:** An integer (parsed with atoi): 0 off; 1 on with no encoder split; 2 on, splitting the compute encoder after a barrier or a pipeline switch that follows a compute write; 3 on, splitting only after a barrier that follows a compute write
- **When unset:** 3 (in the bridge, and tools/macos/run.sh also sets 3 when it is unset).
- **`run.sh` sets it when unset:** `3`
- **Notes:** Any positive value other than 2 or 3 behaves like 1. An empty value means the default; a non-numeric one parses as 0 (off). The run.sh comment says 3 avoids the per-pipeline-switch overhead of 2.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METAL_FWD_PROGRESS`

With 1 or 2, compute pipelines are created with Metal's forward-progress usage option set to that value.

- **Values:** 0 | auto (leave the system default), 1 | weak, 2 | simd; empty and unknown values count as 0
- **When unset:** 0 (nothing is set on the pipeline)
- **Notes:** Only applied on macOS 27 or later and only if the pipeline descriptor supports the option. The value is part of the pipeline cache folder's name, so changing it starts a separate cache. Not established from the code: the code does not explain what the option changes on the GPU.
- **Read in:** `tools/macos/metal-bridge-mtl4.sh`

### `MACBOX_METAL_INDIRECT_COMPUTE_CUT`

Before an indirect compute dispatch (one whose work size the GPU reads from a buffer), the bridge commits the GPU work encoded so far as its own command buffer when that work wrote buffers and the title marked the arguments as changed, so the dispatch never reads stale arguments.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off in the bridge; tools/macos/run.sh sets 1 when it is unset.
- **`run.sh` sets it when unset:** `1`
- **Notes:** The run.sh comment says this prevents geometry flickering in and out. The bridge logs one line when it is on. Read only on the standard submit path, not on the Metal 4 command path.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_METAL_REQ_TPG`

When on, compute and mesh pipelines are created with their exact thread-group size declared to Metal as required (for groups of at most 1024 threads). Off leaves the size undeclared.

- **Values:** 0 or off (off case-insensitive) turns it off; any other value or unset leaves it on
- **When unset:** On
- **Notes:** Only applied on macOS 26 or later; for compute, only to pipelines that came through the shader converter. The setting is part of the pipeline cache folder's name, so changing it starts a separate cache.
- **Read in:** `tools/macos/metal-bridge-mtl4.sh`

### `MACBOX_METAL_RES_BARRIER`

When the title asks for a synchronisation point inside a compute or render encoder and names the resources involved, the bridge waits only for those resources, so unrelated GPU work keeps overlapping. 0 always waits for all buffers and textures.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Notes:** Read only on the standard submit path, not on the Metal 4 command path.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_METAL_SERIAL_COMPUTE`

Controls how strictly compute dispatches are ordered on the GPU. By default independent dispatches may overlap and only the title's explicit barriers order them; the other modes add ordering points, up to running every dispatch one after another.

- **Values:** Empty or 0 -> concurrent; direct -> concurrent with an automatic barrier when a direct dispatch switches pipeline; pipeline -> concurrent with an automatic barrier on every compute pipeline switch; any other value (documented as 1) -> strictly serial
- **When unset:** 0 (concurrent).
- **Launcher flag:** `--serial-compute <value>`
- **Notes:** The comment says the serial mode drains after every dispatch.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METAL_WAVE_PLAN`

On the native Metal backend, controls a planner that tracks which buffers and textures consecutive compute dispatches read and write, so that synchronisation barriers between them are emitted only where two dispatches actually conflict. Setting `0` disables the planner so barriers are no longer narrowed or dropped.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On
- **Notes:** Kill switch for an optimisation that is on by default. Read once.
- **Read in:** `crates/gdk-gpu/src/list/metal.rs`

### `MACBOX_RATE_PREFIXES`

On the native Metal backend, compute dispatches of shaders whose debug name matches an entry are run only every `period`-th frame and removed from the other frames. Without an explicit phase, the frame offset is derived from the shader's hash.

- **Values:** Entries `<name>:<period>[:<phase>]` separated by commas or newlines; `<name>` matches the start of a shader's embedded debug name, or any part of it when written `*<text>`; period is an integer of at least 2; phase is an integer taken modulo the period; text after `#` in an entry is ignored; invalid entries are dropped
- **When unset:** Unset or no valid entry: off, every dispatch runs every frame
- **Notes:** Logged as experimental when enabled. The first matching entry wins and matching is case-sensitive. If no frame boundary has been observed yet (frame 0) dispatches run as usual. docs/macos.md warns to use it only for work whose results stay valid across skipped frames, otherwise rendering errors or GPU faults can result. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/cadence.rs`

### `MACBOX_WIDENED_COPY_SOURCE`

Three-channel buffer views are kept in a separate widened (four-channel) copy that is patched on the GPU after shaders write the original. With this on, the patch first moves the original buffer into the copy-source state and back, so the patch reads what the shader just wrote instead of possibly older bytes.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** The code comment says it changes what the copies read under D3DMetal (which otherwise ran the copy before the shader's writes landed) and adds two state transitions per patch. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/widened.rs`

## Memory

### `MACBOX_ALIAS_BUFFERS`

On the D3D12-through-D3DMetal path under Rosetta, makes read-write title memory share its physical pages with the host GPU buffers (a Mach memory remap), so title buffers there are no longer copied to host copies and back.

- **Values:** Any value other than `0` asks for it (including empty); `0` is off
- **When unset:** Off in the code when unset (a constant marks unset as off on this code line). The macOS launcher script sets it to 1 unless already set. Always off with the Metal backend.
- **`run.sh` sets it when unset:** `1`
- **Notes:** Even when asked for it is refused (with a warning naming the reason) unless all hold: running under Rosetta, not on the software adapter (MACBOX_D3D12_WARP), MACBOX_COPY_ORDER is a split, and MACBOX_FLIGHTS is off (or MACBOX_FLIGHTS_WITH=alias). A start-up probe can still fall back to copies where the remap does not work. With MACBOX_COPY_ORDER=split:<bytes> a warning says a title copy read by earlier commands through a longer range is not cut. The Metal backend returns false before reading the variable, so the launcher default has no effect there. The module header comment says on by default on Rosetta + D3DMetal, but the code constant makes unset mean off.
- **Read in:** `crates/gdk-gpu/src/alias.rs`

### `MACBOX_ALIAS_PHYSICAL`

Controls how the title's physical-page allocations are backed on the D3D12 path. `count` only logs counts; `cpu` backs each allocation with a CPU-visible D3D12 heap and remaps the title's views onto it while the GPU still reads host copies; the `gpu*` modes additionally let the GPU read those pages directly through buffers placed on or tiled from the heaps (variants differ in which ranges get direct views); the `verify*` modes build the same views but draw from host copies and check each view against the title's bytes on the CPU.

- **Values:** `count` | `cpu` | `gpu` | `gpu-tiles` | `gpu-single` | `gpu-sections` | `gpu-ranges-old` | `verify` | `verify-tiles` | `verify-sections` | `verify-ranges-old` (trimmed). Unset, empty or `0` is off. Any other value behaves as `count` and logs a warning.
- **When unset:** Off: each block of the title's physical pages stays an ordinary pagefile-backed section and nothing is counted.
- **Notes:** The heap-backed modes need MACBOX_ALIAS_BUFFERS to be on and accepted (Rosetta, MACBOX_COPY_ORDER=split, no MACBOX_FLIGHTS) and the Mach remap probe to pass; otherwise they are refused with a warning and pages stay in pagefile sections. A view that cannot be remapped fails the title's map call. The xmem.rs read is inside a test module. Not established from the code: the full list of start-up checks the GPU modes run beyond the heap backing being on (alias_physical.rs was only read up to the first check).
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`, `crates/gdk-hle/src/modules/xmem.rs`

### `MACBOX_COLD_PAGEOUT`

When a buffer that wraps the title's memory is taken out of the set of resources the GPU keeps resident, the bridge also asks macOS to page that memory out (madvise MADV_PAGEOUT) for buffers of at least 64 KiB. Turning it off skips that hint.

- **Values:** 0, off or false (off/false in any letter case) turn it off; any other value leaves it on
- **When unset:** On.
- **Notes:** The page-out call is compiled in only when the build SDK defines MADV_PAGEOUT. It acts on the path the code comment ties to MACBOX_COLD_UNRESIDENT (taking cold wraps out of residency).
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_COLD_UNRESIDENT`

After the first 300 frames, blocks of the title's memory of at least 1 MiB that the GPU has not used for 300 frames are taken out of the set Metal keeps pinned in RAM, so macOS can compress or reclaim them; they are put back when used again.

- **Values:** 1 | on | ON | true | TRUE turns it on (surrounding whitespace ignored); anything else is off
- **When unset:** Off
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** Opt-in. Only owned, non-lazy blocks that are not exposed through GPU page tables and have no live descriptor-heap use are candidates. The low-ram preset pins it to 0 unless the variable is already set.
- **Read in:** `crates/gdk-gpu/src/metal/memory.rs`

### `MACBOX_COPY_BACK_SPANS`

Changes how GPU-written buffer contents are copied back into the title's memory: unchanged 4 KiB blocks are skipped, differences are scanned 8 bytes at a time, page-guard locks are taken in batches, and only the changed byte spans are written back instead of whole 64 KiB pages.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Can be flipped while running with MACBOX_AB=MACBOX_COPY_BACK_SPANS:<seconds> (read per copy-back call; the comment says both sides leave the same state). Splitting the work across worker threads is a separate switch (MACBOX_COPY_BACK_SPLIT). When on, the frame log line reports 4 KiB blocks written back versus compared.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_COPY_BACK_SPLIT`

After a GPU submission, the pages of one large buffer that shaders wrote are copied back into title memory on several threads instead of one.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off (the pages go back on one thread)
- **Notes:** The code comment gives the motivation: about 2,000 pages of one buffer took 50 to 60 ms a frame on one thread. Not applied to a buffer whose memory is mapped at two addresses, nor to one with widened readers. Can be flipped during a run with MACBOX_AB.
- **Read in:** `crates/gdk-gpu/src/shadow.rs`

### `MACBOX_COPY_ORDER`

On the console a command list's CPU-side buffer copies and its draws run in order; here all copies of a submission are done before its first GPU command. With `split`, a copy that changes data that earlier commands of the same submission read cuts the list there and the submission is sent in two parts, so the earlier commands run with the old bytes. `split:<bytes>` only looks at read ranges of at most that many bytes.

- **Values:** `split` or `split:<bytes>` (bytes an integer of 1 or more; whitespace trimmed) turn the split on; anything else leaves it off. In builds with the diagnostics feature the same variable is read a second time, matched exactly: `0` turns a diagnostic log of such copies off and `keep` is an experiment that leaves such a copy out.
- **When unset:** Split off. In diagnostics builds the diagnostic log stays on (the first 32 such copies of a run and those of listed capture frames).
- **`run.sh` sets it when unset:** `split`
- **Notes:** MACBOX_ALIAS_BUFFERS is refused unless this is a split; with `split:<bytes>` and alias buffers a warning says copies read through a longer range are not cut. MACBOX_AB can flip it per list (side B: off where side A splits, else every range, or an explicit value) but refuses when alias buffers are on and side B would not split. The code calls `keep` an experiment: commands after the left-out copy then read the wrong bytes.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`, `crates/gdk-gpu/src/host.rs`

### `MACBOX_EVICT_HEAP_UAV`

Allows host textures that are only reachable for shader writes through descriptor heaps to be freed under memory pressure, as long as no shader has actually written through a heap yet; their slots are recreated before the first such write reaches the GPU.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off; a texture that a shader could write through a descriptor heap is kept on the GPU from then on and never freed for memory
- **Notes:** The code comment reports about 1.5 GB saved on an 8 GB Mac in a case where no shader wrote through a heap. Once a shader does write through a heap, these textures are no longer freed. Windows build only; read once.
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_FLUSH_OVERLAPPING`

While a submission is being prepared, a CPU-side buffer copy by the title normally forces every queued refresh of the host's buffer copies to be made first. With this on, only the queued refreshes whose ranges the copy can change are made; the others stay queued until the submission is flushed.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Does not apply to copies into memory that is mapped at two addresses. Read once. MACBOX_AB can flip it (a submission takes its side when its batch is made). When on, the frame log line is tagged with the switch name.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HOT_OPEN`

A page of title memory that write tracking found changed k checks in a row is left unprotected and simply copied at every check, saving the protection call and the write fault each time. After 360 checks it is protected again to see whether the title still writes it.

- **Values:** An integer k from 2 to 64 (trimmed); any other value that is set, including `0` and `1`, turns it off
- **When unset:** 4 on the native Metal backend (MACBOX_GPU=metal), off on the D3D12 backend
- **Notes:** Not applied to pages shaders may write or pages with a write under way. A comment in hot_pages.rs reports that in one test scene k=4 added 80 to 125 MB of copies a frame. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/watch.rs`

### `MACBOX_LAZY_TARGETS`

When on, a render, depth or compute-writable target that is only bound for reading and has never been written gets no GPU texture until something first writes it. Setting 0 allocates such textures immediately.

- **Values:** 0 turns it off (surrounding whitespace ignored); any other value or unset leaves it on
- **When unset:** On
- **Notes:** Kill switch for a default-on optimisation. Views a compute shader can write stay eager even when it is on.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_LOOKUP_CACHE`

Controls a per-thread cache used when looking up which host copy holds a given range of title memory; `0` makes every lookup take the uncached path.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On
- **Notes:** A kill switch with no doc comment of its own in the code; what it is for beyond the above is not stated.
- **Read in:** `crates/gdk-gpu/src/shadow.rs`

### `MACBOX_LOW_GUARDS`

At start-up, reserves the free address space below 4 GiB (leaving 256 MiB for the host) so the host's own memory cannot use up the room the title's 32-bit allocations need; a 32-bit request that finds no room releases the reservations and tries again.

- **Values:** 1 forces it on, 0 forces it off; any other value behaves as unset
- **When unset:** On, except under Wine on macOS (Rosetta or native ARM64 Wine), where it is off.
- **Notes:** Only applies when the title is executed (--execute). The code comment says that on macOS the reservations made Wine search for free space for minutes while holding its virtual-memory lock (three stalled runs), and that the start-up failure they fix on Windows has not been seen there, which is why they are off by default under Wine on macOS.
- **Read in:** `apps/gdk-run/src/run.rs`

### `MACBOX_METAL_EAGER_RESIDENCY_COMMIT`

Newly created GPU buffers, textures and heaps are committed to the set of resources Metal keeps resident right when they are allocated. 0 leaves those commits to the next submission or present.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_EVICT_IDLE_WRAPS`

When on and the runtime is under memory pressure, blocks of title memory the GPU has not touched for at least 300 frames are released from Metal's pinned memory (up to 32 per pass) and re-registered automatically if used again. Setting 0 keeps them pinned.

- **Values:** 0 turns it off (exact match); any other value or unset leaves it on
- **When unset:** On
- **Notes:** Kill switch. Blocks exposed through GPU page tables are never released.
- **Read in:** `crates/gdk-gpu/src/metal/memory.rs`

### `MACBOX_METAL_LAZY_RESIDENCY`

When on, title memory commits of 64 MiB or more (64 KiB aligned) are registered with Metal in 32 MiB steps that are only pinned in RAM once GPU work first touches each step. Off pins the whole commit at once.

- **Values:** 0 | off | false turn it off (surrounding whitespace ignored); any other value or unset leaves it on
- **When unset:** On
- **Notes:** If MACBOX_SPLIT_WRAPS_MB is set to a smaller size, that size is used as the step instead of 32 MiB.
- **Read in:** `crates/gdk-gpu/src/metal/memory.rs`

### `MACBOX_METAL_PER_CB_RESIDENCY`

Restores the older mode in which the sets of resources Metal must keep resident are attached to every command buffer, instead of once to the queue or kept resident by periodic requests.

- **Values:** Exactly 1 turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The comment says the default avoids per-command-buffer attachment overhead. Turning it on also turns detached residency (MACBOX_METAL_RESIDENCY_DETACH) off. tools/macos/test-metal.sh sets it to 0 for one validation run.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_PHYSICAL_HEAPS`

With the Metal backend, each block of physical pages the title allocates is backed by one shared Metal buffer and the title's mapped views are remapped straight onto it, instead of wrapping each 64 KiB view separately. Setting 0 turns that off.

- **Values:** `0` turns it off; any other value or unset leaves it on
- **When unset:** On, but only with the Metal backend running under Wine on macOS with the Metal bridge available; off everywhere else.
- **Notes:** Acts as a kill switch; logs one line when enabled.
- **Read in:** `crates/gdk-gpu/src/alias.rs`

### `MACBOX_METAL_PHYS_LAZY`

The shared Metal buffers that back the title's physical pages stay out of Metal's residency set until GPU work first uses a mapped slice of them. Turning it off registers each buffer for the GPU as soon as it is created.

- **Values:** `0`, `off`, `OFF`, `false` or `FALSE` (trimmed) turn it off; any other value or unset leaves it on
- **When unset:** On (lazy).
- **Notes:** Only relevant when Metal physical-section heaps are in use (see MACBOX_METAL_PHYSICAL_HEAPS). Independently of this switch the buffer's pages take RAM only once written.
- **Read in:** `crates/gdk-gpu/src/alias.rs`

### `MACBOX_METAL_RESIDENCY_DETACH`

The sets of resources Metal must keep resident are kept resident by repeated requests instead of being attached to the command queue. Off attaches them to the queue.

- **Values:** 0 turns it off; any other value turns it on
- **When unset:** On, unless MTL_SHADER_VALIDATION=1 is set (then off, with a log line). Always off when MACBOX_METAL_PER_CB_RESIDENCY=1.
- **Launcher presets:** set by `macbox.sh` presets (see the preset table in [configuration.md](configuration.md#presets)); there is no flag for it
- **Notes:** The comment says detaching avoids stalls in which macOS unwires and rewires memory once the working set crosses half the wired-memory limit, and that under GPU validation detached sets can leave indirectly referenced resources unrecognised. See MACBOX_METAL_RESIDENCY_KEEP for the refresh interval.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_RESIDENCY_KEEP`

How often the bridge re-requests residency for its resource sets while they are detached from the queue (MACBOX_METAL_RESIDENCY_DETACH), checked on submissions and presents.

- **Values:** An integer number of milliseconds (parsed with strtol); 0, a negative number or a non-number turns the refresh off
- **When unset:** 250 ms.
- **Notes:** The comment says detached sets can lapse after about 2 s without a refresh, so turning the refresh off or setting a long interval risks resources dropping out of residency. An empty value keeps the default.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METAL_SHADOW_SLABS`

With the Metal backend, small converted buffer copies (64 KiB or less) are packed into shared 4 MiB Metal buffers instead of each getting its own buffer, to avoid fragmentation and growth of the buffer heap.

- **Values:** `0`, `off` or `false` (trimmed) turn it off; any other value or unset leaves it on
- **When unset:** On.
- **Read in:** `crates/gdk-gpu/src/descriptor/metal.rs`

### `MACBOX_METAL_TARGET_EVICT`

When on, every 60 frames the runtime also frees render targets nobody has referenced or touched for 300 frames or more, even if total render-target memory is below the usual threshold. Setting 0 frees them only when that threshold is exceeded.

- **Values:** 0 turns it off (surrounding whitespace ignored); any other value or unset leaves it on
- **When unset:** On
- **Notes:** Kill switch for a default-on clean-up; the comment says it is aimed at targets abandoned after resolution changes or scene transitions.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_NMT_COPIES`

Chooses cheaper ways of copying the title's memory into the runtime's GPU-side copies at each submission, and how much detail the related log line shows.

- **Values:** Empty, `0` or `off`: off; `count`: extra counters only; `locks`: counters plus a shared (reader) lock where nothing changes; `wide`: counters plus copies of 8 MiB or more made in 4 MiB pieces on worker threads; any other value (for example `1`): `locks` and `wide` together (value is trimmed)
- **When unset:** `locks` on the native Metal backend (MACBOX_GPU=metal), off elsewhere; tools/macos/run.sh exports `locks` when the variable is not already set
- **`run.sh` sets it when unset:** `locks`
- **Notes:** The log line with copy time and bytes is always produced; the modes add detail or change locking and copy splitting. Read once.
- **Read in:** `crates/gdk-gpu/src/nmt_copies.rs`

### `MACBOX_NMT_PAGES`

Reduces how many pages of title memory are write-protected for change tracking: `copies` leaves memory shared in place with the GPU unprotected where shaders may not write it, `views` leaves pages mapped at more than 64 addresses unprotected, `heaps` stops tracking the title's shader-visible descriptor heaps. Unprotected pages count as always changed and are copied every time. `count` adds a log line every 5 seconds with write faults by cause.

- **Values:** A comma list of: empty, `0` or `off` (nothing); `count` (log line only); `copies`; `views`; `heaps`; `1`, `on` or `all` (= count, copies and views). Each of copies/views/heaps also turns the count on; an unknown word counts as `count`
- **When unset:** Count, copies and views on the native Metal backend; off otherwise. `tools/macos/run.sh` sets 1 when the backend is Metal and MACBOX_FAULT_TRACKING is 1, unless already set
- **`run.sh` sets it when unset:** `1` (Metal backend with `MACBOX_FAULT_TRACKING=1`)
- **Notes:** The module comment marks `heaps` as a picture risk (descriptors the title copies into its heaps as bytes are no longer mirrored, so a shader can read nothing) and it is never part of `1`; a warning is logged when it is on. The module's opening line still says `off by default`, but the rule defaults to count, copies and views on native Metal. The run.sh comment says full guarding of streaming memory stutters and that `0` guards everything as before.
- **Read in:** `crates/gdk-gpu/src/nmt_pages.rs`

### `MACBOX_NULL_PAGE`

A shader read of an address in the lowest 64 KiB of the title's address space (the null page) is no longer counted as a failed memory lookup. Without it, any such read makes the runtime discard, for that frame or submission, everything shaders wrote that should have gone back into the title's memory.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off in the runtime; tools/macos/run.sh exports `1` when the variable is not already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** MACBOX_POINTER_PAGES=2 or 3 turns on the same exemption. Writes to the null page are still dropped. tools/macos/test-wine.sh and tools/macos/f16-host-probe.sh unset it so tests do not inherit the launcher default. Read once.
- **Read in:** `crates/gdk-gpu/src/memory/pointer_pages.rs`

### `MACBOX_OPENED_FAULTS`

When a title write faults on a tracked page that another thread's fault has already opened, the fault handler recognises this from a lock-free table and returns without taking the tracking lock.

- **Values:** Any value other than `0` turns it on; `0` turns it off
- **When unset:** On with the native Metal backend (MACBOX_GPU=metal), off otherwise. `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** The table is fixed in size, so one page's entry may push out another's; that page's next fault then takes the lock as before. One doc comment still says `off by default`; the reader defaults it on for native Metal.
- **Read in:** `crates/gdk-gpu/src/watch.rs`

### `MACBOX_PARALLEL_COPIES`

Controls whether copies between title memory and its host-side copies (refreshes before a submission and copy-backs after it) are spread over the worker threads when there are several of them and they are large enough; with `0` the same copies run on one thread.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On
- **Notes:** Thresholds in the code: refreshes of at least 512 KiB in two or more pieces; copy-backs of at least 64 KiB, and only when the ranges do not overlap or alias. The comment says it changes only how many threads do the same copies. Can be flipped during a run with MACBOX_AB.
- **Read in:** `crates/gdk-gpu/src/shadow.rs`

### `MACBOX_PHYSICAL_TILES`

A diagnostics-build trial: each of the title's physical-page allocations is backed by a CPU-visible D3D12 heap and the title's views of those pages are remapped onto it, while the GPU still reads the pages through host copies.

- **Values:** Any value other than `0` turns it on in the runtime (documented as `1`); a test helper checks for exactly `1`
- **When unset:** Off.
- **Notes:** Only honoured in builds with the `diagnostics` feature. Refused with a warning if the Mach remap probe fails or cannot run (not under Rosetta, or no host device). MACBOX_ALIAS_PHYSICAL=cpu (and the gpu/verify modes) asks for the same heap backing in every build. The xmem.rs read is inside a test module.
- **Read in:** `crates/gdk-gpu/src/alias.rs`, `crates/gdk-hle/src/modules/xmem.rs`

### `MACBOX_POINTER_PAGES`

`1`: memory of the title that shaders reach only through computed addresses (for example ray-tracing structure nodes) gets a GPU-side copy from the next submission on, instead of reading as zero. `2` additionally treats reads of the null page as harmless (as MACBOX_NULL_PAGE=1); `3` additionally treats reads of addresses the title never allocated as harmless.

- **Values:** `1` | `2` | `3` (trimmed); anything else is off
- **When unset:** The GPU-side copies are off. The Metal backend's own use of the name (see Notes) is on.
- **Notes:** The total size of copies made this way is bounded by MACBOX_POINTER_PAGES_MB. Addresses that are not committed memory still get no copy. tools/macos/test-wine.sh and tools/macos/f16-host-probe.sh unset it for tests. The Metal backend's page bitmap reads it with its own rule: anything but `0` (trimmed), unset included, lets a GPU miss on a deferred page of a wrapped buffer commit that page; `0` turns this off as well. Read once.
- **Read in:** `crates/gdk-gpu/src/memory/pointer_pages.rs`, `crates/gdk-gpu/src/metal/pages.rs`

### `MACBOX_POINTER_PAGES_MB`

Limits the total size of the GPU-side copies that MACBOX_POINTER_PAGES may create over the whole run. Once the limit is reached, further such memory gets no copy and reads as zero, and a warning is logged once.

- **Values:** Any unsigned integer (MB, trimmed)
- **When unset:** Unset or not a number: 4096
- **Notes:** Only relevant with MACBOX_POINTER_PAGES on. Copies are never given back during a run, so this is a bound for the run, not a recycling budget. Read once.
- **Read in:** `crates/gdk-gpu/src/memory/pointer_pages.rs`

### `MACBOX_RELEASE_COPIES`

Lets the runtime free its host-side copies of title memory that nothing asked for lately. With `1` they go together with the host textures while Wine counts less than MACBOX_RAM_LOW of the computer's memory free, until MACBOX_RAM_FREE is; with `host...` they go while macOS itself reports less than `low` GB available, until `free` GB is. Either mode also logs a line every 5 s with what was given up.

- **Values:** `0` (off); `host`, `host:<low GB>` or `host:<low GB>:<free GB>` (GB values are floats from 0 to 1024, an invalid one falls back to its default); any other value, including `1` and an empty value, selects the Wine-count mode
- **When unset:** Off (idle host copies are never given up). In `host` mode `low` defaults to 15 GB and `free` to `low` + 2 GB; `free` is never below `low`
- **Notes:** The module comment says this is deliberately off unless set on this line of development (on by default unless `0` upstream) so a run with it is a clean comparison. Wine's free count includes inactive pages that macOS can only free by compressing or swapping, so it can read high while macOS is actually short; that is why the `host` mode exists. `host:0` gives nothing up but still writes the 5-second line. Read once.
- **Read in:** `crates/gdk-gpu/src/release_copies.rs`

### `MACBOX_SMALL_LOOSE_WINDOWS`

Title memory that is used as GPU memory without belonging to any buffer object is copied in aligned windows; this makes those windows 256 KiB instead of 4 MiB.

- **Values:** Any value other than `0` turns it on
- **When unset:** Off (4 MiB windows)
- **Notes:** The code comment states the trade-off: smaller windows keep fewer unused bytes but need more host buffers and page-table entries. Read once.
- **Read in:** `crates/gdk-gpu/src/shadow.rs`

### `MACBOX_SNAPSHOT_SPANS`

The runtime keeps a snapshot of the bytes covered by each GPU write a command list declares. With this on, a snapshot keeps only the bytes no earlier declaration of the same submission already covered, instead of merging overlapping declarations into one segment that is copied again every time it grows.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Only for unmarked writes (marked ones keep no snapshot). Read once. MACBOX_AB can flip it; a snapshot keeps the form its first capture took until copy-back empties it, so a flip affects the next ones. When on, the frame log line is tagged with the switch name.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_SYNC_EPOCH`

Before a submission the runtime refreshes the host's copies of the buffer ranges it uses. With this on, the refresh of a range is skipped when the title wrote none of its pages since the host copy last took them, which saves the locks and batch slot of a refresh that would copy nothing.

- **Values:** 1 (matched exactly, not trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Does nothing (a warning is logged) with MACBOX_FLIGHTS=1, where refreshes are requested while the previous submission is still running. MACBOX_AB can flip it per range, and refuses with MACBOX_FLIGHTS=1.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_UNIX_WATCH`

Installs a signal handler on the macOS side of the bridge that catches writes to memory pages the runtime is watching and reopens them directly, as a fast path for tracking which title memory changed. 0 leaves that handler out.

- **Values:** 0 turns it off; any other value, or leaving it unset, turns it on
- **When unset:** On in the bridge. tools/macos/run.sh sets 0 when it is unset (Metal backend), and tools/macos/test-metal.sh sets 0 for ARM64 runs.
- **`run.sh` sets it when unset:** `0` (Metal backend)
- **Notes:** The run.sh comment says the fast path misses about 93% of descriptor-heap faults, leaving shaders with stale or black textures and repeating frames, which is why the launcher turns it off. The Rust runtime logs a line when the fast path is active.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `crates/gdk-gpu/src/metal/mod.rs`

### `MACBOX_UNIX_WATCH_DRAIN`

Before asking whether a tracked range of title memory is unchanged, the runtime first takes in the pages queued by the Unix-side fault handler (MACBOX_UNIX_WATCH), when the tracking lock is free at that moment. `0` skips this step.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On
- **Notes:** A kill switch. The code comment says that without the drain a range could look unchanged for as long as nothing else took the lock (buffers of a movie written by the CPU were never seen as changed). Only relevant when the Unix-side fault handler has queued pages.
- **Read in:** `crates/gdk-gpu/src/watch.rs`

### `MACBOX_VETTED_PAGES`

Pages that were already confirmed to be the runtime's GPU memory when they were last write-protected are protected again after a write without asking the system what memory they are.

- **Values:** Any value other than `0` turns it on; `0` turns it off
- **When unset:** On with the native Metal backend (MACBOX_GPU=metal), off otherwise. `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** The remembered answer is dropped when the runtime maps or unmaps the pages or when nothing tracks them any more.
- **Read in:** `crates/gdk-gpu/src/watch.rs`

### `MACBOX_WATCH_RUNS`

When write-protecting a run of consecutive pages, the runtime asks the system about the whole run with one query when a single memory pool holds all of it, instead of asking page by page.

- **Values:** Any value other than `0` turns it on; `0` turns it off
- **When unset:** On with the native Metal backend (MACBOX_GPU=metal), off otherwise. `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** The code comment reports 9.7 ms a frame spent in the per-page query, 94 % of it here, under the tracking lock.
- **Read in:** `crates/gdk-gpu/src/watch.rs`

### `MACBOX_WITHHELD_COPIES`

Some GPU writes by shaders that use title memory are deliberately kept out of the title's memory (withheld). Where buffers are shared with the host without a copy (MACBOX_ALIAS_BUFFERS, or views with MACBOX_ALIAS_PHYSICAL=gpu) such writes land in title memory anyway. `1` gives a range its own host copy from the first time that is seen to happen; `all` does so in advance for every range such a shader binds for writing through a root view.

- **Values:** 1 | all (whitespace trimmed); anything else, including 0 and empty, is off
- **When unset:** Off
- **Notes:** Only acts on aliased memory. The comments describe `all` as for comparison. Counts appear on the frame log's 'withheld writes' line, and the first 10 ranges taken out of aliasing are logged as warnings. Read once.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_XMEM_WRITE_WATCH`

With `0`, memory the title reserves through the console memory allocator is no longer marked for write watching, while page tracking stays on for everything else. Write watching is what lets the GPU side copy only the pages the title wrote since its last copy.

- **Values:** `0` turns it off (exact match); any other value (or unset) leaves it on
- **When unset:** On whenever write-fault page tracking is enabled (and the allocation is not a placeholder reservation).
- **Notes:** The comment calls it a measurement switch. It only applies to reservations at an address the runtime chooses, and has no effect when page fault tracking is off. Read on every such allocation.
- **Read in:** `crates/gdk-hle/src/modules/xmem.rs`

## Textures

### `MACBOX_DEPTH_NO_TWIN`

A console depth texture is kept as two host textures (one usable as depth, one readable and writable by shaders). With this on, the copy between them that a command list would make only because it cannot know which side is newer is left to the submission, which knows and copies nothing when neither side is out of date.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off (each command list makes its own copies, one per use that needs the other side)
- **Notes:** Despite the name, the second texture itself is always kept: the comment says the host cannot make a shader-writable view of a depth-stencil texture. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/twin.rs`

### `MACBOX_DIRTY_ROWS`

When the title writes into part of a texture whose memory is being tracked, only the rows of the written memory pages are converted and uploaded to the GPU instead of the whole sub-image.

- **Values:** Any value other than `0` turns it on (including empty); `0` is off
- **When unset:** Off when unset.
- **Notes:** One of the switches MACBOX_AB can flip (per texture refresh). The comment says the path came from another port where it is on by default; here it is off by default.
- **Read in:** `crates/gdk-gpu/src/texture.rs`

### `MACBOX_FAIR_DUE`

In the queue of textures waiting for background creation (the heap worker), slots being retried and slots never looked at yet are served alternately one for one, so a backlog of retries cannot starve newly visible textures. `0` restores the older order that serves retries first.

- **Values:** `0` turns it off; any other value or unset leaves it on
- **When unset:** On.
- **Notes:** The queue belongs to the background heap worker (MACBOX_HEAP_WORKER). Slots the GPU reported reading are always served first.
- **Read in:** `crates/gdk-gpu/src/descriptor/host.rs`

### `MACBOX_HEAP_WORKER`

Moves the creation and CPU-side conversion of textures that shaders reach through the descriptor heap by index onto one dedicated background thread, instead of doing that work on the thread that submits commands. Textures bound through tables are still handled synchronously.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off.
- **Notes:** A submission carrying uploads the worker staged is not left to run unwaited on the GPU. MACBOX_FLIGHTS_WITH=alias is refused while this is on, because the worker reads texture memory at any time. Its queue is tuned by MACBOX_FAIR_DUE and MACBOX_RELOOK_MS. A periodic log line reports the worker's busy time.
- **Read in:** `crates/gdk-gpu/src/heap_worker.rs`

### `MACBOX_METAL_BC_CASTS`

Block-compressed host textures are created so that they can only be viewed as their sRGB or non-sRGB partner format; texture memory the title reuses in a different block-compression format gets a separate host texture of its own.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **`run.sh` sets it when unset:** `1`
- **Notes:** Works only under Wine; elsewhere a warning says it does nothing. Reason given in the comments: Metal views block-compressed memory only in its own compression and aborts the process (SIGABRT 0x80000101) on a view in another. Side effect stated in the comments: a copy that asked for a same-family cast (for example BC5 unsigned as signed) no longer finds it in the list. Read once, at the first colour host texture.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_METAL_CLEAN_VERIFY`

Turns on a faster check of whether texture memory changed before re-uploading it: pages known to be all zero are compared with zero instead of being hashed, and an upload whose full check finds no change is skipped. `alternate` switches the fast check on and off in 30-second blocks so the two can be compared in one run.

- **Values:** 1 | alternate; anything else is off
- **When unset:** Off in the code; tools/macos/run.sh sets 1 for the Metal backend
- **`run.sh` sets it when unset:** `1` (Metal backend)
- **Notes:** The periodic frame summary reports fast_verify_frames, zero_page_hits and clean_plan_skips for it.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_METAL_DETILE_BATCH`

Consecutive texture uploads that need converting from the console's tiled layout to a linear one are grouped into chunks of up to 32 MiB, each done in one GPU compute pass followed by one copy pass. 0 uses the one-job-at-a-time conversion pipeline instead.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METAL_GPU_DETILE`

When on, console textures stored in the console's tiled memory layout are converted to the plain layout by a GPU compute shader; turning it off does the conversion on the CPU.

- **Values:** 0 | false | off | no (also FALSE, OFF, NO) turn it off; any other value or unset leaves it on
- **When unset:** On
- **Notes:** Kill switch for a default-on path.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_METAL_GPU_DETILE_PAGED`

When on, GPU texture layout conversion also reads streaming textures whose source memory spans several separately registered blocks directly, without a copy; turning it off copies such textures into staging buffers on the CPU first.

- **Values:** 0 | false | off | no (also FALSE, OFF, NO) turn it off; any other value or unset leaves it on
- **When unset:** On
- **Notes:** Kill switch; a refinement of MACBOX_METAL_GPU_DETILE.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_METAL_RT_NO_PFV`

When on, simple render and depth targets (single-sample, one mip level, not arrays, with a fully specified format) are created without the capability to be viewed in a different pixel format. Setting 0 gives them that capability again.

- **Values:** 0 turns it off (exact match); any other value or unset leaves it on
- **When unset:** On
- **Notes:** RT here means render target. With it on, a request to view such a texture in another format, type or channel order is refused and a warning naming this switch is logged (first 8 times).
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_METAL_TRIM_MIPS`

When on, a streamed texture whose largest mip levels are not yet backed by memory is created without those levels. Setting 0 creates the full texture.

- **Values:** 0 turns it off (exact match); any other value or unset leaves it on
- **When unset:** On
- **Notes:** Kill switch for a default-on memory saving.
- **Read in:** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_METAL_WRITABLE_TEX_HEAPS`

Puts textures the GPU writes to (render targets and shader-writable textures) back into shared memory heaps. By default each of them gets an allocation of its own.

- **Values:** A value starting with 1 turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The comment gives the reason for the default: a heap hands a freed texture's memory to the next texture, and a write still bound to the freed one then lands in the new texture.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_NMT_EVICT_MS`

Sets the longest interval between two full passes that free unused GPU textures and buffer copies, when that pass is paced by MACBOX_NMT_TEX=evict (or `1`/`all`).

- **Values:** Any unsigned integer (milliseconds, trimmed), capped at 60000
- **When unset:** Unset or not a number: 1000
- **Notes:** Only used when the `evict` part of MACBOX_NMT_TEX is on. Even then the pass runs every frame while the last full pass found GPU or system memory short. Read once.
- **Read in:** `crates/gdk-gpu/src/nmt_tex.rs`

### `MACBOX_NMT_TEX`

Enables cheaper ways of refreshing textures from the title's memory and of freeing unused ones: `compare` detects changes by comparing with kept bytes instead of hashing, `micro` converts whole 256-byte tiles at a time, `evict` runs the freeing pass at most every MACBOX_NMT_EVICT_MS. `count` only adds a log line every five seconds that splits the time spent.

- **Values:** Comma-separated words (each trimmed): `count`, `compare`, `micro`, `evict`, and `1` or `all` for everything; `compare`, `micro` and `evict` each also turn on `count`; unknown words (including `0` and `off`) are ignored
- **When unset:** Off, except that on the native Metal backend (MACBOX_GPU=metal) the `micro` detiling path is enabled by default when the variable is not set at all
- **Notes:** Setting the variable to any value (even `0`) removes the Metal-backend default for `micro` unless `micro` is listed. Read once at start-up so the detiler knows the mode before the first texture.
- **Read in:** `crates/gdk-gpu/src/nmt_tex.rs`

### `MACBOX_PLACED_AT_ONCE`

Decides what happens when the title rewrites a descriptor slot with a view of a texture placed in its memory. Off, the slot stays null until a shader has read it, which can show as one submission of zeros (an object black for a frame). `1` makes the view immediately if the host texture already exists; `keep` also lets a slot keep its previous view until it is read; `all` always makes it immediately, creating the host texture if needed (more memory); `read` behaves as `keep` but makes slots immediately if a shader read them within the last MACBOX_PLACED_READ_FRAMES frames.

- **Values:** 1 | keep | all | read (whitespace trimmed); anything else, including 0 and empty, is off
- **When unset:** Off
- **Notes:** MACBOX_AB can flip it (side B is off where side A is on, else `all`, or an explicit value); the read history for `read` is also kept when MACBOX_AB names `MACBOX_PLACED_AT_ONCE=read`.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`, `crates/gdk-gpu/src/placed_read.rs`

### `MACBOX_PLACED_READ_FRAMES`

With MACBOX_PLACED_AT_ONCE=read, sets how recently (in presented frames) a shader must have read a descriptor-heap slot for a newly written texture view in that slot to be created immediately, together with its texture, rather than left empty until first read.

- **Values:** A whole number greater than 0 (presented frames, trimmed)
- **When unset:** 0 or not a number: 60
- **Notes:** Only used when MACBOX_PLACED_AT_ONCE is set to `read`. A slot not read within the window still reads zeros for one submission on its first read. Read once.
- **Read in:** `crates/gdk-gpu/src/placed_read.rs`

### `MACBOX_PLACED_TWIN`

When the title creates a second, read-only texture view over memory that another texture of the same shape is rendered or written into by the GPU, the view is made to show that written texture itself, so the GPU's writes are visible through it. Without it the two get separate host textures and the reader never sees what was written.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Unset in the runtime: off (a separate host texture is made for such a view). `tools/macos/run.sh` sets it to 1 unless already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** Applies only to placed views with automatic layout whose start address, dimensions, sample count and element size match the written texture (the code marks this as a shortcut). The code comment describes the fault it works around as reflections whose history was never seen by the lighting pass. Logs each matched address once (up to 64).
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_RELAY_TEXTURES_AHEAD`

With overlapping submissions (MACBOX_LANDER=2), refreshing a texture from the title's memory no longer waits for an in-progress submission that only might write that memory indirectly. The texture is re-read later if that submission turns out to have written there.

- **Values:** `1` (trimmed) is on; anything else is off
- **When unset:** Off
- **Notes:** Only acts with MACBOX_LANDER=2. Stated cost: until the re-read, submissions prepared in the meantime sample the older texture bytes. At most 256 such refreshes are tracked at once; beyond that a refresh waits. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/textures_ahead.rs`

### `MACBOX_RELAY_UPLOADS`

With overlapping submissions (MACBOX_LANDER=2), texture uploads use several upload lists and staging pools taken in turn, so a submission that uploads textures waits only for the earlier submission that last used the same slot to finish on the GPU, not for every earlier uploading submission to be fully completed.

- **Values:** `1` (4 slots) | `2`, `3` or `4` (that many slots); anything else is off (value is trimmed)
- **When unset:** Off (one upload list and staging pool)
- **Notes:** Always off unless MACBOX_LANDER=2 is active. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/uploads.rs`

### `MACBOX_RELOOK_MS`

Upper bound on how long the background texture worker backs off before looking again at a descriptor slot whose texture memory was not ready. It is converted to frames and clamped to between 16 and 1024 frames.

- **Values:** Any unsigned integer (milliseconds, trimmed); anything that does not parse falls back to the default
- **When unset:** 20000
- **Notes:** Only used by the background heap worker (MACBOX_HEAP_WORKER).
- **Read in:** `crates/gdk-gpu/src/descriptor/host.rs`

### `MACBOX_SAMPLER_REDUCTION`

With the Metal backend, texture samplers that ask for minimum or maximum filtering (used for example on depth pyramids) are mapped to Metal's min/max reduction mode. `0` makes them average as before.

- **Values:** `0` (exact match) turns it off; any other value or unset leaves it on
- **When unset:** On.
- **Notes:** The first few such samplers are logged with whether the switch is on. The README says the mapping applies on macOS 26 and later; that condition was not seen in the function read.
- **Read in:** `crates/gdk-gpu/src/descriptor/metal.rs`

### `MACBOX_TEXTURE_BACK_GRACE`

After the title stops reading a texture through a CPU mapping, GPU writes to that texture keep being copied back to title memory for this many more frames; after that the texture is treated as cold and is caught up once when it is next mapped for reading.

- **Values:** An unsigned integer number of frames (trimmed); anything else is ignored
- **When unset:** 120
- **Notes:** The grace period is applied on the native Metal backend; on the other backend a texture that was ever mapped for reading stays copied back (resource.rs `read_mapped`). The copy-back itself only happens when MACBOX_TEXTURE_BACK is on (texback.rs `wanted`). Read once.
- **Read in:** `crates/gdk-gpu/src/resource.rs`

### `MACBOX_TEXTURE_ONCE_PER_FRAME`

Textures that have already been uploaded and whose memory is not write-tracked are checked for changes at most once per presented frame instead of at every command-list submission.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off (checked on every command-list submission)
- **Notes:** The code comment says submissions can number about 35 a frame where write tracking is off. Newly created or not yet readable textures are still checked at every submission until their first upload. Can be flipped during a run with MACBOX_AB.
- **Read in:** `crates/gdk-gpu/src/texture.rs`

### `MACBOX_TEX_FOLLOW_MIN`

With the Metal backend, texture uploads and write tracking for a texture in title memory cover only the detail levels the title's currently live views describe, instead of every level down to the finest one ever seen. This suits titles that stream in finer detail levels over time.

- **Values:** `1` (exact match) turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The choice is fixed per texture when the texture is made. Widening to a finer level is immediate; narrowing waits MACBOX_TEX_FOLLOW_NARROW_FRAMES frames. Counters go to the periodic Metal CPU breakdown log line as `fol=[...]`. tools/macos/test-wine.sh unsets it before running tests.
- **Read in:** `crates/gdk-gpu/src/follow_mip.rs`

### `MACBOX_TEX_FOLLOW_NARROW_FRAMES`

With MACBOX_TEX_FOLLOW_MIN=1, how many frames the coarser followed detail level must persist before write tracking of the finer levels is dropped. 0 narrows at the next upload pass.

- **Values:** Any unsigned integer number of frames (trimmed); anything that does not parse falls back to the default
- **When unset:** 8
- **Notes:** Only relevant with MACBOX_TEX_FOLLOW_MIN=1. tools/macos/test-wine.sh unsets it before running tests.
- **Read in:** `crates/gdk-gpu/src/follow_mip.rs`

### `MACBOX_TEX_SKIP_UNNAMED`

With MACBOX_TEX_FOLLOW_MIN=1, a texture that has never been uploaded and that no live descriptor currently refers to is left out of the periodic upload passes; it is uploaded later, when a descriptor names it again or something else needs it.

- **Values:** `1` (exact match) asks for it; anything else is off
- **When unset:** Off.
- **Notes:** Ignored with a warning unless MACBOX_TEX_FOLLOW_MIN=1. The module comment lists a counter (`found=`) that must stay 0 for cases where such a texture becomes GPU-written before anything could upload it. tools/macos/test-wine.sh unsets it before running tests.
- **Read in:** `crates/gdk-gpu/src/follow_mip.rs`

### `MACBOX_UNMAPPED_SPLIT`

When a write-tracked texture is refreshed from title memory, parts lying on pages with nothing mapped are treated as zeros without attempting a copy, and a texture level that was already all zeros over them is not read, hashed or converted again.

- **Values:** Any value other than `0` turns it on (documented as `1`)
- **When unset:** Off
- **Notes:** Can be flipped during a run with MACBOX_AB. Logged once when on.
- **Read in:** `crates/gdk-gpu/src/texture.rs`

## Descriptors

### `MACBOX_CENSUS_BATCH`

During a descriptor-heap sync (the step that rebuilds host descriptor slots after the title rewrote them), the bookkeeping updates for slots made by the general path and for slots set to null are also held back and entered 256 at a time, instead of taking the bookkeeping lock once per slot.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Does nothing (a warning is logged) unless MACBOX_CENSUS_FAST=1 is also set. Read once, at the first view heap. Every held update is entered before the sync pass returns. Not in the list of switches MACBOX_AB can flip.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_CENSUS_FAST`

Reduces lock contention in the bookkeeping of which resources a descriptor heap's views refer to: the ranges written through unordered-access views are kept apart with a cached answer, and heap synchronisation enters its slots in batches rather than taking one lock per slot. What is drawn is meant to stay the same.

- **Values:** `1` (trimmed) turns it on; anything else is off
- **When unset:** Off.
- **Notes:** Read once, at the first view heap. MACBOX_AB refuses to flip it. MACBOX_CENSUS_BATCH=1 does nothing without it.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HEAP_DEFER_GUARD`

With the Metal backend, the memory pages of the title's descriptor heap that were opened for writing during a frame stay writable until the next frame instead of being write-protected again at every submission; only those pages are rescanned. This cuts repeated write faults and protection calls.

- **Values:** `1` (trimmed) turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The config is consumed only in the Metal descriptor-heap sync path. MACBOX_HEAP_DEFER_MAX_SUBMITS caps how many submissions in a row are deferred.
- **Read in:** `crates/gdk-gpu/src/descriptor.rs`

### `MACBOX_HEAP_DEFER_MAX_SUBMITS`

With MACBOX_HEAP_DEFER_GUARD=1, the most consecutive submissions within one frame whose descriptor-heap pages are left unprotected before the pages are write-protected again.

- **Values:** Any unsigned 32-bit integer (trimmed); anything that does not parse falls back to the default
- **When unset:** 64
- **Notes:** 0 parses as 0, which means no submission is deferred. Only has an effect together with MACBOX_HEAP_DEFER_GUARD=1.
- **Read in:** `crates/gdk-gpu/src/descriptor.rs`

### `MACBOX_HEAP_FAST_SKIP`

Changes how a written descriptor-heap page is examined during synchronisation: the page is read once and slots that are empty or already verified are passed over without taking the view lock.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off.
- **Notes:** The code comment says it is off unless asked for because the surrounding sync code has changed since, it has not been run in a live run here, and a tester of another port reported loading screens that froze with it. Used only when heap reports (MACBOX_HEAP_REPORTS) are not deciding.
- **Read in:** `crates/gdk-gpu/src/descriptor.rs`

### `MACBOX_HEAP_LOCKS`

Changes the locking used when host descriptor-heap slots are rebuilt: instead of one lock per heap, slots are spread over 16,384 locks and their contents over 64 separately locked pieces, so several threads can rebuild slots at once. `count` changes nothing and only logs how often and how long threads waited for the locks.

- **Values:** Empty or `0`: off; `count`: keep the single lock and only count waits; any other value (documented as `1`): per-slot locks plus counting
- **When unset:** Off: one lock per descriptor heap guards all its slots.
- **Notes:** The form is chosen when a heap is made. Required by MACBOX_HEAP_SYNC_THREADS. The value is not trimmed. Counters appear in the frame log line under `heap locks`.
- **Read in:** `crates/gdk-gpu/src/descriptor/slots.rs`

### `MACBOX_HEAP_REPORTS`

Lets the title's own writes into its descriptor heap report which slots they changed, so synchronisation can look at just those slots instead of scanning whole written pages. `check` keeps the page scan and only compares it with the reports.

- **Values:** Empty or `0`: off; `check`: compare only; any other value (documented as `1`): use the reports
- **When unset:** Off: descriptor-heap changes are found by scanning written memory pages.
- **Notes:** The module comment says the fast path requires a producer that registers complete coverage of the title's stores, that the bundled launcher has no such producer and uses page scanning. If only some of the title's store sites are patched, the reports are compared rather than used, with a warning. In the use form the written pages are still scanned every MACBOX_HEAP_REPORTS_EVERY frames as a fallback.
- **Read in:** `crates/gdk-gpu/src/descriptor/reports.rs`

### `MACBOX_HEAP_REPORTS_EVERY`

With MACBOX_HEAP_REPORTS in its use form, how many frames pass between the fallback full scans of the descriptor heap's written pages.

- **Values:** Any unsigned integer number of frames (trimmed); values below 1 become 1; anything that does not parse falls back to the default
- **When unset:** 8 frames; 30 frames when unset and the Metal backend is on.
- **Notes:** If set to something that does not parse, the result is 8 even on Metal (the Metal default of 30 applies only when unset).
- **Read in:** `crates/gdk-gpu/src/descriptor/reports.rs`

### `MACBOX_HEAP_SYNC_FAST`

Speeds up the step that mirrors the title's descriptor heaps into host descriptors before each submission: changed 64 KiB heap pages are scanned together in parallel with quick skips of slots already verified, buffer views are prepared in a CPU-side staging heap and copied over in bulk, and bookkeeping is updated in place.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** MACBOX_AB can flip it (read once per heap-sync pass; the comment says both sides leave the same state). With the switch or its A/B, the frame log gets a 'heap sync fast' line with timings and slot counts.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_HEAP_SYNC_THREADS`

Lets several threads rebuild the changed slots of a descriptor heap side by side during synchronisation; passes with fewer than 96 changed slots still run on one thread.

- **Values:** An unsigned integer thread count (trimmed); 2 or more turns it on, capped at 8; unset, 0, 1 or not a number means one thread
- **When unset:** Off: descriptor-heap sync runs on the submitting thread alone.
- **Notes:** Only takes effect with MACBOX_HEAP_LOCKS set to its per-slot-lock form; otherwise it is left off with a warning, because with a single slot lock the threads would only wait for each other. The count includes the syncing thread itself.
- **Read in:** `crates/gdk-gpu/src/descriptor/pool.rs`

### `MACBOX_METAL_SHADOW_GPU_SYNC`

With the Metal backend, some typed buffer views (three-channel 32-bit data widened to four channels, or views at unaligned offsets) are served from a converted copy. This chooses how that copy follows GPU writes to its source memory: by default each live copy is refreshed on the GPU at most once per frame, before the first part of the frame that reads typed buffers; with `1` every tracked GPU write marks the copies it overlaps for refresh, also within a frame; with `0` the copy is filled once on the CPU when it is made and never refreshed.

- **Values:** `1`, `true`, `on`, `yes`, `TRUE`, `ON`, `YES` (trimmed) select write-tracked refresh; `0`, `false`, `off`, `no`, `FALSE`, `OFF`, `NO` select the CPU-only fill; anything else (including empty) is the default
- **When unset:** Refresh once per frame on the GPU.
- **Read in:** `crates/gdk-gpu/src/descriptor/metal.rs`

### `MACBOX_QUICK_SYNC`

Enables two CPU-side speed-ups of the step that mirrors the title's descriptor heaps into host descriptors. `maps` keeps the heap bookkeeping in faster hash maps; `views` resolves each distinct buffer view of a heap page with one lookup and reuses it for every slot that holds it. `1` enables both, `0` neither. The comments state that neither changes what a slot shows.

- **Values:** 0 | 1 | maps | views (matched exactly, not trimmed); any other value behaves as unset
- **When unset:** Both parts on under Wine, both off otherwise
- **Notes:** MACBOX_AB can flip only the views part (read once per heap-sync pass); the maps form is chosen when a heap is made. The resolved state is logged once at info level.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_RAW_VIEWS_512MIB`

Keeps raw (untyped) buffer views limited to 512 MiB under Wine, as before the limit was raised to 2 GiB.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Depends on Wine: under Wine raw buffer views may span up to 2 GiB; elsewhere they are always limited to 2^27 elements (512 MiB).
- **Notes:** The comment explains the larger limit is needed so a view starting more than 512 MiB into a large aliased title buffer does not read zeros. No effect outside Wine.
- **Read in:** `crates/gdk-gpu/src/descriptor/host.rs`

### `MACBOX_TABLE_MEMO`

Within one command list, a descriptor-table entry that was already prepared for an earlier draw is remembered and not prepared again while nothing it depends on has changed. The verify form still does the full preparation on every hit and counts cases where it would have made a difference (expected to be zero).

- **Values:** `1` (skip remembered entries) | `2` or `verify` (prepare anyway and check); trimmed; anything else is off
- **When unset:** Off.
- **Notes:** Never remembered: unordered-access buffer views, three-channel buffer views, and textures whose memory another title texture writes. A per-frame log line reports lookups and hits.
- **Read in:** `crates/gdk-gpu/src/draw/table_memo.rs`

### `MACBOX_VIEW_INLINE`

Descriptor records store certain views whole instead of as an index into a global view table: `1` does so for constant-buffer views, `all` also for views of placed memory. This keeps the table from growing for the whole run; the module notes cite about 1 GB after four minutes and about 40 ms a frame of lock waits without it.

- **Values:** 1 | all (whitespace trimmed); anything else, including 0, is off
- **When unset:** Off in the runtime (every view is an entry of the view table). tools/macos/run.sh exports `all` when it is unset.
- **`run.sh` sets it when unset:** `all`
- **Notes:** Read once. Not in the list of switches MACBOX_AB can flip. The frame log's view table line shows the mode. A test comment in crates/gdk-gpu/src/descriptor/metal.rs calls the inline path 'the default', which matches the run.sh default rather than the code default.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_VIEW_SHAPE_PADDING`

When recording the description of a buffer or texture view, the unused padding words between its fields are zeroed so that uninitialised bytes do not make every view look like a new kind. `0` leaves those words as the title had them.

- **Values:** `0` (trimmed) turns the clearing off; any other value or unset leaves it on
- **When unset:** On: padding words are cleared.
- **Notes:** The comment warns that without the clearing the table of view kinds grows without bound and overflows into the view table.
- **Read in:** `crates/gdk-gpu/src/descriptor/inline.rs`

### `MACBOX_WIDENED_IN_PLACE`

At each buffer barrier of a command list, the writes recorded through writable views since the last barrier are added to the list's running history in place, instead of copying the whole history and the new writes into a fresh list every time. The comments cite 50 to 90 ms a frame of allocating and freeing memory without it in one workload, and say the same writes arrive in the same order.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Read once, at the first barrier. MACBOX_AB can flip it per title list (a host list keeps its side from reset to close).
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

## Frame generation

### `MACBOX_ASYNC_PRESENT`

While frame generation is running, each pair of frames (the generated one and the real one) is handed to a background presenter thread, so waiting for the display's next drawable does not hold up the thread that encodes the next frame. Turning it off presents on the calling thread instead.

- **Values:** 0, off or false (off/false in any letter case) turn it off; any other value, including an empty one, leaves it on
- **When unset:** On.
- **Notes:** Only has an effect when MetalFX frame interpolation is enabled and supported (MACBOX_METALFX_FG, macOS 26 or later, bridge built against an SDK that has the frame interpolator).
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_AUTO_BIAS`

Adds a measured correction to how long the real frame is held back after a generated frame, to make up for displays that show it sooner than requested. Turning it off uses the uncorrected hold time.

- **Values:** 0, off or false (off/false in any letter case) turn it off; any other value leaves it on
- **When unset:** On.
- **Notes:** The correction is clamped to 0..35 ms. The code comment says the shortfall is seen in fullscreen direct-to-display presentation (about 16.7 ms on a 120 Hz display) and that windowed mode is left untouched.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_AUTO_UI`

Chooses how on-screen UI is kept from being distorted by generated frames when frame generation takes its motion data from the title's own render passes (MACBOX_FG_AUTO=1). mask generates frames from copies of the image taken before the UI was drawn and shows the real frame's pixels wherever UI is detected; zero-motion generates from the final images but with no motion where a pixel did not change; off generates from the final images as they are.

- **Values:** Off, 0 or none -> off; zero-motion, zero or zm -> zero-motion; anything else -> mask (letter case ignored)
- **When unset:** Mask
- **Notes:** Read by both the bridge and the Rust runtime (the Rust side also trims whitespace). Only applies to MACBOX_FG_AUTO=1; frame generation fed by the title's upscaler always uses the final images. The Rust comment says zero-motion is handled by the bridge alone.
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`, `crates/gdk-gpu/src/fg_auto.rs`, `tools/macos/metal-bridge.sh`

### `MACBOX_FG_AUTO_UI_BARS`

In the mask mode of MACBOX_FG_AUTO_UI, black bars at the top and bottom or at the sides of the final image (letterbox and pillarbox bars) are treated as UI, so generated frames leave them untouched. 0 turns this off.

- **Values:** 0 or 1 (any other value, or an empty one, means the default)
- **When unset:** 1
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_AUTO_UI_DILATE`

How far, in pixels, the detected UI area is grown outward in the mask mode of MACBOX_FG_AUTO_UI, so that text edges and translucent boxes are not distorted by generated frames.

- **Values:** An integer from 0 to 32 (pixels); anything else means the default
- **When unset:** 6
- **Notes:** The mask works on 4x4-pixel blocks: the value is rounded to blocks as (value + 2) / 4, so 0 and 1 give no growth and 6 gives two blocks.
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_AUTO_UI_EPS`

How much any colour channel must differ between the final image and the copy taken before the UI was drawn for a 4x4-pixel block to count as UI in the mask mode of MACBOX_FG_AUTO_UI.

- **Values:** A decimal number from 0 to 1 (parsed with strtof); out of range or not finite means the default
- **When unset:** 0.008 (two steps of an 8-bit colour channel)
- **Notes:** A value that is set but not a number (including an empty one) parses as 0, which is in range: every differing block then counts as UI.
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_AUTO_UI_HOLD`

How many real frames a block of the image stays marked as UI after UI was last detected there, in the mask mode of MACBOX_FG_AUTO_UI, so that fading UI is not distorted by generated frames.

- **Values:** An integer from 0 to 120 (real frames); anything else means the default
- **When unset:** 8
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_AUTO_UI_PRE`

Picks which copy of the image without UI the mask mode of MACBOX_FG_AUTO_UI uses: the presented image as it was before the first render pass drew into it (before), or as that pass left it (after). auto takes both and switches between them from a measurement of how much each differs from the final image.

- **Values:** After or auto (letter case ignored); anything else means before
- **When unset:** Before
- **Notes:** Per the code comment, auto falls back from before to after only when before differs from the final image over more than 60% of it while after differs over less than half that, for more than 2 s, and switches back when before stays below 30% for 2 s; every switch resets the interpolation history. With before or after only that one copy is taken. With before, the bridge logs a hint once (`fg auto: with the copy before the first pass ...`, suggesting after or auto) when masked frames whose mask covered over 60% of the image have lasted 30 s longer in all than those under 30%.
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_AUTO_UI_STRICT`

In the mask mode of MACBOX_FG_AUTO_UI, 1 skips interpolation for a frame that has no copy of the image without UI, instead of interpolating the final image with the UI in it. Both presentation paths then start again from the next usable pair of frames, so fewer frames may be shown.

- **Values:** 0 or 1 (read with strtol; any other value, or an empty one, means the default)
- **When unset:** 0: such a frame is interpolated from the final image.
- **Notes:** Only matters with MACBOX_FG_AUTO=1 and MACBOX_FG_AUTO_UI=mask. Motion calibration still uses matching frame pairs when interpolation is skipped. Read once per process.
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_AUTO_UI_ZM`

In the mask mode of MACBOX_FG_AUTO_UI, the frame interpolator is told there is no motion under the UI mask. 0 turns this off, so it gets the scene's motion there too.

- **Values:** 0 or 1 (any other value, or an empty one, means the default)
- **When unset:** 1
- **Read in:** `tools/macos/metal-bridge-fg-auto.sh`

### `MACBOX_FG_ENQUEUE_BLOCK`

Restores the older behaviour in which handing a frame pair to the background presenter always waits until the previously queued pair has been picked up. By default a pair that is still waiting may be replaced by the newer one (counted as a skipped generated frame) when that cannot cause a GPU deadlock.

- **Values:** 1, on or true (on/true in any letter case) turn it on; anything else is off
- **When unset:** Off.
- **Notes:** Only relevant on the background present path (see MACBOX_ASYNC_PRESENT).
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_HOLD_GRID`

The time the real frame is held back after a generated frame is rounded to a whole number of display refresh periods (minus a small margin), so it lands on a refresh instead of slipping to the next one. 0 restores the unrounded hold (pace ratio times the base frame time, capped by the maximum hold).

- **Values:** 0, off or false (off/false in any letter case) turn it off; any other value leaves it on
- **When unset:** On.
- **Notes:** With the grid on, the bridge logs the refresh period it rounds to. The hold is never below 4 ms. The comment says the grid prevents a 33 ms base frame at 60 Hz from turning into a two-refresh hold and a 50 ms period.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_MAX_HOLD_MS`

Upper limit on how long the real frame is held back after a generated frame. 15.5 restores the older, shorter limit.

- **Values:** A decimal number of milliseconds from 4 to 100 (parsed with atof); anything outside that range means the default
- **When unset:** 45
- **Notes:** The comment says the old 15.5 ms cap gave an uneven 1:3 cadence (visible judder) at 15-20 base frames per second, and that 45 ms keeps the cadence even down to about 11.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_PACE_RATIO`

The share of the title's frame time for which the generated frame is shown before the real frame replaces it (hold = ratio x base frame time, before rounding to the refresh grid and capping).

- **Values:** A decimal number from 0.20 to 0.55 (parsed with atof); anything outside that range means the default
- **When unset:** 0.48
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_PACE_SOURCE`

present makes frame-generation pacing estimate the title's frame time from the interval between present calls, as it did before.

- **Values:** Present (letter case ignored); any other value means the default
- **When unset:** The title's own frame cadence, measured from the GPU finish times of one command buffer per title frame; the interval between present calls is used only while there is no recent measurement.
- **Notes:** The comment says the present-interval estimate includes the bridge's own pacing delays, so one late frame could feed back into the hold and lock the pipeline at 20 FPS.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_FG_REFRESH_HZ`

Overrides the display refresh rate that frame-generation pacing rounds its hold times to (see MACBOX_FG_HOLD_GRID).

- **Values:** A decimal number of hertz from 20 to 500 (parsed with atof); anything else is ignored
- **When unset:** The refresh period the display reports for the window's screen; 60 Hz when that is unknown.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_METALFX_FG_MV_SCALE`

Overrides the horizontal and vertical scale applied to the title's motion vectors before frame generation uses them.

- **Values:** Two decimal numbers separated by a comma, X,Y (parsed with sscanf "%f,%f"); anything else is ignored
- **When unset:** The motion-vector scale that comes with each snapshot (the title's upscaler input, or the calibrated units under MACBOX_FG_AUTO=1).
- **Notes:** Read only when MACBOX_METALFX_FG is on and the interpolator is available. When set, the automatic calibration of motion units under MACBOX_FG_AUTO=1 is skipped. The first-snapshot log line marks the scale as coming from this variable.
- **Read in:** `tools/macos/metal-bridge.sh`, `tools/macos/metal-bridge-submit.sh`

## Upscaling

### `MACBOX_FIDELITYFX_SPATIAL`

With `0`, the runtime's built-in Metal upscaler (MetalFX) does not take over the title's FidelityFX upscaling calls. The calls then go to the PC FidelityFX build in MACBOX_FIDELITYFX_DIR if one is given, else to the title's own FidelityFX DLLs.

- **Values:** `0` turns it off (whitespace trimmed); any other value (or unset) leaves it on
- **When unset:** On when MACBOX_GPU is exactly `metal` (which tools/macos/run.sh sets by default); the native Metal upscaler is never used with another backend.
- **Notes:** Despite the name it gates the whole native Metal upscaler, whose default mode is temporal (see MACBOX_FIDELITYFX_METALFX). Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/fidelityfx/spatial.rs`

### `MACBOX_METALFX_AUTO_EXP`

Lets the MetalFX temporal upscaler work out exposure by itself when the title asked for automatic exposure or supplied no exposure texture. By default the bridge always gives it an explicit exposure value (the title's, or a constant 1.0).

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The comment says MetalFX automatic exposure blacks out or corrupts frames whenever the HDR colour buffer contains an infinite value, which is why it is opt-in.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METALFX_JITTER_SIGN`

Flips the sign of the sub-pixel camera jitter offsets the bridge passes to the MetalFX temporal upscaler, on one or both axes.

- **Values:** -1 or -- (negate both axes), +- (negate Y only), -+ (negate X only); any other value changes nothing
- **When unset:** Both signs unchanged.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METALFX_MV_SIGN`

Flips the sign of the motion-vector scale the bridge passes to the MetalFX temporal upscaler, on one or both axes. The same flipped scale goes into the motion data captured for frame generation.

- **Values:** -1 or -- (negate both axes), +- (negate Y only), -+ (negate X only); any other value changes nothing
- **When unset:** Both signs unchanged.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

## Display

### `MACBOX_FRAME_HZ`

Overrides the frame interval the title asks for with one derived from the given rate, changing how often the frame clock ticks. A log line reports the override.

- **Values:** A positive unsigned integer (frames per second; not trimmed); 0 or anything that does not parse is ignored
- **When unset:** The frame interval the title requests is used (1/60 s if the title asks for 0).
- **Notes:** The parsing helper is named `test_interval` and the variable has no doc comment and is not in the documentation tables, which suggests it is meant for testing. Read each time the title sets its frame interval. Not established from the code: the intended audience (testing versus end users).
- **Read in:** `crates/gdk-gpu/src/frame.rs`

### `MACBOX_MAX_PENDING_PRESENTS`

Sets how many finished frames may be queued for presentation at once; the thread presenting a frame waits while that many are already queued.

- **Values:** 1, 2 or 3 (surrounding whitespace ignored); any other value is ignored
- **When unset:** 2
- **Notes:** Not established from the code: the code has no comment on why one would change it; the description comes from the wait loop that follows the read.
- **Read in:** `crates/gdk-gpu/src/metal/queue.rs`

### `MACBOX_METAL_CONSERVATIVE`

On the native Metal backend, a draw whose pipeline asks for conservative rasterization (which Metal lacks) is repeated at sub-pixel viewport offsets to approximate it: 9 times the draws with 3 samples per axis (half-pixel steps), 25 times with 5 (quarter-pixel steps).

- **Values:** An unsigned integer (trimmed): `2` or `3` gives 3 samples per axis; `4` or more gives 5 samples per axis; `0`, `1` or anything else is off
- **When unset:** Off (1 sample, no repeated draws)
- **Notes:** Only an approximation: a triangle smaller than the step can still be missed, and it suits only shaders whose writes can safely be repeated. Without it, light binning done with small proxy geometry can drop lights from whole screen tiles. Read once.
- **Read in:** `crates/gdk-gpu/src/list/metal.rs`

### `MACBOX_NO_DEPTH_WRITE`

Every graphics pipeline whose pixel shader is listed is created with depth writing turned off; its depth test, stencil and all other state stay as the title specified.

- **Values:** Comma-separated 16-hex-digit pixel shader hashes (trimmed, case-insensitive); entries of any other form are dropped with a warning
- **When unset:** Unset or empty: no pipeline is changed
- **Notes:** Applied once per pipeline at creation, and also to pipelines of a replayed recording. The variable's text is mixed into the tag of the pre-build pipeline list. Read once at start-up.
- **Read in:** `crates/gdk-gpu/src/pipeline/no_depth_write.rs`, `crates/gdk-gpu/src/pipeline/library.rs`

## Rendering

### `MACBOX_METAL_MERGE_PASSES`

Consecutive render passes that draw to the same targets are kept in one Metal render pass, and a pass that only clears a colour target is folded into the pass that follows it. 0 encodes every pass of the title as its own Metal pass.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METAL_OPT_CB_STORES`

A render pass does not write its colour output back to memory when the pass right after it clears the same target, saving GPU work.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off in the bridge; tools/macos/run.sh sets 1 when it is unset.
- **`run.sh` sets it when unset:** `1`
- **Notes:** The comment says the store is kept when a later GPU read of the target could be moved ahead of that clear.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_METAL_TBDR_PIPELINE`

When a render pass has to wait for the render pass before it, only its fragment (pixel shading) stage waits, so its vertex work can overlap with the earlier pass; a pass that follows an explicit barrier still waits in full. 0 makes every stage of such a pass wait.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `tools/macos/metal-bridge-mtl4-cmd.sh`

## Mesh shaders

### `MACBOX_METAL_MESH_ICB`

Runs of GPU-driven mesh-shader draws of at least the minimum length are packed on the GPU into one Metal indirect command buffer and executed in one call, instead of one draw call per record.

- **Values:** An integer (parsed with atoi): 0 or less off; 1 on with a minimum run of 2 draws; 2 or more on with that minimum run length
- **When unset:** Off.
- **Notes:** Needs an Apple 7 family or later GPU with tier 2 argument buffers and a compute SIMD width of 32; otherwise the bridge logs that the mesh ICB is unavailable. tools/macos/tests/metal-mesh-icb.sh runs its check with the value 1.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_MTL4_MESH_WAR`

On the Metal 4 command path, before each mesh-shader draw the bridge points slot 30 of the mesh (and object) stage argument table at one of two alternating addresses in a small scratch buffer. 0 skips that step.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Notes:** Only used with MACBOX_METAL4_CMD=1 and a bridge built with Metal 4 support. Not established from the code: why the step is needed; the code has no comment on it, only the macro name M4_MESH_DIRTY_WAR, which suggests a workaround that forces the argument table to count as changed.
- **Read in:** `tools/macos/metal-bridge-mtl4-cmd.sh`

## Ray tracing

### `MACBOX_BVH_BUILDER`

Lets the title's ray-tracing acceleration-structure builder (a set of compute shaders run every frame) execute, using specially translated versions of its shaders, and only in frames where all of them are ready. `keep` is the same but does not permanently stop the builder when the host GPU aborts a submission while it ran.

- **Values:** `1` | `keep` (trimmed); anything else is off
- **When unset:** Off in the runtime; tools/macos/run.sh exports `1` when the variable is not already set
- **`run.sh` sets it when unset:** `1`
- **Notes:** With `1`, the builder is stopped for the rest of the run after a GPU-aborted submission in a frame where it ran, or when a required shader variant is missing. With the switch off, the builder is held back whenever the 64-wide shader splitting switches (MACBOX_HALVES_LOCAL, MACBOX_HALVES_SHARED_LDS) are active, and otherwise runs only when all its pipelines are made. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/builder.rs`

### `MACBOX_BVH_MISS`

Translates every ray-tracing acceleration-structure (BVH) node test so that it reports a miss without reading the node, so the title's rays find nothing. The shader-emitter comment says it is for hosts where the title's acceleration structures are never built.

- **Values:** 1 (whitespace trimmed) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Changes shader translation, so the shader cache keys on it and MACBOX_AB refuses to flip it (MACBOX_BVH_ prefix). The doc comment mentions whole 8x8 tiles of reflections coming back dark in heavy test scenes; Not established from the code: whether that describes the picture with the switch on or the problem the switch was meant to investigate.
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_METAL_HW_RT_ALL`

Extends hardware ray-query substitution to the listed shader sites that have a per-hit callback body, replacing each with a single opaque hardware query that skips the callback loop. With it on, the title's original structure-build call is also no longer forwarded to the console builder library.

- **Values:** 1 or true (true case-insensitive) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Only has an effect when MACBOX_METAL_HW_RT and MACBOX_METAL_HW_RT_SHADERS are both on. The mode is part of the cache key of the affected shaders.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`, `crates/gdk-shader/src/emit/sites.rs`

### `MACBOX_METAL_HW_RT_CANDIDATES`

Substitutes hardware ray queries at shader sites with a per-hit callback body while keeping the callback loop (used for alpha-tested geometry), instead of leaving those sites on software traversal.

- **Values:** 1 or true (true case-insensitive) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Only has an effect when MACBOX_METAL_HW_RT and MACBOX_METAL_HW_RT_SHADERS are both on. The code comment says it is off by default because these callback loops run slower than software traversal on Apple Silicon. Like MACBOX_METAL_HW_RT_ALL, it also stops the original build call from being forwarded.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`, `crates/gdk-shader/src/emit/sites.rs`

### `MACBOX_METAL_HW_RT_MASK`

Limits hardware ray-query substitution to the selected entries of the built-in shader list, so individual shaders can be switched back to software traversal.

- **Values:** An unsigned 64-bit integer, decimal or hex with a 0x prefix; bit N enables entry N of the built-in list of ray-tracing shaders; unparseable values mean all
- **When unset:** All entries enabled
- **Notes:** Only the first 64 list entries can be masked. Only has an effect when MACBOX_METAL_HW_RT and MACBOX_METAL_HW_RT_SHADERS are both on. The mask is part of the cache key of the affected shaders.
- **Read in:** `crates/gdk-shader/src/emit/sites.rs`

### `MACBOX_METAL_HW_RT_SHADERS`

In shaders on a built-in list, replaces the console's inlined software ray traversal with hardware ray queries, and binds the Metal hardware ray-tracing structures to those shaders instead of the title's raw structure buffer.

- **Values:** 1 or true (true case-insensitive) turns it on; anything else is off
- **When unset:** Off
- **Notes:** Requires MACBOX_METAL_HW_RT to be on as well; otherwise it does nothing. Affected shaders get their own cache entries, so toggling it does not invalidate other cached shaders.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`, `crates/gdk-shader/src/emit/sites.rs`

### `MACBOX_METAL_RT_COMPACT`

When on, static hardware ray-tracing geometry structures are compacted in the background once they total 64 MiB or more, to use less memory. Setting 0 skips compaction.

- **Values:** 0 turns it off (exact match); any other value or unset leaves it on
- **When unset:** On
- **Notes:** Only matters when hardware ray tracing (MACBOX_METAL_HW_RT) is on.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`

### `MACBOX_METAL_RT_FAST_INTERSECT`

Static ray-tracing geometry structures (those neither refitted nor dynamic) are built with Metal's prefer-fast-intersection option, trading build time for faster ray queries. 0 builds them with no preference.

- **Values:** 0 turns it off; any other value leaves it on
- **When unset:** On.
- **Notes:** Applies only when the bridge was built against a macOS 26 SDK and runs on macOS 26 or later; otherwise no preference is used either way.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_METAL_RT_REFIT_FAST_BUILD`

Ray-tracing geometry structures that are refitted or marked dynamic are built with Metal's prefer-fast-build option, trading ray query speed for faster builds.

- **Values:** 1 turns it on; anything else is off
- **When unset:** Off.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

### `MACBOX_METAL_RT_SCRATCH_PER_JOB`

Gives each build of a batch of bottom-level ray-tracing structures its own range of the scratch buffer instead of all of them sharing offset 0, so Metal can run the builds side by side instead of one after another. A batch whose ranges add up to more than a cap (MACBOX_METAL_RT_SCRATCH_PER_JOB_MIB) shares offset 0 as before.

- **Values:** 1 turns it on (exact match); anything else is off
- **When unset:** Off: every build of a batch uses offset 0.
- **Notes:** The code calls it experimental. The cap limits the ranges, not the memory: a single larger build still grows the scratch buffer. A build that needs no scratch gets offset 0. The ray-tracing batch benchmark (MACBOX_RT_BATCH_BENCH) reads it too, to label its output. Read once per process.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `crates/gdk-gpu/src/metal/bvh_builder.rs`

### `MACBOX_METAL_RT_SCRATCH_PER_JOB_MIB`

With MACBOX_METAL_RT_SCRATCH_PER_JOB=1, the most scratch memory, in MiB, the separate ranges of one batch of ray-tracing structure builds may add up to; a larger batch shares offset 0.

- **Values:** An integer from 1 to 256 (read with strtol); any other value means the default
- **When unset:** From the GPU's recommended working set: 16 up to 12 GiB, 32 up to 20 GiB, 64 above that or when it is unknown.
- **Notes:** Only used with MACBOX_METAL_RT_SCRATCH_PER_JOB=1. Worked out once, on first use. A GPU test reads it too, to size its batch below the cap.
- **Read in:** `tools/macos/metal-bridge-submit.sh`, `crates/gdk-gpu/src/metal/bvh_builder.rs`

### `MACBOX_METAL_RT_SKIP_STATIC_TLAS`

When on, a request to rebuild the top-level ray-tracing scene structure is skipped if its instances, transforms and referenced geometry are identical to the previous build. Setting 0 rebuilds every time.

- **Values:** 0 turns it off (exact match); any other value or unset leaves it on
- **When unset:** On
- **Notes:** Only matters when hardware ray tracing (MACBOX_METAL_HW_RT) is on.
- **Read in:** `crates/gdk-gpu/src/metal/bvh_builder.rs`

### `MACBOX_METAL_RT_TLAS_USAGE`

Chooses the build preference for the top-level ray-tracing structure (the one that holds the scene's instances): faster to build, or faster to trace.

- **Values:** Fast (prefer fast build) or none (no preference); any other value means the default
- **When unset:** Prefer fast intersection on macOS 26 or later (when built against a macOS 26 SDK), no preference on macOS 15.
- **Notes:** The refit option is still added whenever the title asks for an updatable structure.
- **Read in:** `tools/macos/metal-bridge-submit.sh`

## Submission

### `MACBOX_METAL_SHARED_ORDER`

Makes each command buffer on the main queue wait for the one before it through a shared event, as before. By default the wait uses a plain Metal event, which leaves no GPU idle time between command buffers.

- **Values:** A value starting with 1 turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The comment puts the idle time of a shared-event wait at about 75 microseconds per command buffer. With the default, a GPU fault switches the waits to the shared event for the rest of the run.
- **Read in:** `tools/macos/metal-bridge.sh`

### `MACBOX_MTL4_SYNC_MODE`

Chooses how the Metal 4 command path (MACBOX_METAL4_CMD=1) makes one encoder's GPU work finish before the next encoder's starts: with fences between encoders, with queue-wide barriers, or with both.

- **Values:** Queue or 0 -> queue barriers only; both or 2 -> fences and queue barriers; any other non-empty value -> fence
- **When unset:** Fence
- **Notes:** Only compiled in when the bridge was built with Metal 4 support.
- **Read in:** `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_MTL4_WAIT_SECS`

How long the Metal 4 command path waits for a free slot in its ring of command buffers before it logs a timeout and gives up on that wait.

- **Values:** An integer number of seconds (parsed with atoi), limited to 6..60
- **When unset:** 20
- **Notes:** Only used with MACBOX_METAL4_CMD=1 and a bridge built with Metal 4 support. A non-numeric value parses as 0 and becomes 6.
- **Read in:** `tools/macos/metal-bridge-mtl4-cmd.sh`

### `MACBOX_PREP_FLUSH`

Changes how the runtime refreshes its buffer copies before a submission: all memory pages involved are write-protected first in one locked step, then the copies are made without that lock on worker threads and the submitting thread together, instead of each copy taking the lock separately.

- **Values:** Empty, `0` or `off`: off; any other value (including `verify`) is on (value is trimmed)
- **When unset:** Off
- **Notes:** Described as protecting the same pages and copying the same bytes as before, only faster. This switch has no separate verify mode. A log line beside the serial-path line reports what it did. Read once.
- **Read in:** `crates/gdk-gpu/src/prep_cut.rs`

### `MACBOX_PREP_GATHER`

The scan over all textures referenced by the descriptor heaps, done before every submission to decide what to upload, is done once and reused until a heap's textures, a host texture or the frame changes; only the parts that can change between submissions are looked at again each time.

- **Values:** Empty, `0` or `off`: off; `verify`: compute both ways, use the old result and count differences; any other value: on (value is trimmed)
- **When unset:** Off
- **Notes:** With `verify` the differences counted should be 0 if the reuse rule holds. Read once.
- **Read in:** `crates/gdk-gpu/src/prep_cut.rs`

### `MACBOX_PREP_NULLS`

When the title overwrites a descriptor-heap slot with data that is no longer a valid view, the runtime keeps the host view the slot had instead of clearing it, until a real view is written there again, a draw reads it through a table, or its texture is freed. This avoids clearing many slots every frame.

- **Values:** Empty, `0` or `off`: off; `verify`: on, and count affected slots a shader later reads; any other value: on (value is trimmed)
- **When unset:** Off
- **Notes:** Slots whose view tracks shader writes are still cleared as before. The rule assumes no shader reads such a slot as a descriptor; `verify` counts reads that break it (expected 0). Read once.
- **Read in:** `crates/gdk-gpu/src/prep_cut.rs`

## Asynchronous submission

### `MACBOX_ASYNC_HEAP_SYNC`

While the host GPU is still running a submission, the runtime already re-creates the descriptor-heap entries the title has rewritten, in repeated rounds separated by the given pause, so less of that work is left to do before the next submission.

- **Values:** Empty or `0`: off; a whole number greater than 1: on with that many milliseconds between rounds; `1` or any other non-number: on with 8 ms (value is not trimmed)
- **When unset:** Off
- **Notes:** Does nothing without MACBOX_ASYNC_SUBMIT=1. Each round write-protects the heap pages it processed again, so every round costs the title's threads a page fault per page they keep writing. Entries that view textures the title placed itself are left for the normal sync. Not established from the code: a test doc comment says the launcher sets it, but no launcher script in this checkout does. Read once.
- **Read in:** `crates/gdk-gpu/src/descriptor/ahead.rs`

### `MACBOX_ASYNC_PREWARM`

While the host GPU is still running a submission and the next command lists are already known, the buffer copies those lists will need are brought up to date early, except for buffers the running submission may write.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Does nothing without MACBOX_ASYNC_SUBMIT=1. Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited.rs`

### `MACBOX_ASYNC_SETTLE_ALL`

With MACBOX_ASYNC_SUBMIT=1, every queue Signal call and every queue wait that is not yet satisfied first completes the submission still running on the host GPU, regardless of which queue it belongs to or what it still has to write back. This is a more conservative rule kept for comparison.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Overrides MACBOX_ASYNC_SIGNALS (that switch is ignored when this one is on), except that with MACBOX_FLIGHTS or MACBOX_LANDER the Signal-behind behaviour stays on. Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited.rs`

### `MACBOX_ASYNC_SIGNALS`

With MACBOX_ASYNC_SUBMIT=1, a queue Signal call issued behind a submission still running on the host GPU returns immediately; the title's fence value advances later, when that submission has been completed.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off, unless MACBOX_FLIGHTS or MACBOX_LANDER is active (both turn this behaviour on by themselves)
- **Notes:** Does nothing without MACBOX_ASYNC_SUBMIT=1, is ignored with MACBOX_ASYNC_SETTLE_ALL=1, and needs the runtime's own background thread to exist (it is what completes the submission when nothing else does). Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited.rs`

### `MACBOX_ASYNC_SUBMIT`

The title's GPU submissions return before the host GPU has run them, so the title's thread keeps going while the GPU works. The remaining work of a submission (checking it ran, copying shader results back into the title's memory, releasing resources) is done later, at the first point where something needs it.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off (each submission is waited for before the title's thread continues)
- **Notes:** Base switch for MACBOX_ASYNC_HEAP_SYNC, MACBOX_ASYNC_PREWARM, MACBOX_ASYNC_SIGNALS, MACBOX_ASYNC_SETTLE_ALL, MACBOX_FLIGHTS and MACBOX_LANDER, none of which act without it. At most one submission is left running at a time unless MACBOX_LANDER=2. Not applied to submissions run list by list for GPU timing or in capture frames. The MACBOX_AB toggle refuses to flip it at run time. Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited.rs`

### `MACBOX_FLIGHTS`

With MACBOX_ASYNC_SUBMIT=1, the title's next submission is prepared while the previous one is still running on the host GPU; the previous one is completed at the first preparation step that could observe or disturb its pending results, at the latest just before the next one is sent.

- **Values:** On for any value other than `0` (including empty); `0` or unset is off
- **When unset:** Off
- **Notes:** Does nothing without MACBOX_ASYNC_SUBMIT=1. Still only one submission on the GPU at a time. Mutually exclusive with MACBOX_LANDER (the lander turns itself off). Log messages state that zero-copy title buffers (MACBOX_ALIAS_BUFFERS) are turned off with it unless MACBOX_FLIGHTS_WITH=alias is given, and that the GPU side of MACBOX_ALIAS_PHYSICAL stays off. The MACBOX_AB toggle refuses to flip it. Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited/flights.rs`

### `MACBOX_FLIGHTS_FOOTPRINT`

Changes how, with MACBOX_FLIGHTS, the runtime works out the set of memory the still-running submission may write: `fast` reuses sets kept incrementally per descriptor heap instead of walking every heap entry each time. `verify` computes it both ways, uses the old result and reports differences on the log line.

- **Values:** `fast` | `verify` (case-insensitive, trimmed); empty, `0`, `off` or `walk` is off; any other value logs a warning and is off
- **When unset:** Off (the set is recomputed by a full walk each time)
- **Notes:** Only meaningful with MACBOX_FLIGHTS=1 (and therefore MACBOX_ASYNC_SUBMIT=1). Intended to give the same result as the walk, faster. Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited/flights/footprint.rs`

### `MACBOX_FLIGHTS_WITH`

Selects optional extensions of MACBOX_FLIGHTS. `alias` keeps the title's buffers zero-copy while submissions overlap and gives overlapping texture uploads a second upload list; `writes` also lets write declarations on such buffers be made beside the running submission; `uploads` or `uploads2` let texture uploads proceed without completing the running submission first (two different rules).

- **Values:** Comma-separated list of names (case-insensitive, trimmed): `alias`, `writes`, `uploads`, `uploads2` are built in; `copies`, `ring`, `relay`, `present` are recognised but refused as not in this build; unknown names are refused with a warning
- **When unset:** Unset or empty: none of the increments
- **Notes:** Does nothing (with a warning) unless MACBOX_FLIGHTS and MACBOX_ASYNC_SUBMIT are on. `writes`, `uploads` and `uploads2` each need `alias`; `uploads2` is refused when `uploads` is also listed. `alias` is refused when the background heap worker (MACBOX_HEAP_WORKER=1) is on. The doc comment says MACBOX_AB cannot flip it. Read once.
- **Read in:** `crates/gdk-gpu/src/host/unwaited/flights.rs`

### `MACBOX_LANDER`

With `1`, a dedicated thread copies what a finished submission's shaders wrote back into the title's memory while the submitting thread prepares the next submission; `verify` adds a check of the copied pages. With `2`, several submissions may run on the host GPU at once and are completed in send order by that thread; `verify2` keeps the normal path and only runs the bookkeeping of mode 2 beside it for checking.

- **Values:** `1` | `verify` | `2` | `verify2` (exact match, not trimmed); anything else is off
- **When unset:** Off
- **Notes:** Needs MACBOX_ASYNC_SUBMIT=1 and MACBOX_FLIGHTS off, otherwise it is turned off with a warning. Modes `2` and `verify2` are also refused when MACBOX_FREE_LOCKS is on or MACBOX_ALIAS_PHYSICAL=gpu is active. Mode `2` is the precondition for all MACBOX_RELAY_* switches. Read once.
- **Read in:** `crates/gdk-gpu/src/host/lander.rs`

### `MACBOX_RELAY_DECLARE_ALL`

With overlapping submissions (MACBOX_LANDER=2), a new submission that declares it will write a (non zero-copy) buffer copy no longer waits for an earlier in-progress submission that might write the same buffer but declared nothing on it.

- **Values:** `1` (trimmed) is on; anything else is off
- **When unset:** Off
- **Notes:** Only acts with MACBOX_LANDER=2. The module notes that some cases still wait (two declaring submissions on one buffer, unmarked declarations, copy-back spans, pages left open by MACBOX_NMT_PAGES). Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/declare_all.rs`

### `MACBOX_RELAY_GPU_COPIES`

With overlapping submissions (MACBOX_LANDER=2), a memory copy the title requests that would otherwise have to wait for an in-progress submission is instead performed on the GPU, in order, at the start of the next submission, so the CPU does not wait.

- **Values:** `1` (on) | `verify` (keep the old CPU path and check the GPU result against it); anything else is off (value is trimmed)
- **When unset:** Off
- **Notes:** Always off unless MACBOX_LANDER=2 is active. Only copies meeting the module's conditions qualify (not a move, source and destination apart, destination inside one zero-copy buffer, no page shown at a second address, and others); the rest use the old path. If no command list can be made for the copies they are made on the CPU with a warning. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/gpu_copies.rs`

### `MACBOX_RELAY_HEAPS_ALL`

Restores the older, wider estimate of what an in-progress submission may write when submissions overlap (MACBOX_LANDER=2): every descriptor heap its pipelines index is counted as possibly written, not only heaps a pipeline may write through. This makes more later work wait for that submission.

- **Values:** `1` (trimmed) is on; anything else is off
- **When unset:** Off (only descriptor heaps a pipeline may write through are counted)
- **Notes:** A switch back to earlier behaviour for comparison. Only relevant with MACBOX_LANDER=2 or verify2. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/heaps.rs`

### `MACBOX_RELAY_LISTS`

Caps how many host command lists may be in progress on the GPU at once when several submissions overlap (MACBOX_LANDER=2). When a new submission would exceed the cap, it waits for the oldest in-progress submissions to complete first.

- **Values:** Any unsigned integer (count of host command lists; trimmed; 0 is raised to 1)
- **When unset:** Unset or not a number: 64
- **Notes:** Only matters with MACBOX_LANDER=2. In-progress lists keep their upload memory, scratch and dynamic slots until they complete, so a higher cap holds more memory. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay.rs`

### `MACBOX_RELAY_MARKS`

With overlapping submissions (MACBOX_LANDER=2), each submission whose shaders record which memory pages they wrote gets its own slot for those records, so it can be sent to the GPU without waiting for the previous such submission to be examined.

- **Values:** `1` (4 slots) | `2`, `3` or `4` (that many slots); anything else is off (value is trimmed)
- **When unset:** Off (0 slots)
- **Notes:** Always off unless MACBOX_LANDER=2 is active. If the slots cannot be created a warning is logged and submissions wait as before. A slot is reused only after its last submission has been examined, so some waiting remains. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/marks.rs`

### `MACBOX_RELAY_READ_AHEAD`

With overlapping submissions (MACBOX_LANDER=2), a memory copy or fill requested by the title that only reads memory an in-progress submission might still write no longer waits for that submission. The bytes read are checked once that submission has completed; with `1` the first mismatch turns the waiting back on for the rest of the run.

- **Values:** `1` (on) | `count` (always read ahead, only count mismatches); anything else is off (value is trimmed)
- **When unset:** Off
- **Notes:** Only acts with MACBOX_LANDER=2. Stated risk: a read that went ahead of a submission that does change those bytes uses the old bytes for that one submission. Reads longer than 64 KiB, or more than 4096 kept reads at once, wait as before. Read once.
- **Read in:** `crates/gdk-gpu/src/host/relay/ahead.rs`

## Performance

### `MACBOX_BATCH_CLAMPS`

Before the GPU runs an indirect draw, a small compute pass bounds its arguments. With `hoist` those passes for a run of indirect draws are moved ahead of the draws instead of sitting between every two draws (which interrupts the render pass each time); with `1` a run's bounding passes are also merged into a single dispatch.

- **Values:** `1` (hoist and batch) | `hoist` (hoist only); anything else is off (value is trimmed)
- **When unset:** Off in the code when unset. The macOS launcher script sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** One of the switches MACBOX_AB can flip. MACBOX_DISPATCH_CLAMPS=1 only has an effect when this switch hoists (`1` or `hoist`).
- **Read in:** `crates/gdk-gpu/src/mac_switches.rs`

### `MACBOX_BIND_CACHE`

When the title binds the same set of render targets and depth target that is already bound, the host bind call is skipped. `0` makes every bind go through again.

- **Values:** `0` (exact match) turns it off; any other value or unset leaves it on
- **When unset:** On.
- **Notes:** No doc comment on the switch itself; the effect is taken from the one place it is tested, in the render-target binding path of draw.rs.
- **Read in:** `crates/gdk-gpu/src/draw.rs`

### `MACBOX_CLAMP_IDLE_PRIO`

When a title thread asks for idle priority, gives it 'lowest' priority instead. Under Wine on macOS idle priority maps to a background class that gets almost no CPU while other work runs, which could stall title startup for minutes. By default under Wine this happens only during startup: once the title presents frames of steady 3D rendering (30 consecutive new frames with at least 100 draws each, polled every 100 ms, or 3600 presented frames in all), the threads that were raised get idle priority back and later requests are passed on unchanged. `0` keeps the priority the title asked for from the start.

- **Values:** `0`, `off`, `false` or `no` (trimmed, case-insensitive) turn it off; `startup` raises idle threads only until steady rendering as described; any other non-empty value raises them for the whole run
- **When unset:** `startup` when running under Wine, off otherwise (an empty value counts as unset).
- **Notes:** The startup mode exists only in the Windows build (which is what runs under Wine). Read once per process, on the first priority change.
- **Read in:** `crates/gdk-hle/src/modules/kernel.rs`

### `MACBOX_COALESCE_PIECES`

Normally each of the title's command queues sends its ready work to the host GPU as a separate submission. With this on, ready work from all queues is gathered into one host submission where the order of CPU-side effects can be kept, reducing the number of submissions and waits.

- **Values:** `1` (trimmed) turns it on; anything else is off
- **When unset:** Off.
- **Notes:** The comment notes it is on by default in the upstream port it came from but off here. MACBOX_JOIN_LISTS caps how many command lists are joined. Windows builds only.
- **Read in:** `crates/gdk-gpu/src/hold/joined.rs`

### `MACBOX_JOIN_LISTS`

With MACBOX_COALESCE_PIECES=1, the most host command lists that one joined submission may gather across queues. Consecutive work from a single queue is never split to honour it.

- **Values:** Any unsigned integer of 1 or more (trimmed); 0 or anything that does not parse falls back to the default
- **When unset:** 64
- **Notes:** Only relevant with MACBOX_COALESCE_PIECES=1.
- **Read in:** `crates/gdk-gpu/src/hold/joined.rs`

### `MACBOX_METAL_AMORTIZE_VIEW_PRUNE`

With the Metal backend, a large cache of texture descriptor entries is swept for dead entries again only after it has grown further, instead of on every insertion once it is over its size limit. This reduces CPU time spent sweeping.

- **Values:** Any value other than `0` turns it on (documented as `1`); `0` is off
- **When unset:** Off in the code when unset. The macOS launcher script sets it to 1 for the Metal backend unless already set.
- **`run.sh` sets it when unset:** `1` (Metal backend)
- **Notes:** Lookups always validate their own entry, so stale entries are not used either way.
- **Read in:** `crates/gdk-gpu/src/descriptor/metal.rs`

### `MACBOX_METAL_BUFFER_CACHE`

With the Metal backend, enables a 4,096-entry per-thread cache of resolved buffer descriptors so the same buffer view is not translated again within a frame.

- **Values:** `1` (exact match) turns it on; anything else is off
- **When unset:** Off in the code when unset. The macOS launcher script sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** A cached entry is reused only within the same frame and memory-mapping epoch and while its backing mapping is alive. The code comment calls it opt-in only.
- **Read in:** `crates/gdk-gpu/src/descriptor/metal.rs`

### `MACBOX_SLOT_STEPS`

At submission, the per-descriptor-slot checks a command list owes are looked up in batches of 128 under one lock take instead of one lock take each, and fewer clock reads are made. `verify` does the batched lookup and the old one and counts where they differ, using the old answer.

- **Values:** Empty, `0` or `off` (off); `batch` or `1`; `verify`; any other value logs a warning and counts as off
- **When unset:** Off: each step is looked up on its own, as before; the steps are still counted for a log line every 5 seconds
- **Notes:** The module comment says a list run with a gate (MACBOX_FLIGHTS) keeps the old way. The batching relies on the title not rewriting a descriptor slot that submitted lists still read; `verify` exists to count violations.
- **Read in:** `crates/gdk-gpu/src/slot_steps.rs`

## Shader cache

### `MACBOX_LIBRARY_MAP`

The on-disk library of compiled host pipelines (hundreds of megabytes) is memory-mapped from its file and saved through a mapping, instead of being read into and serialised from process memory. Setting `0` restores the older in-memory handling.

- **Values:** `0` turns it off; unset or any other value leaves it on
- **When unset:** On
- **Notes:** Kill switch for a memory saving: the comment measured a mapped 512 MiB file adding 8 MB to the process footprint under Wine on macOS versus 520 MB when read into a buffer. A file that cannot be mapped is read into memory regardless. Read once.
- **Read in:** `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_METAL_MTL4_COMPILER`

Setting 0/off makes the bridge compile and archive GPU pipelines with the Metal 3 interfaces even where the Metal 4 compiler is available.

- **Values:** 0, off or false (off and false case-insensitive) turn it off; any other non-empty value means automatic and also counts as an explicit choice (see When unset)
- **When unset:** Automatic: on when the bridge was built with Metal 4 support, macOS is 26 or later and the GPU supports the Metal 4 feature family; otherwise off. Unset or empty, the bridge also keeps a warm Metal 3 pipeline cache: when the Metal 4 cache folder has no saved archive and the Metal 3 one has, it stays on Metal 3 and logs `preserving warm Metal 3 pipeline archive`, unless MACBOX_PREBUILD=1, MACBOX_PREWARM_ALL=1 or MACBOX_METAL4_CMD is on.
- **Notes:** It can only switch the Metal 4 compiler off: a value such as 1 does not force it on where the automatic check fails, but it does skip the warm-cache rule above (the log suggests 1 or tools/macos/prewarm.sh to move to Metal 4). The Metal 4 and Metal 3 compilers use differently named cache folders. The bridge logs `pipeline compiler=metal4` or `metal3` at start-up.
- **Read in:** `tools/macos/metal-bridge-mtl4.sh`

### `MACBOX_METAL_MTL4_FLUSH_BATCH`

How many not yet saved pipelines accumulate in a Metal 4 pipeline archive before the bridge schedules writing it to disk.

- **Values:** An integer (parsed with strtol), limited to 1..4096
- **When unset:** 256; 512 in pre-build mode (MACBOX_PREBUILD=1).
- **Notes:** Used only when the bridge was built with Metal 4 support and archive writing is enabled. A non-numeric value parses as 0 and becomes 1.
- **Read in:** `tools/macos/metal-bridge-mtl4.sh`

### `MACBOX_PREBUILD`

Offline pre-build mode for the Metal pipeline cache: pipelines are compiled straight into cache archive files by several parallel builders and no usable run-time pipeline is returned, so it is for filling the cache, not for playing.

- **Values:** 1 turns it on (exact match); anything else is off
- **When unset:** Off
- **Notes:** In this mode the periodic archive flush is skipped because the builders write full 200-pipeline files themselves. Among the listed occurrences only a test sets it; no launcher script does. Not established from the code: which user-facing command, if any, is meant to set it.
- **Read in:** `crates/gdk-gpu/src/metal/mod.rs`, `crates/gdk-gpu/src/pipeline.rs`, `tools/macos/metal-bridge.sh`

## Storage

### `MACBOX_DSTORAGE_MULTI_HANDLE`

When turned off, all DirectStorage reads of a file go through the single handle the file was opened with, instead of one independent handle per concurrent worker. The extra handles exist so that file locking does not serialize parallel reads of one archive.

- **Values:** `0`, `off` or `false` (whitespace trimmed) turn it off; anything else leaves it on
- **When unset:** On: each concurrent read worker opens its own read-only handle to the file.
- **Notes:** Read each time a title opens a DirectStorage file. Independent of this switch, the extra handles are also abandoned for a file if reopening it fails.
- **Read in:** `crates/gdk-hle/src/modules/dstorage.rs`

### `MACBOX_DSTORAGE_NORMAL_PRIO`

When on, the DirectStorage worker threads (file reads and decompression) keep normal thread priority instead of being lowered below normal.

- **Values:** `1`, `on` or `true` (whitespace trimmed) turn it on; anything else is off
- **When unset:** Off: DirectStorage worker threads run at below-normal priority.
- **Notes:** The comment says the workers are lowered by default so background decompression does not starve the title's render thread and the Metal submit worker.
- **Read in:** `crates/gdk-hle/src/modules/dstorage.rs`

### `MACBOX_DSTORAGE_OPTIONS`

When on, a DirectStorage queue that the title created with auto-submit disabled is only submitted when the title calls Submit (or when it is full while the title waits to enqueue). Without it every queue submits itself when half full.

- **Values:** `1` turns it on (exact match); anything else is off
- **When unset:** Off in the runtime; tools/macos/run.sh sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** The comment says that without it, self-submitting queues hold back their reads into physical pages, whose page lists the title may not have written yet. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/dstorage.rs`

### `MACBOX_DSTORAGE_ORDER`

When on, DirectStorage requests that a queue is holding back keep their original enqueue order. Without it, held reads into physical pages and status entries behind them are ordered only at the title's Submit, after plain reads queued later.

- **Values:** Any value other than `0` turns it on
- **When unset:** Off in the runtime; tools/macos/run.sh sets it to 1 unless already set.
- **`run.sh` sets it when unset:** `1`
- **Notes:** The comment says that without it a status entry waits for later reads and can report their failure. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/dstorage.rs`

## Audio

### `MACBOX_APU_ASYNC`

With `0`, the console audio decoder (Opus packets to PCM) decodes each command on the title's calling thread instead of handing it to background worker threads.

- **Values:** `0` turns it off; any other value (or unset) leaves it on
- **When unset:** On: the audio decoder uses background worker threads (4 unless MACBOX_APU_WORKERS says otherwise; 0 in unit tests).
- **Notes:** Checked before MACBOX_APU_WORKERS, so `0` here wins over any worker count. Read each time a title connects to the decoder.
- **Read in:** `crates/gdk-hle/src/modules/apu.rs`

### `MACBOX_APU_WORKERS`

Sets how many background threads decode the title's Opus audio streams.

- **Values:** Any unsigned integer (whitespace trimmed); values above 8 are capped at 8; `0` means no workers (synchronous decoding)
- **When unset:** 4 worker threads (0 in unit tests). An unparsable value falls back to the default.
- **Notes:** Ignored when MACBOX_APU_ASYNC=0. The worker count is logged as `async_workers` in the 'audio decoder connected' line.
- **Read in:** `crates/gdk-hle/src/modules/apu.rs`

### `MACBOX_AUDIO_PRIORITY`

With `0`, the runtime no longer raises the priority of audio threads (the title's mixer and audio-calling threads and the runtime's own decoder and DSP workers). By default they are promoted so background streaming, shader compilation and rendering cannot starve audio.

- **Values:** `0` turns it off; any other value (or unset) leaves it on
- **When unset:** On: audio threads are raised to the highest normal thread priority.
- **Notes:** The promotion also asks the Metal bridge for the macOS user-interactive scheduling class; `0` skips that too, and with it the real-time request controlled by MACBOX_AUDIO_RT. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/apu.rs`

### `MACBOX_AUDIO_RT`

With `0`, those audio threads are still raised in priority but are not additionally given macOS real-time (time-constraint) scheduling through the Metal bridge.

- **Values:** `0` turns it off; any other value (or unset) leaves it on
- **When unset:** On for the title's mixer thread and its threads that submit audio decoder or DSP commands; never applied to the runtime's worker threads.
- **Notes:** Has no effect when MACBOX_AUDIO_PRIORITY=0 (the whole promotion is skipped). The real-time request goes through the Metal bridge library; if that cannot be loaded the request fails and is only logged.
- **Read in:** `crates/gdk-hle/src/modules/apu.rs`

### `MACBOX_DSP_ASYNC`

With `0`, the audio DSP's reverb-style processing (mono convolutions) is computed on the title's calling thread when the command is submitted, instead of on a dedicated background DSP worker thread.

- **Values:** `0` turns it off; any other value turns it on
- **When unset:** On (off in unit tests).
- **Notes:** Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/dsp.rs`

### `MACBOX_DSP_CONVOLVE`

With `0`, the audio DSP emulation no longer computes convolutions (reverb, and in-world sound sources that are routed only through the DSP), so those sounds are not produced.

- **Values:** `0` turns it off; any other value (or unset) leaves it on
- **When unset:** On: mono convolutions of 1024-frame blocks are computed.
- **Notes:** The module comment states that stereo and 512-frame convolutions and the other block transforms are never computed (their outputs are zeros) regardless of this switch. Read once per process.
- **Read in:** `crates/gdk-hle/src/modules/dsp.rs`

## Input

### `MACBOX_PAD_REARM`

Turns on a watchdog for a controller whose reading froze while a button, trigger or stick was held. It compares against a second copy of the gamepad interface, restarts the stuck read after 3 seconds without a new report, and if the pad then turns out to be gone reports the slot at rest until a reading changes.

- **Values:** Any value other than empty, `0` or `off` (whitespace trimmed) turns it on
- **When unset:** Off.
- **Notes:** The module comment says reports that stop below the gamepad interface (Wine's HID layer, SDL, the pad's radio) look like a pad held still and are kept as they are; MACBOX_PAD_STALE_REST adds a time bound for that case. If the helper thread cannot be started the switch turns itself off with a warning. One 'pad frozen:' log line is written each time a step fires.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

### `MACBOX_PAD_STALE_REST`

With MACBOX_PAD_REARM on, a controller that has stayed off rest with no new report for this many seconds is reported at rest until one of its readings changes. It bounds how long a pad whose reports silently stopped can keep a button or trigger 'held'.

- **Values:** A number of seconds, at least 5 (whitespace trimmed; fractions allowed)
- **When unset:** No time bound.
- **Notes:** Only read when MACBOX_PAD_REARM is on. A value below 5 or one that does not parse is ignored with a warning. Stated caveat: a trigger that really is held that long reads as released until the pad changes.
- **Read in:** `crates/gdk-hle/src/modules/gameinput_mac.rs`

## CPU compatibility

### `MACBOX_NOP_CLWB`

Before the title starts, replaces the `clwb` instruction (a cache write-back hint) in the title's write-back loops with no-ops. Under those translators the instruction faults, and each loop pass would otherwise cost an exception.

- **Values:** 1 forces it on, 0 forces it off; any other value behaves as unset
- **When unset:** On under Rosetta and under Apple's CrossArchitecture translator in native ARM64 Wine; off elsewhere.
- **Notes:** Nothing is patched unless exactly 8 such loops are found in the executable (the count of the one supported build); any other count is logged and left alone. The start-up output prints `clwb loops ... made NOPs` or `left as they are`.
- **Read in:** `apps/gdk-run/src/run.rs`

### `MACBOX_PATCH_MASKED`

Chooses which masked vector stores in the title's code (AVX stores that write only some lanes) are rewritten at load time as plain stores, because the x86 translators on macOS cannot resume them after a page fault. `all` takes every one the scan finds; an offset names one store, which may also be a plain 256-bit store the scan does not look for.

- **Values:** `none` (patch nothing), or a comma-separated list of `all` and hex offsets into the executable (`0x` optional), e.g. `all,2000`
- **When unset:** Behaves as `all` when write-fault tracking of title memory is on under Wine on macOS; otherwise nothing is patched.
- **Notes:** Only the exact word `none` turns patching off; any other value (even an empty one or `0`) keeps it on. The offsets apply to the executable only: whenever patching is on, every masked store found in the title's own DLLs is patched too. Named stores shorter than 5 bytes are left alone (no room for the jump). The start-up output prints how many stores were patched.
- **Read in:** `apps/gdk-run/src/run.rs`

### `MACBOX_PATCH_WIDE`

Reads a list of places in the title's executable where a 256-bit vector store sits and redirects each to a small routine that does the store as two 128-bit halves, because Rosetta cannot resume a 256-bit store that faults in its second memory page.

- **Values:** A file path to a site list; empty or `0` means off
- **When unset:** Off.
- **Notes:** The list is made offline with `cargo xtask wide-stores` (one line per site: offset in hex, bytes replaced, pieces). Every store is checked against the image's bytes before it is patched; sites that do not match are counted as refused and the start-up line prints both numbers. If the file cannot be read a warning is logged and nothing is patched. Applies to the executable only; the title's DLLs use MACBOX_PATCH_WIDE_DIR. Not in run.sh's list of path variables converted to Wine Z: paths.
- **Read in:** `apps/gdk-run/src/run.rs`, `crates/gdk-loader/src/wide.rs`

### `MACBOX_PATCH_WIDE_DIR`

For each of the title's own DLLs, looks in this folder for a site list named `<first 16 hex digits of the DLL's hash>.txt` and, if it exists, splits that DLL's 256-bit vector stores into two 128-bit halves in the same way MACBOX_PATCH_WIDE does for the executable.

- **Values:** A directory path; an empty value counts as unset
- **When unset:** The title's DLLs are not patched this way.
- **Notes:** The lists are made with `cargo xtask wide-stores`. A DLL without a list file is left alone. Not in run.sh's list of path variables converted to Wine Z: paths.
- **Read in:** `crates/gdk-loader/src/windows.rs`

### `MACBOX_REWRITE_TRAPS`

With 0, an AMD-only instruction in the title's code that the host cannot run keeps being emulated through an exception every time it is reached. By default the instruction is rewritten in place the first time it traps, so later passes run without the exception.

- **Values:** 0 turns it off; unset or any other value leaves it on
- **When unset:** On.
- **Notes:** The module comment says a trap costs tens of microseconds under Wine on Rosetta and that a title's spin waits trap thousands of times a frame. Even when on, a site keeps its trap if its code is not in executable memory, its protection cannot be changed, or Rosetta keeps trapping there. docs/macos.md lists the instructions covered (monitorx, mwaitx, rdpru, single clwb, insertq).
- **Read in:** `crates/gdk-loader/src/rewrite.rs`

### `MACBOX_SKIP_CPU_CHECK`

Lets a title start even though the CPU does not report AVX2 support, which console titles require. The error message suggests it for CPU emulators.

- **Values:** 1 skips the check; anything else does not
- **When unset:** The check runs: executing a title on an x86-64 CPU without AVX2 stops with an error.
- **Notes:** The check only runs when the title is executed (--execute). In builds for a non-x86-64 target (the ARM64EC build) AVX2 is assumed present and the check always passes.
- **Read in:** `apps/gdk-run/src/run.rs`

### `MACBOX_STEP_OVER`

Lets the title continue past its own breakpoint instructions (`int3` asserts) at the listed offsets instead of ending. With `pool`, every title breakpoint that is directly followed by an instruction zeroing a register is stepped over as well, which matches a title that asserts before returning NULL when a fixed-size memory pool is exhausted.

- **Values:** Comma-separated list of non-zero hex offsets into a title image (`0x` optional) and/or the word `pool` (any letter case)
- **When unset:** Off; a breakpoint in the title's code is reported and stops the run as usual.
- **Notes:** Available in all builds. An offset matches in any mapped title image (executable or its DLLs). Each stepped-over breakpoint is logged as a warning for the first three times and then at every power-of-two count.
- **Read in:** `crates/gdk-loader/src/crash.rs`

### `MACBOX_TRANSLATE_CLZERO`

Before the title starts, rewrites the title's standard memory-clearing loops that use `clzero` (an AMD-only instruction that zeroes 64 bytes) into loops of ordinary stores. With 0 they are left as they are and each `clzero` is handled by the exception handler instead.

- **Values:** 1 forces it on, 0 forces it off; any other value behaves as unset
- **When unset:** On when the host CPU does not report the AMD-only `clzero` instruction (the code comment names Rosetta and Intel CPUs); off when it does.
- **Notes:** The start-up output prints `clzero loops <n> translated` or `left as they are`.
- **Read in:** `apps/gdk-run/src/run.rs`

## A/B comparison

### `MACBOX_AB`

Flips one named switch back and forth while the program runs, every given number of seconds, so a single run measures both settings. Side A is the switch as the environment sets it; side B is its opposite, or the value given after `=`. `none` flips sides without changing anything (an A/A check). Log lines for each frame name the side it ran on.

- **Values:** `<SWITCH>[=<value B>]:<seconds>`. SWITCH is one of SYNC_EPOCH, FLUSH_OVERLAPPING, COPY_BACK_SPLIT, COPY_BACK_SPANS, PARALLEL_COPIES, TEXTURE_ONCE_PER_FRAME, UNMAPPED_SPLIT, DIRTY_ROWS, SNAPSHOT_SPANS, QUICK_SYNC, HEAP_SYNC_FAST, PLACED_AT_ONCE, BATCH_CLAMPS, DISPATCH_CLAMPS, DISPATCH_BATCH, COPY_ORDER, WIDENED_IN_PLACE (the `MACBOX_` prefix is optional) or `none`. Seconds is a number of 0.5 or more, taken after the last colon. Empty or whitespace-only counts as unset.
- **When unset:** Nothing flips; every switch behaves as the environment sets it.
- **Notes:** A name that is not in the accepted list, or a malformed value, is refused with an error log line and nothing flips. Names starting with MACBOX_ASYNC_, MACBOX_HALVES_, MACBOX_BVH_ and MACBOX_FLIGHTS, MACBOX_SHADER_OPT, MACBOX_UAV_SIZE_LEVEL0, MACBOX_SHADER_CLEAN are refused with a specific reason. Some toggles are also refused at the first presented frame: SYNC_EPOCH with MACBOX_FLIGHTS on, DISPATCH_CLAMPS without MACBOX_BATCH_CLAMPS hoisting, COPY_ORDER while buffer aliasing is on unless side B is also a split. Flipping starts at the first frame with at least MACBOX_AB_AFTER draws. `none` takes no value. The flipping code is only built for Windows targets.
- **Read in:** `crates/gdk-gpu/src/ab.rs`, `crates/gdk-gpu/src/placed_read.rs`

### `MACBOX_AB_AFTER`

Sets how many draws a frame must run before MACBOX_AB starts flipping its switch. The default of 500 is the code's marker for the first frame of real scene rendering.

- **Values:** Any unsigned integer (a number of draws); anything that does not parse falls back to the default
- **When unset:** 500
- **Notes:** Only read when MACBOX_AB is set and accepted. The first presented frame is counted as zero draws.
- **Read in:** `crates/gdk-gpu/src/ab.rs`

## Set by the scripts and the runtime

The launcher scripts or the runtime set these for their own use. Setting them by hand is rarely needed.

### `MACBOX_AUDIO_CAPTURE_OF`

Tells the recorder child process which process to record. The runtime sets it itself when it starts the recorder for MACBOX_AUDIO_CAPTURE; it is not meant to be set by hand.

- **Values:** A process id (unsigned integer)
- **When unset:** Unset in a normal process: the process is not treated as the audio recorder.
- **Notes:** The name appears in the source only as the constant `TARGET`. Only in builds with the `diagnostics` Cargo feature. A process with both this and MACBOX_AUDIO_CAPTURE set records and then exits instead of running a title.
- **Read in:** `crates/gdk-hle/src/modules/audio/capture.rs`

### `MACBOX_BRIDGE_ARCH`

Selects the CPU architecture the Metal bridge library and its Windows stub DLL are built for (output goes to x86_64-unix/x86_64-windows or aarch64-unix/aarch64-windows), and which of the two builds run.sh loads.

- **Values:** X86_64 or arm64 (metal-bridge.sh exits with status 2 on anything else)
- **When unset:** Tools/macos/metal-bridge.sh on its own builds x86_64. tools/macos/run.sh picks arm64 when the Wine binary in use is an ARM64 one, otherwise x86_64.
- **Notes:** A shell variable read by the build and launch scripts, not by the running bridge. run.sh honours a value already in the environment instead of its own detection; in run.sh any value other than arm64 selects the x86_64 directories.
- **Read in:** `tools/macos/metal-bridge.sh`, `tools/macos/run.sh`

### `MACBOX_HELPER_DXC`

Names the shader compiler the gdk-gpu build script runs at build time (Windows targets only) to precompile the indirect-argument clamp shader and the Metal test shaders. With it the runtime uses the precompiled 64-thread clamp shader instead of building one at start-up.

- **Values:** A file path to a DXC compiler executable invoked as `<compiler> -T PROFILE -E ENTRY -Fo OUTPUT INPUT`
- **When unset:** The gdk-gpu build script compiles no shaders, so the DXC-precompiled indirect-argument clamp shader and the Metal backend test shaders are not built in. The launcher and Metal test scripts fill it in themselves when it is unset or empty: a `dxc` found on PATH, else a helper they build at `target/dxc-d3dmetal` from the libdxcompiler.dylib shipped inside D3DMetal (located through `DXC_LIB`).
- **Notes:** This is a build-time environment variable read by build.rs and the shell scripts, not by the running program. build.rs comment: CI never sets it, so the DXC path is not built or tested there; it is checked by hand with an ignored test. test-metal.sh exits with an error asking to set it (or DXC_LIB) when it cannot find a compiler.
- **Read in:** `crates/gdk-gpu/build.rs`, `tools/macos/run.sh`, `tools/macos/test-metal.sh`

### `MACBOX_METAL_DLL`

Tells the runtime where to load the Metal bridge from.

- **Values:** A file path (Windows-style, as Wine sees it) to the Metal bridge's stub library macbox_metal.dll
- **When unset:** Macbox_metal.dll, found through the normal library search (for example beside the executable)
- **`run.sh` sets it when unset:** the path of the built bridge DLL (Metal backend)
- **Notes:** The folder's parent must also be on WINEDLLPATH so Wine finds the bridge's native half. If the bridge does not load, the Metal tests print SKIPPED and pass. run.sh only sets it if it is not already set.
- **Read in:** `crates/gdk-gpu/src/metal/bridge.rs`

### `MACBOX_MSC_LIB`

Tells the Metal bridge which copy of the shader converter library to load for turning translated shaders into Metal shaders.

- **Values:** A file path to Apple's Metal shader converter library (libmetalirconverter.dylib)
- **When unset:** The bridge cannot load the converter and pipelines that need it fail with an error naming this variable. The launcher and test scripts fill it in automatically
- **Notes:** An explicit value is kept by the scripts. test-metal.sh exits with an error if no library is found. Many Metal tests print SKIPPED when pipeline creation reports this variable. Its value is part of the tag that decides whether a pre-built pipeline list is still valid.
- **Read in:** `tools/macos/metal-bridge.sh`, `tools/macos/run.sh`, `crates/gdk-gpu/src/pipeline/library.rs`

### `MACBOX_RELAUNCHED_FROM`

Set by the runtime on the new copy of itself that it starts when a title asks to launch another executable. The new process waits up to 30 seconds for the old one to end, so the two never share the title's files, then removes the variable.

- **Values:** A process handle as a decimal number
- **When unset:** The process starts without waiting for a previous one.
- **Notes:** The name appears in the source only as the constant `RELAUNCHED_FROM`. Not meant to be set by hand: the value must be a handle inherited from the previous process.
- **Read in:** `crates/gdk-hle/src/modules/lifecycle.rs`

## Tests and benchmarks

Read or set only by tests, test harnesses and benchmark scripts.

- `MACBOX_BCPACK_CASES`: Points the ignored unit test `reference_chunks` at a folder of packed texture chunks (`<name>.bc<n>`) with the expected decoded output beside each (`<name>.out`), made outside the repository; the decoder's output is compared with them.
- `MACBOX_CONSOLE_DXC`: Names the console shader compiler used by the differential tests, which compile the same HLSL for the console and for PC and compare the results on the host GPU.
- `MACBOX_DIFF_ONLY`: Restricts the differential shader tests to the one case with that exact name.
- `MACBOX_EXIT_CHILD`: Marks the child process of a unit test: when set, the test `exit_child` ends all threads but one kept thread, prints whether that worked and exits. The parent test starts the test binary again with this variable set to 1 and checks the output.
- `MACBOX_GDK_BIN`: Points two ignored comparison tests at the user's own folder of console SDK binaries: they load `BCPack.dll` (texture packer) and `xg_xs.dll` (texture layout library) from it and compare this project's results with theirs.
- `MACBOX_HLE_PROBE`: Tells the loader integration test to use an already built test-fixture DLL at this path instead of building it. It exists because the tests run under Wine, where cargo cannot be started.
- `MACBOX_HOST_LOCK_CHILD`: Marks the child process of one unit test that checks loading a host DLL does not deadlock against a thread starting up. The parent kills the child if it has not finished within 30 seconds.
- `MACBOX_MESH_PROBE_DRAW`: Makes the mesh-shader output-size probe also draw with each measured pipeline, to see that a refused pipeline draws nothing and the others draw.
- `MACBOX_MESH_PROBE_LOG`: Names the file the probe process's own output is redirected to, so the probe can read back the messages the host's Direct3D layer prints while a pipeline is made.
- `MACBOX_MESH_PROBE_OUT`: Names a file that receives the probe's result table as well; it is rewritten after every row so a crash leaves the rows measured so far.
- `MACBOX_MESH_PROBE_SIGS`: Makes the mesh-shader output-size probe measure the signature lines in that file instead of its built-in sweep.
- `MACBOX_MESH_PROBE_WAIT_MS`: If a pipeline was made and no size message was found in the log yet, the probe waits this long and reads the log once more.
- `MACBOX_PC_DXC`: Names the PC shader compiler the shader tests use to compile reference shaders and to disassemble translated ones.
- `MACBOX_POLICY_TERMS`: Gives the repository's policy checker (`cargo xtask policy`) and its report lint a list of identifiers that must not appear in the tree. The list is kept outside version control so the checker itself never names them.
- `MACBOX_REF_PS`: In one pipeline-creation test, replaces the built-in pixel shader with the file's contents.
- `MACBOX_REF_VS`: In one pipeline-creation test, replaces the generated vertex shader with the file's contents.
- `MACBOX_RT_BATCH_BENCH`: Turns on a GPU test that rebuilds bottom-level ray-tracing structures every frame through the Metal bridge, in batches of 32 as the runtime issues them, and prints CPU and wall-clock times; meant to be run once with and once without MACBOX_METAL_RT_SCRATCH_PER_JOB=1.
- `MACBOX_RT_BENCH`: After the ray-tracing correctness test passes, also times each ray-tracing path on larger synthetic scenes and prints GPU milliseconds and rays per second.
- `MACBOX_SAVE_CHILD`: Used only by a unit test of save-game storage that kills a child process at every step of an update or deletion and checks that either the whole old or the whole new save is left. It tells the child which folder to work in.
- `MACBOX_SAVE_OP`: Used only by the same save-game crash test: tells the child process which operation to perform before it is killed.
- `MACBOX_SAVE_STOP`: Used only by the same save-game crash test: the child process prints STOPPED and hangs for good when the save operation reaches that step, so the parent can kill it there.
- `MACBOX_SEMANTICS_REPORT`: Makes the instruction-semantics tests append a summary line and the differing cases for every probe to that file.
- `MACBOX_SHADER_CLEAN_TESTS`: In the shader crate's tests, runs the shader clean-up passes on every program a test builds and checks each result (it must still be well-formed and behave the same on made-up inputs), failing the test otherwise.
- `MACBOX_TEST_ARCHIVE_FAIL_SAVE`: In a test build, tells the Metal bridge to make its next save of the pipeline cache fail once, so the test can check that the failure is reported and the pipeline is still saved afterwards.
- `MACBOX_TEST_ARCHIVE_PHASE`: Tells the pipeline-archive test which single phase to run when it re-launches itself as a child process.
- `MACBOX_TEST_CRASH_LOG`: Marks the child process of the crash-log integration test and names the file its crash log goes to; the child raises a breakpoint exception and the parent checks what was written.
- `MACBOX_TEST_DARWIN_CACHE`: Read by a fake `getconf` command that the cache-pruning test puts first on PATH, so prune-cache.sh sees a throw-away folder as the per-user macOS cache folder.
- `MACBOX_TEST_DISABLE_MSC`: In a test build, makes the Metal bridge point MACBOX_MSC_LIB at a path that does not exist, so the Metal 4 migration test can prove that a pipeline was made from cached shader code without the converter.
- `MACBOX_TEST_FORCE_MTL3`: In a test build, makes the Metal bridge set MACBOX_METAL_MTL4_COMPILER=0 for itself, so a test phase fills a Metal 3 pipeline cache.
- `MACBOX_TEST_FORCE_MTL4`: In a test build, makes the Metal bridge set MACBOX_METAL_MTL4_COMPILER=1 for itself, so a test phase moves a warm Metal 3 cache to Metal 4.
- `MACBOX_TEST_FOREIGN_WINDOW_CHILD`: Marks the child process of one unit test in the write-tracking module, so that the test body runs alone in a fresh address space instead of inside the parallel test suite.
- `MACBOX_TEST_IDLE_DETILE_CHILD`: Marks the child process of the Metal test that checks that an idle texture-detiling scratch buffer is released on the next upload; the child runs the test alone so other tests' memory does not disturb the measurement.
- `MACBOX_TEST_IGNORE_TERM`: Read by a stand-in `macbox.sh` that the profile-harness test writes: with 1 it ignores the termination signal, so the test can check that the harness then force-kills its own launcher without touching unrelated processes.
- `MACBOX_TEST_MEM_GIB`: Read by a fake `sysctl` command that the preset-selection test puts first on PATH, so macbox.sh believes the Mac has that much memory and the test can check which preset it picks automatically.
- `MACBOX_TEST_MTL4_ARC_PHASE`: Tells the Metal 4 compiler archive round-trip test which phase to run when it re-launches itself as a child process.
- `MACBOX_TEST_MTL4_CMD_PHASE`: Marks the child process of the Metal 4 command-encoding test, which then performs the actual GPU work with MACBOX_METAL4_CMD=1.
- `MACBOX_TEST_MTL4_CONC_PHASE`: Tells the Metal 4 concurrent compile-and-flush test which phase to run when it re-launches itself as a child process.
- `MACBOX_TEST_MTL4_MIGRATE_PHASE`: Tells the Metal 4 migration test which phase to run when it re-launches itself as a child process: it checks that a warm Metal 3 pipeline cache is kept while the Metal 4 cache is empty, and that moving to Metal 4 reuses the cached shader code.
- `MACBOX_TEST_MTL4_UPSCALER_PHASE`: Marks the child process of the Metal 4 inline-upscaler test, which then performs the actual GPU work with MACBOX_METAL4_CMD=1.
- `MACBOX_TEST_OPT_IN_SWITCH`: A placeholder name used by one unit test of the helper that reads opt-in switches, to check that a switch is read once, cached and reported once. It controls nothing in the runtime.
- `MACBOX_TEST_OTHER_PID`: Read by a fake `pgrep` command in the profile-harness test, which prints this id of an unrelated process; the test then checks that the harness does not terminate that process.
- `MACBOX_TEST_PREBUILD_ARCHIVE_PHASE`: Tells the pipeline pre-build test which phase to run when it re-launches itself as a child process: first filling the cache in pre-build mode, then checking that a normal run finds the pipeline in it.
- `MACBOX_TEST_PREWARM_MODE`: Read by a stand-in `run.sh` that the prewarm-failure test writes, to make the launch either fail immediately or hang, so the test can check that prewarm.sh reports a failure in both cases.
- `MACBOX_TEST_PREWARM_PIDFILE`: Read by the stand-in `run.sh` of the prewarm-failure test, which writes its process id to this file so the test can check that stopping prewarm.sh also stops the process it started.
- `MACBOX_TEST_REQUIRE_FG`: Makes one frame-generation test fail, instead of passing quietly, when the hardware frame-interpolation paths it is meant to check were not actually exercised.
- `MACBOX_TEST_RUN_PIDFILE`: Read by the stand-in `macbox.sh` of the profile-harness test, which writes its process id to this file so the test can check that the harness stopped the launcher it started.
- `MACBOX_TEST_SHUTDOWN_CHILD`: Marks the child process of the Metal shutdown test, which starts the bridge, submits work, shuts down twice and checks that shutdown is clean and repeatable.
- `MACBOX_TEST_UNSET_MTL4`: In a test build, makes the Metal bridge remove MACBOX_METAL_MTL4_COMPILER, MACBOX_METAL4_CMD, MACBOX_PREBUILD and MACBOX_PREWARM_ALL from its own environment, so a test sees the automatic choice of pipeline compiler.
- `MACBOX_TRAP_LOG`: Marks the child process of a unit test and names its crash log: the child calls an unimplemented import that traps, and the parent test checks that the crash log names it.
- `MACBOX_WARP`: Makes the shader test host use Windows' software graphics adapter (WARP) instead of the hardware one, and enables a test case that is only safe to run there.
- `MACBOX_WIDE_AT`: For the offline replay test of 256-bit store splitting: prints the details (site, pieces, original bytes, generated routine) of the site whose generated routine covers this pool offset.
- `MACBOX_WIDE_IMAGE`: Names the executable file the offline replay test of 256-bit store splitting reads; the test builds the replacement routine for every site of the list against this file's bytes and prints how much was generated and why sites were refused.
- `MACBOX_WIDE_LIST`: Names the list of 256-bit store sites that the offline replay test runs against the executable given by MACBOX_WIDE_IMAGE.
- `MACBOX_XG_HARDWARE`: Used only by an opt-in integration test that compares the project's texture layout code against the user's own copy of the console SDK's layout library. It picks which console the SDK library is told to emulate.
- `MACBOX_XG_REPORT`: Used only by the same texture layout comparison test: every difference found is appended to that file, one per line.
- `MACBOX_XMA_REFERENCE`: Points the ignored audio-decoder test `matches_a_reference_decoder` at a folder with `mono.xmadata`/`mono.ref` and `stereo.xmadata`/`stereo.ref` (compressed console audio and a reference decode as 16-bit PCM, made outside the repository) and compares this project's decode with the reference.
- `MACBOX_XMA_STREAMS`: Points the ignored audio-decoder test `walks_saved_streams` at a folder of saved compressed-audio buffers (`*.xma` with a `*.ctx` file each, made outside the repository); every stream is walked and decoded, and the frame counts must agree and every frame must decode.

## Names that are not variables

These `MACBOX_*` names occur in the source but are not read from the environment.

- `MACBOX_ASYNC_`: A string prefix in the MACBOX_AB refusal table: any switch whose name starts with it cannot be flipped while running, with the reason that the async set is cached by several dependents and starts a thread once.
- `MACBOX_BVH_`: A string prefix in the MACBOX_AB refusal table: any switch whose name starts with it cannot be flipped while running because it changes shader translation.
- `MACBOX_FG_AUTO_UI_`: Not a variable: a name prefix that appears only in a comment describing the helper that parses the integer MACBOX_FG_AUTO_UI_* switches (BARS, DILATE, HOLD, ZM).
- `MACBOX_HALVES_`: A string prefix in the MACBOX_AB refusal table: any switch whose name starts with it cannot be flipped while running because it changes shader translation. Also appears as `MACBOX_HALVES_*` in test comments to refer to that family of switches.
- `MACBOX_HAVE_MFX_FG`: A compile-time define in the bridge source: the frame-interpolation code is compiled in only when it is 1.
- `MACBOX_HAVE_MTL4`: A compile-time define in the bridge source: the Metal 4 compiler, archive and command-encoding code is compiled in only when it is 1.
- `MACBOX_HAVE_MTL4FX`: A compile-time define in the bridge source: the MetalFX upscalers of the Metal 4 command path are compiled in only when it is 1.
- `MACBOX_HEAP_SYNC_ASIDE`: Appears only in a module comment as the name an upstream project uses for the idea behind this repository's background descriptor-heap sync rounds; no code here reads it.
- `MACBOX_INPLACE`: Nothing in this repository reads it. The name appears once, in a module comment describing a switch of another code line that the MACBOX_NMT_PAGES work was modelled on.
- `MACBOX_INPUT_`: Not a variable. It is the shared prefix of the input switches MACBOX_INPUT_LATCH, MACBOX_INPUT_REFOCUS and MACBOX_INPUT_WATCH, written as `MACBOX_INPUT_*` in a code comment.
- `MACBOX_LATE_WAIT`: Nothing in this repository reads it. The name appears once, in a module comment, as the name of the switch another fork used for the idea that MACBOX_FLIGHTS implements here.
- `MACBOX_LOG_ERROR`: Log-level number of the plugin interface: a plugin that calls the host's log function with level 0 has its message logged as an error.
- `MACBOX_LOG_INFO`: Log-level number of the plugin interface: a plugin that calls the host's log function with level 2 has its message logged as info. Any level other than 0, 1 or 2 is logged as debug.
- `MACBOX_LOG_WARN`: Log-level number of the plugin interface: a plugin that calls the host's log function with level 1 has its message logged as a warning.
- `MACBOX_P10`: Not a setting. It is the semantic name the shader translator gives to an extra pixel-shader input carrying, for each triangle, the difference between an attribute's value at the second and first vertex.
- `MACBOX_P20`: Not a setting. It is the semantic name the shader translator gives to an extra pixel-shader input carrying, for each triangle, the difference between an attribute's value at the third and first vertex.
- `MACBOX_PLUGIN_API_VERSION`: The version number of the plugin interface. It is passed to every plugin in the `api_version` field of the table given to its init function, so a plugin can check which interface it was loaded by.
- `MACBOX_SHADER_SOURCE_HASH`: Not a run-time setting. The shader translator's build script computes a hash of its sources, manifest, lock file and compiler version and bakes it into the binary at compile time; shader caches include it so a changed translator never serves an old translation.
- `MACBOX_TEST_OTHER_SWITCH`: A string passed to the cached opt-in helper in a unit test, after the cache has already been filled under another name, to prove that the cached answer is returned without reading a second variable. It is never looked up in the environment.
- `MACBOX_TRACK_BUFFER_ONLY`: Nothing in this repository reads it. The name appears only in comments as another code line's name for the behaviour that this repository exposes as MACBOX_NMT_PAGES=heaps.
- `MACBOX_VIEW_THREADS`: Appears only in a module comment as the name an upstream project uses for the idea behind MACBOX_HEAP_SYNC_THREADS; no code here reads it.

### `MACBOX_METAL_ATLAS_CHECK_KB`

Sets the per-frame byte budget in KiB for checking small untracked atlases. The default is 4096. Set to 0 to use ordinary rotating checks.

- **Read in** `crates/gdk-gpu/src/metal/texture.rs`

### `MACBOX_HIDE_WIRES`

Set to `1` to skip opaque, multi-target scene draws classified as conservative rasterization. This diagnostic can hide other geometry and is off by default.

- **Read in** `crates/gdk-gpu/src/list/metal.rs`
