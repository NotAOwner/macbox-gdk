#!/bin/sh
# Check the converter flags of each program stage under MACBOX_METAL_FAST_IR=nobounds_compute,
# and that configure() and ir_cache_key() take them from the same place, without a GPU.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
bridge="$root/metal-bridge.sh"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/macbox-ir-stage-flags.XXXXXX")
trap 'rm -f "$tmp/check" "$tmp/check.c"; rmdir "$tmp"' EXIT

# The compiler flags and the cache key's flags agree only if both come from ir_stage_flags():
# each of the two functions calls it once and changes nothing in `flags` after it.
for fn in configure ir_cache_key; do
    body=$(sed -n "/^static [A-Za-z]* \**$fn(/,/^}/p" "$bridge")
    [ -n "$body" ] || { echo "metal-ir-stage-flags: $fn() not found" >&2; exit 1; }
    [ "$(printf '%s\n' "$body" | grep -c 'ir_stage_flags(')" = 1 ] ||
        { echo "metal-ir-stage-flags: $fn() does not take its flags from ir_stage_flags()" >&2; exit 1; }
    if printf '%s\n' "$body" | grep -v 'ir_stage_flags(' | grep -Eq '(^|[^a-z_.])flags (&|\|)?= '; then
        echo "metal-ir-stage-flags: $fn() changes the flags after ir_stage_flags()" >&2
        exit 1
    fi
done

{
    printf '#include <assert.h>\n#include <dispatch/dispatch.h>\n#include <stdint.h>\n#include <stdlib.h>\n#include <string.h>\n'
    awk '/^enum \{$/{buf=$0; keep=1; next} keep {buf=buf "\n" $0} keep && /^\};/{if (buf ~ /COMPUTE_PLAIN/) {print buf; exit} keep=0}' "$bridge"
    sed -n '/^static uint64_t ir_stage_flags(/,/^}/p; /^static int fast_ir_compute_nobounds(/,/^}/p' "$bridge"
    cat <<'SRC'
#define CHECKS 1ull
int main(void)
{
    /* ir_compat_flags() at the default level `nan`: Apple 7 (no LOD bias, bit 8),
       Apple 8/9 (with it), and `nobounds` on Apple 10 (no bounds checks, bit 1). */
    const uint64_t bases[] = {
        1 | 2 | 4 | 16 | 32 | 0x80 | 0x600,
        1 | 2 | 4 | 8 | 16 | 32 | 0x80 | 0x600,
        2 | 4 | 16 | 32 | 0x80 | 0x600,
    };
    const int graphics[] = {PLAIN, EMULATED_VERTEX, EMULATED_GEOMETRY, VERTEX_PLAIN, FRAGMENT_PLAIN};
    for (unsigned b = 0; b < sizeof(bases) / sizeof(bases[0]); b++) {
        uint64_t base = bases[b];
        /* Compute: the mode drops the checks unless the program asked to keep them. */
        assert(!(ir_stage_flags(base, 0, COMPUTE_PLAIN, 1) & CHECKS));
        assert(ir_stage_flags(base, 1, COMPUTE_PLAIN, 1) & CHECKS);
        assert(ir_stage_flags(base, 1, COMPUTE_PLAIN, 0) & CHECKS);
        assert((ir_stage_flags(base, 0, COMPUTE_PLAIN, 0) & CHECKS) == (base & CHECKS));
        /* Apart from bit 1 the mode changes nothing for compute... */
        assert((ir_stage_flags(base, 0, COMPUTE_PLAIN, 1) | CHECKS) == (ir_stage_flags(base, 0, COMPUTE_PLAIN, 0) | CHECKS));
        assert(!(ir_stage_flags(base, 0, COMPUTE_PLAIN, 1) & (2 | 8 | 16)));
        /* ...and nothing at all for graphics stages, so they reuse the IR (and key) of `nan`. */
        for (unsigned g = 0; g < sizeof(graphics) / sizeof(graphics[0]); g++) {
            for (uint64_t checked = 0; checked <= 1; checked++) {
                uint64_t on = ir_stage_flags(base, checked, graphics[g], 1);
                assert(on == ir_stage_flags(base, checked, graphics[g], 0));
                assert((on & CHECKS) == ((base | checked) & CHECKS));
            }
        }
        assert(!(ir_stage_flags(base, 0, FRAGMENT_PLAIN, 1) & (2 | 16)));
        assert(!(ir_stage_flags(base, 0, VERTEX_PLAIN, 1) & 8));
        assert(ir_stage_flags(base, 0, PLAIN, 1) == base);
    }

    /* The switch is read once, and every concurrent caller sees the same answer. */
    setenv("MACBOX_METAL_FAST_IR", "nobounds_compute", 1);
    static int seen[64];
    dispatch_apply(64, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
        seen[i] = fast_ir_compute_nobounds();
    });
    for (int i = 0; i < 64; i++) assert(seen[i] == 1);
    setenv("MACBOX_METAL_FAST_IR", "nan", 1);
    assert(fast_ir_compute_nobounds() == 1);
    return 0;
}
SRC
} > "$tmp/check.c"
${CC:-cc} -std=c11 -fblocks -Wall -Wextra -Werror -O1 "$tmp/check.c" -o "$tmp/check"
"$tmp/check"
echo "metal-ir-stage-flags: ok"
