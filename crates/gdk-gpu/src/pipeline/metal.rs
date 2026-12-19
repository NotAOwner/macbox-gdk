//! mac: a title pipeline as a Metal pipeline (`MACBOX_GPU=metal`).
//!
//! The same stages and root signature as the D3D12 path (`super::layout`);
//! each stage's part of the root signature goes into that stage's DXIL
//! container, and Apple's shader converter turns the containers into Metal
//! programs (`crate::metal`). The render state becomes Metal's: target
//! formats and blending in the pipeline, depth and stencil in a state of
//! their own, and the rasterizer state the recorder sets with each draw.
//!
//! Rectangle lists take the geometry shader the D3D12 path gives them
//! (`gdk_shader::emit::rectangle_gs`), run through the converter's
//! geometry emulation: the vertex shader as an object program, the geometry
//! shader as a mesh program. Quads are drawn as triangle lists, as on the
//! D3D12 path.
//!
//! Input layouts are Metal's vertex fetch (`metal-bridge.sh`): each element
//! by its semantic, the title's slot at buffer 6 + slot, strides with each
//! draw's buffers. Not yet: input layouts in rectangle lists; such
//! pipelines are refused and counted ([`refused`]).

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};

use gdk_shader::emit::root::{Visibility, with_root_signature};
use windows::Win32::Graphics::Direct3D12::*;

use super::Shader;
use super::host::{GraphicsState, QUADS, RECTANGLES, host_blend};
use super::layout::{Layout, layout};
use crate::metal::format::{self, mtl};
use crate::metal::stream::GeometrySizes;
use crate::metal::{DepthArgs, Handle, Program, RenderTargets, VertexInput, blend_word};

/// What a draw sets besides the pipeline: `MTLCullMode`, `MTLWinding`,
/// `MTLTriangleFillMode`, depth bias, slope and clamp, `MTLDepthClipMode`,
/// and whether the title asked for conservative rasterization (Metal has
/// none; the recorder emulates it, see `list::metal::conservative_offsets`).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub(crate) struct Raster {
    pub(crate) cull: u64,
    pub(crate) winding: u64,
    pub(crate) fill: u64,
    pub(crate) bias: [f32; 3],
    pub(crate) clip: u64,
    pub(crate) conservative: bool,
    /// Conservative rasterization asked by opaque scene geometry (several
    /// colour targets and depth: thin wires and rails); `MACBOX_HIDE_WIRES=1`
    /// skips its draws ([`scene_conservative`]).
    pub(crate) scene: bool,
}

/// Static compute-shader hazard summary computed once at pipeline creation.
/// Bit 0 (`1`) = buffers, bit 1 (`2`) = textures.
#[derive(Clone, Copy, Debug)]
pub(crate) struct ComputeAccess {
    pub(crate) uav_write_mask: u8,
    pub(crate) read_mask: u8,
    pub(crate) writes_title_memory: bool,
    pub(crate) reads_typed_buf: bool,
    pub(crate) writes_typed_buf: bool,
    pub(crate) unbounded_buf_read: bool,
    pub(crate) unbounded_buf_write: bool,
    pub(crate) unbounded_tex_read: bool,
    pub(crate) unbounded_tex_write: bool,
}

impl ComputeAccess {
    const CONSERVATIVE: Self = Self {
        uav_write_mask: 3,
        read_mask: 3,
        writes_title_memory: true,
        reads_typed_buf: true,
        writes_typed_buf: true,
        unbounded_buf_read: true,
        unbounded_buf_write: true,
        unbounded_tex_read: true,
        unbounded_tex_write: true,
    };

    fn from_translated(t: &super::Translated) -> Self {
        use gdk_shader::{ResourceType, RootType};
        let has_host_access = t.host.heap
            || t.host.heap_writes
            || t.host.memory
            || t.host.memory_writes
            || t.host.view_marks
            || !t.host.root_uavs.is_empty()
            || !t.host.root_srvs.is_empty();
        if t.used.is_empty() && !has_host_access {
            return Self::CONSERVATIVE;
        }
        let mut out = Self {
            uav_write_mask: 0,
            read_mask: 0,
            writes_title_memory: t.host.writes_title_memory,
            reads_typed_buf: t.host.reads_typed_buffer(),
            writes_typed_buf: t.host.writes_typed_buffer(),
            unbounded_buf_read: false,
            unbounded_buf_write: false,
            unbounded_tex_read: false,
            unbounded_tex_write: false,
        };
        if t.host.heap_writes {
            let wm = t.host.heap_write_mask();
            out.uav_write_mask |= wm;
            out.read_mask |= wm;
            if wm & 1 != 0 {
                out.unbounded_buf_write = true;
                out.unbounded_buf_read = true;
            }
            if wm & 2 != 0 {
                out.unbounded_tex_write = true;
                out.unbounded_tex_read = true;
            }
        }
        let mut has_root_uav_desc = false;
        let mut has_root_srv_desc = false;
        for u in &t.used {
            if u.root == RootType::ResourceHeap {
                let rm = t.host.heap_read_mask();
                out.read_mask |= rm;
                if rm & 1 != 0 {
                    out.unbounded_buf_read = true;
                }
                if rm & 2 != 0 {
                    out.unbounded_tex_read = true;
                }
                continue;
            }
            if matches!(u.kind, ResourceType::Sampler) || matches!(u.root, RootType::ImmediateSampler | RootType::SamplerHeap) {
                continue;
            }
            let is_uav = matches!(u.kind, ResourceType::Uav);
            if matches!(u.root, RootType::Descriptor) {
                if is_uav {
                    has_root_uav_desc = true;
                } else if matches!(u.kind, ResourceType::Srv) {
                    has_root_srv_desc = true;
                }
            }
            let is_buf = matches!(u.root, RootType::Descriptor) || u.dwords == 4 || matches!(u.kind, ResourceType::Cbv);
            let is_tex = u.dwords == 8;
            let dynamic = u.stride != 0;
            if is_buf || !is_tex {
                out.read_mask |= 1;
                if dynamic {
                    out.unbounded_buf_read = true;
                }
                if is_uav {
                    out.uav_write_mask |= 1;
                    if dynamic {
                        out.unbounded_buf_write = true;
                    }
                }
            }
            if is_tex || !is_buf {
                out.read_mask |= 2;
                if dynamic {
                    out.unbounded_tex_read = true;
                }
                if is_uav {
                    out.uav_write_mask |= 2;
                    if dynamic {
                        out.unbounded_tex_write = true;
                    }
                }
            }
        }
        if t.host.heap {
            let rm = t.host.heap_read_mask();
            out.read_mask |= rm;
            if rm & 1 != 0 {
                out.unbounded_buf_read = true;
            }
            if rm & 2 != 0 {
                out.unbounded_tex_read = true;
            }
        }
        if t.host.memory {
            out.read_mask |= 1;
            out.unbounded_buf_read = true;
        }
        if t.host.writes_title_memory || t.host.view_marks {
            out.read_mask |= 1;
            out.uav_write_mask |= 1;
            out.unbounded_buf_read = true;
            out.unbounded_buf_write = true;
        }
        if !t.host.root_uavs.is_empty() {
            out.read_mask |= 1;
            out.uav_write_mask |= 1;
            if !has_root_uav_desc {
                out.unbounded_buf_read = true;
                out.unbounded_buf_write = true;
            }
        }
        if !t.host.root_srvs.is_empty() {
            out.read_mask |= 1;
            if !has_root_srv_desc {
                out.unbounded_buf_read = true;
            }
        }
        if !t.host.typed_domains_known() && (out.uav_write_mask & 1) != 0 {
            out.writes_typed_buf = true;
        }
        if out.writes_typed_buf {
            out.uav_write_mask |= 1;
        }
        out
    }
}

/// A title pipeline on Metal.
pub(crate) struct MetalPipeline {
    pub(crate) compute: bool,
    pub(crate) mesh: bool,
    /// True if any stage in this pipeline may write a texture UAV.
    pub(crate) writes_tex_uavs: bool,
    /// Static compute-shader read/write domain & unbounded-access summary.
    pub(crate) compute_access: ComputeAccess,
    /// True if any stage in this pipeline executes formatted/typed buffer loads
    /// (`buffer_load_format_*` / `tbuffer_load_format_*`).
    pub(crate) reads_typed_buffer: bool,
    /// True if any stage in this pipeline writes to buffer UAVs.
    pub(crate) writes_buf_uavs: bool,
    /// True if any stage in this pipeline writes raw title memory.
    pub(crate) writes_title_memory: bool,
    /// The compute or render pipeline (a render pipeline's is
    /// `render`'s, which owns it).
    pub(crate) handle: Handle,
    /// A render pipeline as the bridge made it, with its lazy
    /// rectangle-list variant; `None` for compute.
    render: Option<Arc<SharedRender>>,
    /// diagnostics: its render pipeline's line in `MACBOX_PIPELINE_LOG`
    /// ([`render_log`]).
    #[cfg(feature = "diagnostics")]
    pub(crate) render_log: Option<String>,
    /// A compute program's or a mesh program's thread-group size.
    pub(crate) threads: [u64; 3],
    /// The depth-stencil state (0: none, for compute).
    pub(crate) depth: Handle,
    pub(crate) raster: Raster,
    /// Where each stage's bindings are (the stages in `stages`' order).
    pub(crate) layout: Layout,
    pub(crate) stages: Vec<(Arc<Shader>, Visibility)>,
    /// A pipeline with a geometry program: its draw sizes. Its vertex
    /// program's arguments go to the object stage.
    pub(crate) geometry: Option<GeometrySizes>,
    /// The title's vertex buffer slots its input layout reads (bit per slot).
    pub(crate) vertex_slots: u32,
    /// Per-vertex input elements `(slot, byte_offset, dxgi_format)` when this
    /// is a rectangle-list pipeline with an input layout (expanded to triangles
    /// by `crate::primitive::expand_rects` on `DrawInstanced`).
    pub(crate) rect_inputs: Vec<(u32, u32, u32)>,
    /// Per-stage GPU address of its static samplers' table (in `stages` order,
    /// matching `layout.root.for_stage(v).samplers`), which the converter reads
    /// after that stage's root arguments (0: none).
    pub(crate) static_samplers: Vec<u64>,
}

/// A render pipeline as the bridge made it, owned by the title pipelines
/// that draw with it: released (once no list names it) when the last of
/// them goes.
pub(crate) struct SharedRender {
    handle: Handle,
    /// A mesh or geometry program's thread-group sizes.
    threads: [u64; 3],
    /// Lazy `rectangle_gs` variant for no-input-layout `TRIANGLE`-topology PSOs
    /// that the title draws with `IASetPrimitiveTopology(RECTANGLE_LIST)` (D3D12X).
    rect_gs_src: std::sync::Mutex<Option<Box<RectGsSource>>>,
    rect_gs: std::sync::OnceLock<Option<(Handle, GeometrySizes)>>,
}

impl SharedRender {
    fn new(handle: Handle, threads: [u64; 3], rect_gs_src: Option<Box<RectGsSource>>) -> SharedRender {
        SharedRender {
            handle,
            threads,
            rect_gs_src: std::sync::Mutex::new(rect_gs_src),
            rect_gs: std::sync::OnceLock::new(),
        }
    }

    /// Its pipeline and the rectangle-list pipeline made on its first such
    /// draw ([`MetalPipeline::rect_geometry`]), those there are.
    fn owned(&self) -> Vec<Handle> {
        let rect = self.rect_gs.get().copied().flatten().map(|(h, _)| h);
        [Some(self.handle), rect].into_iter().flatten().filter(|&h| h != 0).collect()
    }

    /// The lazy rectangle-list variant ([`MetalPipeline::rect_geometry`]).
    fn rect_geometry(&self) -> Option<(Handle, GeometrySizes)> {
        if let Some(cached) = self.rect_gs.get() {
            return *cached;
        }
        // Lazily build the `rectangle_gs` variant. Successes and deterministic
        // translation failures are cached in the OnceLock; a Metal compile
        // failure is not — the compiler service can interrupt or refuse builds
        // under pressure and recover moments later — so the source is kept and
        // the next draw at least a second later retries.
        let mut guard = self.rect_gs_src.lock().unwrap_or_else(|e| e.into_inner());
        let Some(src) = guard.as_mut() else {
            let _ = self.rect_gs.set(None);
            return None;
        };
        if src.last_try.is_some_and(|t| t.elapsed() < std::time::Duration::from_secs(1)) {
            return None;
        }
        src.last_try = Some(std::time::Instant::now());
        let gs = match gdk_shader::emit::rectangle_gs(&src.vs_dxil) {
            Ok(gs) => gs,
            Err(e) => {
                // Translation is deterministic for a given vertex program:
                // negative-cache it and drop the source.
                tracing::warn!(error = %e, "metal: no lazy rectangle geometry shader");
                *guard = None;
                let _ = self.rect_gs.set(None);
                return None;
            }
        };
        let built = crate::metal::metal().and_then(|m| {
            m.render_pipeline(
                Program::Geometry { vertex: &src.vs_container, geometry: &gs },
                src.ps_container.as_deref(),
                &src.targets,
                &[],
            )
            .ok()
        });
        let p = built?;
        MADE[3].fetch_add(1, Ordering::Relaxed);
        let done = Some((p.handle, p.threads));
        let _ = self.rect_gs.set(done);
        *guard = None;
        self.rect_gs.get().copied().flatten()
    }
}

impl SharedRender {
    /// Its pipeline's handle.
    #[cfg(all(test, macbox_dxc_metal))]
    pub(crate) fn handle(&self) -> Handle {
        self.handle
    }
}

/// `MACBOX_METAL_SHARED_PSO=1`: title pipelines whose render pipelines
/// would be made of the same arguments ([`crate::metal::render_key`]) share
/// one; each keeps its own depth-stencil state and per-draw state. Off by
/// default. Nothing kept on disk depends on it.
fn shared_pso() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        let on = std::env::var("MACBOX_METAL_SHARED_PSO").is_ok_and(|v| v.trim() == "1");
        if on {
            tracing::info!("MACBOX_METAL_SHARED_PSO=1: title pipelines that differ only in per-draw state share a render pipeline");
        }
        on
    })
}

/// Render pipelines shared ([`shared_pso`]): vertex, mesh, geometry.
static SHARED: [AtomicU64; 3] = [const { AtomicU64::new(0) }; 3];

/// Render pipelines a title pipeline took from another instead of making
/// one: vertex, mesh, geometry.
pub(crate) fn shared() -> [u64; 3] {
    SHARED.each_ref().map(|c| c.load(Ordering::Relaxed))
}

/// The render pipelines title pipelines hold, by render key.
static RENDERS: std::sync::LazyLock<Shared<SharedRender>> = std::sync::LazyLock::new(Shared::default);

/// A render pipeline for `program` and `fragment` with `targets` and
/// `inputs`: with `share`, one a title pipeline already holds for the same
/// arguments (and whether it was), else a new one.
pub(crate) fn render_shared(
    m: &crate::metal::Metal,
    share: bool,
    program: Program<'_>,
    fragment: Option<&[u8]>,
    targets: &RenderTargets,
    inputs: &[VertexInput],
    rect_gs_src: Option<Box<RectGsSource>>,
) -> Result<(Arc<SharedRender>, bool), String> {
    let make = || {
        let p = m.render_pipeline(program, fragment, targets, inputs)?;
        Ok(Arc::new(SharedRender::new(p.handle, p.threads, rect_gs_src)))
    };
    if !share {
        return make().map(|r| (r, false));
    }
    RENDERS.get_or_make(crate::metal::render_key(program, fragment, targets, inputs), make)
}

/// Values made once per key and shared while anything holds them: a slot
/// per key, locked while its value is made, so that workers asking for one
/// key at once make it once; the map is locked only to find a slot.
pub(crate) struct Shared<T> {
    slots: std::sync::Mutex<std::collections::HashMap<[u8; 32], Arc<Slot<T>>>>,
    /// Slots kept past which [`Shared::prune`] runs again.
    prune_at: std::sync::atomic::AtomicUsize,
}

pub(crate) struct Slot<T> {
    made: std::sync::Mutex<std::sync::Weak<T>>,
}

impl<T> Default for Shared<T> {
    fn default() -> Self {
        Shared { slots: std::sync::Mutex::default(), prune_at: std::sync::atomic::AtomicUsize::new(1024) }
    }
}

impl<T> Shared<T> {
    /// `key`'s value while something holds it (`true`), else `make`'s (not
    /// kept when it fails).
    pub(crate) fn get_or_make(
        &self,
        key: [u8; 32],
        make: impl FnOnce() -> Result<Arc<T>, String>,
    ) -> Result<(Arc<T>, bool), String> {
        let slot = self.slot(key);
        let mut made = slot.made.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(v) = made.upgrade() {
            return Ok((v, true));
        }
        let v = make()?;
        *made = Arc::downgrade(&v);
        Ok((v, false))
    }

    /// `key`'s slot, made if there is none. Prunes first once the slots
    /// pass a size (twice what the last pruning left, at least 1024).
    fn slot(&self, key: [u8; 32]) -> Arc<Slot<T>> {
        let mut slots = self.slots.lock().unwrap_or_else(|e| e.into_inner());
        if slots.len() >= self.prune_at.load(Ordering::Relaxed) {
            Self::prune_locked(&mut slots);
            self.prune_at.store((slots.len() * 2).max(1024), Ordering::Relaxed);
        }
        slots.entry(key).or_insert_with(|| Arc::new(Slot { made: std::sync::Mutex::new(std::sync::Weak::new()) })).clone()
    }

    /// Drops the slots nothing holds: none a worker has taken (it holds an
    /// `Arc` of it, taken under this lock) and none whose value lives.
    #[cfg(test)]
    fn prune(&self) {
        Self::prune_locked(&mut self.slots.lock().unwrap_or_else(|e| e.into_inner()));
    }

    fn prune_locked(slots: &mut std::collections::HashMap<[u8; 32], Arc<Slot<T>>>) {
        slots.retain(|_, slot| {
            Arc::strong_count(slot) > 1
                || slot.made.try_lock().map_or(true, |made| made.strong_count() > 0)
        });
    }

    #[cfg(test)]
    fn keys(&self) -> usize {
        self.slots.lock().unwrap().len()
    }
}

impl Drop for SharedRender {
    // Lists recorded or running may still use it (command buffers keep no
    // references): released frames on (`metal::memory::bury`).
    fn drop(&mut self) {
        for h in self.owned() {
            crate::metal::memory::bury(h);
        }
    }
}

pub(crate) struct RectGsSource {
    vs_dxil: Vec<u8>,
    vs_container: Vec<u8>,
    ps_container: Option<Vec<u8>>,
    targets: RenderTargets,
    /// When the last lazy build was attempted (compile failures are retried
    /// at most once a second, never negative-cached: they can be transient
    /// compiler-service interruptions, unlike translation failures).
    last_try: Option<std::time::Instant>,
}

impl MetalPipeline {
    /// Releases Metal handles immediately instead of deferring through `bury()`.
    /// Only safe when the pipeline was never referenced by any command buffer
    /// (e.g., offline prebuild).
    pub(crate) fn release_now(mut self) {
        if let Some(m) = crate::metal::metal_if_loaded() {
            // The render pipeline only if no other title pipeline holds it.
            let render = self.render.take().and_then(|r| Arc::try_unwrap(r).ok());
            let owned = render.as_ref().map(SharedRender::owned).unwrap_or_default();
            let compute = if self.render.is_none() && self.compute { self.handle } else { 0 };
            for h in owned.into_iter().chain([compute, self.depth]).filter(|&h| h != 0) {
                m.release(h);
            }
            if let Some(mut r) = render {
                r.handle = 0;
                r.rect_gs = std::sync::OnceLock::new();
            }
        }
        self.handle = 0;
        self.depth = 0;
    }

    /// Returns the Metal handle and geometry sizes for drawing this pipeline
    /// with `RECTANGLE_LIST`, lazily building a `rectangle_gs` variant if it
    /// was created as a no-input-layout `TRIANGLE` PSO.
    pub(crate) fn rect_geometry(&self) -> Option<(Handle, GeometrySizes)> {
        if let Some(s) = self.geometry {
            return Some((self.handle, s));
        }
        self.render.as_ref()?.rect_geometry()
    }
}

/// An input layout as the bridge takes it, its slots, and per-vertex
/// `(slot, byte_offset, dxgi_format)` descriptors for rectangle expansion;
/// `None` for one Metal's vertex fetch cannot read (a format, more than 16
/// elements or slots past 15).
fn vertex_inputs(inputs: &[D3D12_INPUT_ELEMENT_DESC]) -> Option<(Vec<VertexInput>, u32, Vec<(u32, u32, u32)>)> {
    if inputs.len() > 16 {
        return None;
    }
    let mut ends = [0u64; 16];
    let mut slots = 0u32;
    let mut out = Vec::new();
    let mut rect_elems = Vec::new();
    for e in inputs {
        let slot = e.InputSlot as usize;
        if slot >= 16 {
            return None;
        }
        let format = format::vertex(e.Format.0 as u32)?;
        let bytes = crate::resource::element(e.Format.0 as u32)?.0;
        // D3D12_APPEND_ALIGNED_ELEMENT: after the slot's last element, aligned up to 4 bytes.
        let align = bytes.clamp(1, 4);
        let offset = if e.AlignedByteOffset == u32::MAX {
            ends[slot].next_multiple_of(align)
        } else {
            u64::from(e.AlignedByteOffset)
        };
        ends[slot] = offset + bytes;
        // SAFETY: the element's name points into the state's own strings.
        let semantic = unsafe { e.SemanticName.to_string() }.ok()?;
        let name = format!("{}{}", semantic.to_ascii_lowercase(), e.SemanticIndex);
        let instanced = e.InputSlotClass == D3D12_INPUT_CLASSIFICATION_PER_INSTANCE_DATA;
        if !instanced {
            rect_elems.push((slot as u32, offset as u32, e.Format.0 as u32));
        }
        let mut input = VertexInput {
            format,
            offset,
            slot: slot as u64,
            instanced: u64::from(instanced),
            step_rate: u64::from(e.InstanceDataStepRate),
            ..Default::default()
        };
        let n = name.len().min(39);
        input.name[..n].copy_from_slice(&name.as_bytes()[..n]);
        out.push(input);
        slots |= 1 << slot;
    }
    Some((out, slots, rect_elems))
}

impl Drop for MetalPipeline {
    // Lists recorded or running may still use it (command buffers keep no
    // references): released frames on (`metal::memory::bury`). A render
    // pipeline goes with the last title pipeline that holds it.
    fn drop(&mut self) {
        let compute = if self.render.is_none() { self.handle } else { 0 };
        for h in [compute, self.depth] {
            if h != 0 {
                crate::metal::memory::bury(h);
            }
        }
    }
}

/// Pipelines made: compute, vertex, mesh, geometry.
static MADE: [AtomicU64; 4] = [const { AtomicU64::new(0) }; 4];
/// Pipelines refused: input layout, rectangle list, unsupported/converter, untranslated stage, mesh>32KiB.
static REFUSED: [AtomicU64; 5] = [const { AtomicU64::new(0) }; 5];
/// Direct MSL compute pipelines: compiled ok, compile failed (fell back to DXIL), emitted None.
static DIRECT_MSL_OK: AtomicU64 = AtomicU64::new(0);
static DIRECT_MSL_ERR: AtomicU64 = AtomicU64::new(0);
static DIRECT_MSL_SKIP: AtomicU64 = AtomicU64::new(0);

/// Generic external shader override directory (`MACBOX_SHADER_OVERRIDE_DIR`,
/// or `<MACBOX_DATA_DIR>/shaders` if it exists). Users may place `<hash>.metal`
/// (optional first-line `// threads: X,Y,Z` override) or `<hash>.dxil` files
/// outside the repository; invalid or failing overrides fall back cleanly to
/// the translated shader.
fn shader_override_dir() -> Option<&'static std::path::Path> {
    static DIR: std::sync::OnceLock<Option<std::path::PathBuf>> = std::sync::OnceLock::new();
    DIR.get_or_init(|| {
        let explicit = std::env::var_os("MACBOX_SHADER_OVERRIDE_DIR")
            .filter(|v| !v.is_empty())
            .map(std::path::PathBuf::from);
        let candidate = explicit.or_else(|| {
            std::env::var_os("MACBOX_DATA_DIR")
                .filter(|v| !v.is_empty())
                .map(|d| std::path::PathBuf::from(d).join("shaders"))
        })?;
        if candidate.is_dir() {
            tracing::info!(dir = %candidate.display(), "metal: external shader override directory active");
            Some(candidate)
        } else {
            None
        }
    })
    .as_deref()
}

/// Where translated compute shaders are written (`MACBOX_SHADER_DUMP_DIR`, a
/// directory outside the repository), in the override directory's format: so
/// one can be edited and placed in `MACBOX_SHADER_OVERRIDE_DIR` to measure a
/// change to that shader alone.
fn shader_dump_dir() -> Option<&'static std::path::Path> {
    static DIR: std::sync::OnceLock<Option<std::path::PathBuf>> = std::sync::OnceLock::new();
    DIR.get_or_init(|| {
        let dir = std::path::PathBuf::from(std::env::var_os("MACBOX_SHADER_DUMP_DIR").filter(|v| !v.is_empty())?);
        match std::fs::create_dir_all(&dir) {
            Ok(()) => {
                tracing::info!(dir = %dir.display(), "metal: writing translated compute shaders (MACBOX_SHADER_DUMP_DIR)");
                Some(dir)
            }
            Err(e) => {
                tracing::warn!(dir = %dir.display(), error = %e, "metal: MACBOX_SHADER_DUMP_DIR cannot be created; nothing is written");
                None
            }
        }
    })
    .as_deref()
}

/// The files `dump_compute` writes for a shader: `<hash>.dxil`, the container
/// the pipeline is made from, and `<hash>.metal`, the translator's MSL (when
/// it made one) after a `// threads: X,Y,Z` line the override loader reads.
fn dump_files(hash: &str, container: &[u8], msl: Option<&(String, [u32; 3])>) -> Vec<(String, Vec<u8>)> {
    let mut files = vec![(format!("{hash}.dxil"), container.to_vec())];
    if let Some((src, [x, y, z])) = msl {
        files.push((format!("{hash}.metal"), format!("// threads: {x},{y},{z}\n{src}").into_bytes()));
    }
    files
}

/// Writes a compute shader to `MACBOX_SHADER_DUMP_DIR` once: files already
/// there (an earlier run's, or one being edited) are left as they are.
fn dump_compute(hash: &str, container: &[u8], msl: Option<&(String, [u32; 3])>) {
    let Some(dir) = shader_dump_dir() else { return };
    if hash.len() != 16 || !hash.bytes().all(|b| b.is_ascii_hexdigit()) {
        return;
    }
    for (name, bytes) in dump_files(hash, container, msl) {
        let path = dir.join(name);
        if !path.exists() && let Err(e) = std::fs::write(&path, bytes) {
            tracing::warn!(path = %path.display(), error = %e, "metal: a translated shader could not be written");
        }
    }
}

fn parse_msl_threads_hint(src: &str, fallback: [u64; 3]) -> [u64; 3] {
    let Some(first) = src.lines().next() else {
        return fallback;
    };
    let Some(rest) = first.trim().strip_prefix("// threads:") else {
        return fallback;
    };
    let nums: Vec<u64> = rest
        .split(|c: char| c == ',' || c == 'x' || c.is_whitespace())
        .filter(|s| !s.is_empty())
        .filter_map(|s| s.parse::<u64>().ok())
        .collect();
    if nums.len() == 3 && nums.iter().all(|&n| n > 0 && n <= 1024) {
        [nums[0], nums[1], nums[2]]
    } else {
        fallback
    }
}

fn load_compute_override(
    m: &crate::metal::Metal,
    hash: &str,
    default_threads: [u64; 3],
    checked: bool,
) -> Option<crate::metal::ComputePipeline> {
    let dir = shader_override_dir()?;
    if hash.len() != 16 || !hash.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let msl_path = dir.join(format!("{hash}.metal"));
    if let Ok(src) = std::fs::read_to_string(&msl_path) {
        let threads = parse_msl_threads_hint(&src, default_threads);
        match m.compute_pipeline_msl(&src, threads) {
            Ok(p) => {
                tracing::info!(hash, path = %msl_path.display(), ?threads, "metal: loaded external .metal compute override");
                return Some(p);
            }
            Err(e) => {
                tracing::warn!(hash, path = %msl_path.display(), error = %e, "metal: external .metal compute override failed; falling back");
            }
        }
    }
    let dxil_path = dir.join(format!("{hash}.dxil"));
    if let Ok(bytes) = std::fs::read(&dxil_path) {
        match m.compute_pipeline(&bytes, checked) {
            Ok(p) => {
                tracing::info!(hash, path = %dxil_path.display(), "metal: loaded external .dxil compute override");
                return Some(p);
            }
            Err(e) => {
                tracing::warn!(hash, path = %dxil_path.display(), error = %e, "metal: external .dxil compute override failed; falling back");
            }
        }
    }
    None
}

/// Whether compute pipelines log the id the bridge's GPU profiler gives
/// them in `gpu_hot/frame` (`MACBOX_METAL_STATS=2` and up, where the bridge
/// records it), so a hot pipeline can be traced to its shader.
fn profile_ids_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| std::env::var("MACBOX_METAL_STATS").is_ok_and(|v| v.trim().parse::<u32>().is_ok_and(|l| l >= 2)))
}

/// The bridge's per-pipeline profiler id of a container: FNV-1a over its
/// first 4096 bytes, mixed with its length (`gprof_note_cpipe` in
/// `tools/macos/metal-bridge.sh`), low 32 bits as `gpu_hot` prints it.
fn profile_id(container: &[u8]) -> u32 {
    let mut h: u64 = 14_695_981_039_346_656_037;
    for &b in container.iter().take(4096) {
        h ^= u64::from(b);
        h = h.wrapping_mul(1_099_511_628_211);
    }
    h ^= (container.len() as u64).wrapping_mul(1_099_511_628_211);
    h as u32
}

pub(crate) fn direct_msl_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| std::env::var("MACBOX_METAL_DIRECT_MSL").is_ok_and(|v| v == "1"))
}

/// Whether compute shaders are translated to Metal source too: to build
/// pipelines from it, to write it out, or for its group size, which an
/// override without a `// threads:` line takes.
pub(crate) fn wants_msl() -> bool {
    crate::metal::on() && (direct_msl_on() || shader_dump_dir().is_some() || shader_override_dir().is_some())
}

pub(crate) fn direct_msl_stats() -> String {
    format!(
        "pipe_ok={} pipe_err={} pipe_skip={} emit=({})",
        DIRECT_MSL_OK.load(Ordering::Relaxed),
        DIRECT_MSL_ERR.load(Ordering::Relaxed),
        DIRECT_MSL_SKIP.load(Ordering::Relaxed),
        gdk_shader::emit::direct_msl_stats(),
    )
}

/// (compute, vertex, mesh, geometry) pipelines made so far.
pub(crate) fn made() -> [u64; 4] {
    MADE.each_ref().map(|r| r.load(Ordering::Relaxed))
}

/// (input_layout, rect_list, unsupported_or_converter, untranslated, mesh_over_32k) pipelines refused so far.
pub(crate) fn refused() -> [u64; 5] {
    REFUSED.each_ref().map(|r| r.load(Ordering::Relaxed))
}

fn refuse(why: usize, text: &str, shaders: &[Arc<Shader>]) -> Option<MetalPipeline> {
    REFUSED[why.min(REFUSED.len() - 1)].fetch_add(1, Ordering::Relaxed);
    tracing::debug!(why, ?shaders, "metal: pipeline refused: {text}");
    None
}

/// `D3D12_BLEND` as `MTLBlendFactor`.
fn blend_factor(b: D3D12_BLEND) -> u64 {
    match b.0 {
        1 => 0,
        2 => 1,
        3 => 2,
        4 => 3,
        5 => 4,
        6 => 5,
        7 => 8,
        8 => 9,
        9 => 6,
        10 => 7,
        11 => 10,
        14 => 11,
        15 => 12,
        16 => 15,
        17 => 16,
        18 => 17,
        19 => 18,
        20 => 13,
        21 => 14,
        _ => 1,
    }
}

/// `D3D12_BLEND_OP` as `MTLBlendOperation`.
fn blend_op(o: D3D12_BLEND_OP) -> u64 {
    (o.0 as u64).saturating_sub(1).min(4)
}

/// `D3D12_COMPARISON_FUNC` as `MTLCompareFunction` (0, none, as always).
pub(crate) fn compare(c: D3D12_COMPARISON_FUNC) -> u64 {
    match c.0 {
        1..=8 => c.0 as u64 - 1,
        _ => 7,
    }
}

/// `D3D12_STENCIL_OP` as `MTLStencilOperation`.
fn stencil_op(o: D3D12_STENCIL_OP) -> u64 {
    (o.0 as u64).saturating_sub(1).min(7)
}

/// The D3D12 write mask (red 1, green 2, blue 4, alpha 8) as Metal's
/// (red 8, green 4, blue 2, alpha 1).
fn write_mask(m: u8) -> u64 {
    u64::from(m & 1) << 3 | u64::from(m & 2) << 1 | u64::from(m & 4) >> 1 | u64::from(m & 8) >> 3
}

/// Stencil ops a repeated draw can run again without changing the result
/// (keep, zero, replace with the same reference); increments, decrements
/// and invert would apply once per replay.
fn replay_safe_stencil(f: &D3D12_DEPTH_STENCILOP_DESC) -> bool {
    [f.StencilFailOp, f.StencilDepthFailOp, f.StencilPassOp]
        .iter()
        .all(|&op| op == D3D12_STENCIL_OP_KEEP || op == D3D12_STENCIL_OP_ZERO || op == D3D12_STENCIL_OP_REPLACE)
}

/// Whether a conservative-raster pipeline draws opaque scene geometry: at
/// least three colour targets and a depth target, no blending, and stencil
/// off or only replay-safe ([`replay_safe_stencil`]). Drawing such a draw
/// again only adds coverage.
fn scene_conservative(g: &GraphicsState, blend: &D3D12_BLEND_DESC, stencil_on: bool) -> bool {
    let independent = blend.IndependentBlendEnable.as_bool();
    let d = &g.depth;
    g.rasterizer.ConservativeRaster.0 != 0
        && g.targets.NumRenderTargets >= 3
        && g.depth_format.0 != 0
        && (!stencil_on || [&d.FrontFace, &d.BackFace].iter().all(|f| replay_safe_stencil(f)))
        && (0..(g.targets.NumRenderTargets as usize).min(8))
            .all(|i| !blend.RenderTarget[if independent { i } else { 0 }].BlendEnable.as_bool())
}

/// The targets, blending, depth state and raster state of `g`.
fn graphics(g: &GraphicsState) -> Result<(RenderTargets, DepthArgs, bool, Raster), &'static str> {
    let mut t = RenderTargets { samples: u64::from(g.samples.Count.max(1)), ..Default::default() };
    let blend = host_blend(&g.blend, &g.targets);
    let independent = blend.IndependentBlendEnable.as_bool();
    for i in 0..(g.targets.NumRenderTargets as usize).min(8) {
        let format = format::pixel(g.targets.RTFormats[i].0 as u32);
        if format == mtl::INVALID && g.targets.RTFormats[i].0 != 0 {
            return Err("a target format Metal has not");
        }
        t.colors[i] = format;
        let b = &blend.RenderTarget[if independent { i } else { 0 }];
        t.blend[i] = blend_word(
            b.BlendEnable.as_bool(),
            [blend_factor(b.SrcBlend), blend_factor(b.DestBlend), blend_op(b.BlendOp)],
            [blend_factor(b.SrcBlendAlpha), blend_factor(b.DestBlendAlpha), blend_op(b.BlendOpAlpha)],
            write_mask(b.RenderTargetWriteMask),
        );
    }
    t.alpha_to_coverage = blend.AlphaToCoverageEnable.as_bool();
    let depth_format = format::pixel(g.depth_format.0 as u32);
    if format::has_depth(depth_format) {
        t.depth = depth_format;
    }
    let stencil_target = format::has_stencil(depth_format);
    if stencil_target {
        t.stencil = depth_format;
    }
    t.topology = match g.topology.0 {
        0..=3 => g.topology.0 as u64,
        QUADS | RECTANGLES => 3,
        _ => return Err("a topology Metal has not"),
    };
    let d = &g.depth;
    let depth_on = d.DepthEnable.as_bool() && t.depth != 0;
    let stencil_on = d.StencilEnable.as_bool() && stencil_target;
    let face = |f: &D3D12_DEPTH_STENCILOP_DESC| {
        [stencil_op(f.StencilFailOp), stencil_op(f.StencilDepthFailOp), stencil_op(f.StencilPassOp), compare(f.StencilFunc)]
    };
    let depth = DepthArgs {
        compare: if depth_on { compare(d.DepthFunc) } else { 7 },
        write: u64::from(depth_on && d.DepthWriteMask == D3D12_DEPTH_WRITE_MASK_ALL),
        stencil: u64::from(stencil_on),
        front: face(&d.FrontFace),
        back: face(&d.BackFace),
        read_mask: u64::from(d.StencilReadMask),
        write_mask: u64::from(d.StencilWriteMask),
        ..Default::default()
    };
    let r = &g.rasterizer;
    let raster = Raster {
        cull: match r.CullMode.0 {
            2 => 1,
            3 => 2,
            _ => 0,
        },
        winding: u64::from(r.FrontCounterClockwise.as_bool()),
        fill: u64::from(r.FillMode == D3D12_FILL_MODE_WIREFRAME),
        bias: [r.DepthBias as f32, r.SlopeScaledDepthBias, r.DepthBiasClamp],
        clip: u64::from(!r.DepthClipEnable.as_bool()),
        conservative: r.ConservativeRaster.0 != 0,
        scene: scene_conservative(g, &blend, stencil_on),
    };
    Ok((t, depth, depth_on || stencil_on, raster))
}

impl MetalPipeline {
    /// A Metal pipeline for one compute shader, or vertex (or mesh) and
    /// pixel shaders with the graphics state `g`; `None` (said once per
    /// reason, counted in [`refused`]) when it cannot be made.
    pub(crate) fn new(shaders: &[Arc<Shader>], g: Option<&GraphicsState>) -> Option<MetalPipeline> {
        let m = crate::metal::metal()?;
        let find = |stage| shaders.iter().find(|s| s.stage == stage);
        let compute = match shaders {
            [cs] if cs.stage == "compute" => Some(cs),
            _ => None,
        };
        if compute.is_none() && shaders.iter().any(|s| !matches!(s.stage, "vertex" | "pixel" | "mesh")) {
            return refuse(2, "only vertex, mesh, pixel and compute stages are translated", shaders);
        }
        let mesh = find("mesh");
        let mut stages: Vec<(Arc<Shader>, Visibility)> = if let Some(cs) = compute {
            vec![(cs.clone(), Visibility::All)]
        } else {
            let first = match (mesh, find("vertex")) {
                (Some(ms), _) => (ms.clone(), Visibility::Mesh),
                (None, Some(vs)) => (vs.clone(), Visibility::Vertex),
                (None, None) => return refuse(2, "no vertex or mesh shader", shaders),
            };
            let mut v = vec![first];
            v.extend(find("pixel").map(|ps| (ps.clone(), Visibility::Pixel)));
            v
        };
        if stages.iter().any(|(s, _)| s.translated().is_none()) {
            return refuse(3, "a stage not translated", shaders);
        }
        // Mesh outputs over Metal's 32 KiB: translated again together with
        // the pixel shader, as the D3D12 path does.
        if let Some(ms) = mesh.filter(|_| super::link_mesh_outputs())
            && let Some(bytes) = gdk_shader::emit::mesh_outputs(&ms.translated()?.host.dxil)
                .map(|o| o.bytes().max(o.metal_bytes()))
            && bytes > super::link_mesh_over()
            && let Some((ms, ps)) = super::translate_linked(ms, find("pixel").map(Arc::as_ref))
        {
            stages = vec![(ms, Visibility::Mesh)];
            stages.extend(ps.map(|ps| (ps, Visibility::Pixel)));
        }
        if mesh.is_some()
            && super::refuse_over_limit_mesh()
            && let Some(o) = gdk_shader::emit::mesh_outputs(&stages[0].0.translated()?.host.dxil)
            && o.metal_bytes() > gdk_shader::emit::METAL_MESH_OUTPUT_BYTES
        {
            tracing::warn!(
                mesh = %stages[0].0.hash,
                bytes = o.bytes(),
                metal_bytes = o.metal_bytes(),
                "metal: refusing mesh pipeline still over Metal's 32 KiB limit after linking"
            );
            return refuse(4, "mesh outputs over 32 KiB", shaders);
        }
        let host: Vec<(&gdk_shader::emit::HostShader, Visibility)> =
            stages.iter().map(|(s, v)| Some((&s.translated()?.host, *v))).collect::<Option<_>>()?;
        let layout = layout(&host, compute.is_some(), true);
        let stage_samplers = |v: Visibility| {
            let s = layout.root.for_stage(v).samplers;
            if s.is_empty() { 0 } else { crate::descriptor::metal::static_sampler_table(&s).unwrap_or(0) }
        };
        let container = |shader: &gdk_shader::emit::HostShader, v: Visibility| {
            with_root_signature(&shader.dxil, &layout.root.for_stage(v).serialize())
        };
        if let Some(cs) = compute {
            let c = match container(host[0].0, Visibility::All) {
                Ok(c) => c,
                Err(e) => {
                    tracing::warn!(error = %e, ?shaders, "metal: a translated container would not take its root signature");
                    return refuse(2, "container", shaders);
                }
            };
            let compute_access = cs
                .translated()
                .map_or(ComputeAccess::CONSERVATIVE, |t| ComputeAccess::from_translated(&t));
            let compute_samplers = vec![stage_samplers(Visibility::All)];
            // MACBOX_METAL_BOUNDS_SHADERS: compute shaders (hashes, `*` for all) that read a
            // buffer past its end and need the zeros D3D12 reads there keep the converter's
            // bounds checks, which MACBOX_METAL_FAST_IR drops for speed.
            static BOUNDS: std::sync::OnceLock<String> = std::sync::OnceLock::new();
            let list = BOUNDS.get_or_init(|| std::env::var("MACBOX_METAL_BOUNDS_SHADERS").unwrap_or_default());
            let checked = list.split(|c: char| c == ',' || c.is_whitespace()).any(|h| h == "*" || h.eq_ignore_ascii_case(&stages[0].0.hash));
            let default_threads = host[0]
                .0
                .msl
                .as_ref()
                .map_or([64, 1, 1], |(_, t)| t.map(u64::from));
            dump_compute(&cs.hash, &c, host[0].0.msl.as_ref());
            let external = load_compute_override(m, &cs.hash, default_threads, checked);
            let direct = if external.is_none() && direct_msl_on() && !checked {
                if let Some((msl, threads)) = host[0].0.msl.as_ref() {
                    match m.compute_pipeline_msl(msl, threads.map(u64::from)) {
                        Ok(p) => {
                            DIRECT_MSL_OK.fetch_add(1, Ordering::Relaxed);
                            Some(p)
                        }
                        Err(e) => {
                            DIRECT_MSL_ERR.fetch_add(1, Ordering::Relaxed);
                            tracing::warn!(
                                hash = %cs.hash,
                                error = %e,
                                "metal: direct MSL compute compile failed; falling back to DXIL"
                            );
                            None
                        }
                    }
                } else {
                    DIRECT_MSL_SKIP.fetch_add(1, Ordering::Relaxed);
                    None
                }
            } else {
                None
            };
            let built = match external.or(direct) {
                Some(p) => Ok(p),
                None => {
                    if profile_ids_on() {
                        tracing::info!(
                            profile_id = format_args!("{:08x}", profile_id(&c)),
                            shader = %cs.hash,
                            "metal: compute pipeline profile id (the id gpu_hot/frame lists)"
                        );
                    }
                    m.compute_pipeline(&c, checked)
                }
            };
            let reads_typed_buffer = stages[0].0.translated().map_or(true, |t| t.reads_typed_buffer);
            let writes_buf_uavs = (compute_access.uav_write_mask & 1) != 0;
            let writes_title_memory = compute_access.writes_title_memory;
            return match built {
                Ok(p) => Some(count_made(0, MetalPipeline {
                    compute: true,
                    mesh: false,
                    writes_tex_uavs: (compute_access.uav_write_mask & 2) != 0,
                    compute_access,
                    reads_typed_buffer,
                    writes_buf_uavs,
                    writes_title_memory,
                    handle: p.handle,
                    render: None,
                    #[cfg(feature = "diagnostics")]
                    render_log: None,
                    threads: p.threads,
                    depth: 0,
                    raster: Raster::default(),
                    layout,
                    stages,
                    geometry: None,
                    vertex_slots: 0,
                    rect_inputs: Vec::new(),
                    static_samplers: compute_samplers,
                })),
                Err(e) => {
                    tracing::warn!(error = %e, ?shaders, "metal: compute pipeline refused");
                    refuse(2, "compute pipeline", shaders)
                }
            };
        }
        let Some(g) = g else {
            return refuse(2, "a graphics pipeline without its state", shaders);
        };
        let Some((inputs, vertex_slots, rect_elems)) = vertex_inputs(&g.inputs) else {
            return refuse(0, "an input layout Metal's vertex fetch cannot read", shaders);
        };
        let rect_inputs = if !inputs.is_empty() { rect_elems } else { Vec::new() };
        // Rectangle lists without input layouts: the geometry shader that adds
        // each rectangle's fourth corner, as on the D3D12 path (which refuses
        // those whose pixel shader reads non-provoking vertex values too).
        // Rectangle lists with input layouts run as plain vertex pipelines and
        // expand rectangles into triangles at submission (`primitive::expand_rects`).
        let geometry = if rect_list(g, &inputs) {
            if stages[0].1 != Visibility::Vertex {
                return refuse(1, "a rectangle list without a vertex shader", shaders);
            }
            if host.get(1).is_some_and(|(ps, _)| gdk_shader::emit::needs_vertex_deltas(&ps.dxil)) {
                return refuse(1, "non-provoking vertex values in a rectangle list", shaders);
            }
            match gdk_shader::emit::rectangle_gs(&host[0].0.dxil) {
                Ok(gs) => Some(gs),
                Err(e) => {
                    tracing::warn!(error = %e, ?shaders, "metal: no rectangle geometry shader");
                    return refuse(1, "no rectangle geometry shader", shaders);
                }
            }
        } else {
            None
        };
        let (targets, depth_args, depth_used, raster) = match graphics(g) {
            Ok(t) => t,
            Err(why) => return refuse(2, why, shaders),
        };
        let containers: Option<Vec<Vec<u8>>> = host.iter().map(|&(s, v)| container(s, v).ok()).collect();
        let Some(containers) = containers else {
            return refuse(2, "container", shaders);
        };
        let is_mesh = stages[0].1 == Visibility::Mesh;
        let fragment = (containers.len() > 1).then(|| containers[1].as_slice());
        let first = match &geometry {
            Some(gs) => Program::Geometry { vertex: &containers[0], geometry: gs },
            None if is_mesh => Program::Mesh(&containers[0]),
            None => Program::Vertex(&containers[0]),
        };
        let rect_gs_src = if !is_mesh
            && inputs.is_empty()
            && geometry.is_none()
            && !host.get(1).is_some_and(|(ps, _)| gdk_shader::emit::needs_vertex_deltas(&ps.dxil))
        {
            Some(Box::new(RectGsSource {
                vs_dxil: host[0].0.dxil.clone(),
                vs_container: containers[0].clone(),
                ps_container: containers.get(1).cloned(),
                targets,
                last_try: None,
            }))
        } else {
            None
        };
        let kind = if geometry.is_some() { 3 } else if is_mesh { 2 } else { 1 };
        let (render, shared) = match render_shared(m, shared_pso(), first, fragment, &targets, &inputs, rect_gs_src) {
            Ok((render, shared)) => {
                if shared {
                    SHARED[kind - 1].fetch_add(1, Ordering::Relaxed);
                }
                (render, shared)
            }
            Err(e) => {
                tracing::warn!(error = %e, ?shaders, "metal: render pipeline refused");
                return refuse(2, "render pipeline", shaders);
            }
        };
        let depth = if depth_used { m.depth_state(depth_args).unwrap_or(0) } else { 0 };
        let static_samplers = stages.iter().map(|&(_, v)| stage_samplers(v)).collect();
        let mut writes_tex_uavs = false;
        let mut reads_typed_buffer = false;
        let mut writes_buf_uavs = false;
        let mut writes_title_memory = false;
        for (s, _) in &stages {
            if let Some(t) = s.translated() {
                let acc = ComputeAccess::from_translated(t);
                writes_tex_uavs |= (acc.uav_write_mask & 2) != 0;
                reads_typed_buffer |= t.reads_typed_buffer;
                writes_buf_uavs |= (acc.uav_write_mask & 1) != 0;
                writes_title_memory |= acc.writes_title_memory;
            } else {
                writes_tex_uavs = true;
                reads_typed_buffer = true;
                writes_buf_uavs = true;
                writes_title_memory = true;
            }
        }
        let threads = render.threads;
        // Only the pipeline log says whether it was shared.
        #[cfg(not(feature = "diagnostics"))]
        let _ = shared;
        Some(count_made(kind, MetalPipeline {
            compute: false,
            mesh: is_mesh,
            writes_tex_uavs,
            compute_access: ComputeAccess::CONSERVATIVE,
            reads_typed_buffer,
            writes_buf_uavs,
            writes_title_memory,
            handle: render.handle,
            threads,
            render: Some(render),
            #[cfg(feature = "diagnostics")]
            render_log: Some(render_log(&crate::metal::render_key(first, fragment, &targets, &inputs), shared)),
            depth,
            // UAV writes (atomics, counters) are not scene geometry.
            raster: Raster { scene: raster.scene && !writes_tex_uavs && !writes_buf_uavs && !writes_title_memory, ..raster },
            layout,
            stages,
            geometry: geometry.map(|_| threads),
            vertex_slots,
            rect_inputs,
            static_samplers,
        }))
    }
}

/// diagnostics: a render pipeline's line in `MACBOX_PIPELINE_LOG`: its
/// render key ([`crate::metal::render_key`]) and whether another title
/// pipeline had made it (`shared`) or this one did (`made`).
#[cfg(feature = "diagnostics")]
fn render_log(key: &[u8; 32], shared: bool) -> String {
    let hex: String = key.iter().map(|b| format!("{b:02x}")).collect();
    format!("{hex}\t{}", if shared { "shared" } else { "made" })
}

/// A rectangle list without an input layout: drawn through the geometry
/// program that adds each rectangle's fourth corner.
fn rect_list(g: &GraphicsState, inputs: &[VertexInput]) -> bool {
    inputs.is_empty() && g.topology.0 == RECTANGLES
}

/// Counts a pipeline made of kind `kind` (compute, vertex, mesh, geometry).
fn count_made(kind: usize, p: MetalPipeline) -> MetalPipeline {
    MADE[kind].fetch_add(1, Ordering::Relaxed);
    p
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The id must be the bridge's: FNV-1a over at most the first 4096
    /// bytes, then the length mixed in.
    #[test]
    fn the_profile_id_is_the_bridges() {
        assert_eq!(profile_id(b"DXBC"), 0x71e4_cd92);
        let long: Vec<u8> = (0..20).flat_map(|_| 0..=255u8).collect();
        assert_eq!(profile_id(&long), 0x89f2_af25, "past 4096 bytes only the length counts");
    }

    /// A dump is what the override loader reads back: the container as
    /// `.dxil`, the MSL as `.metal` after the threads line it parses.
    #[test]
    fn dumped_files_are_the_override_format() {
        let msl = ("kernel void k() {}".to_owned(), [8, 4, 1]);
        let files = dump_files("0123456789abcdef", b"DXBC", Some(&msl));
        assert_eq!(files[0], ("0123456789abcdef.dxil".to_owned(), b"DXBC".to_vec()));
        assert_eq!(files[1].0, "0123456789abcdef.metal");
        let src = String::from_utf8(files[1].1.clone()).unwrap();
        assert_eq!(parse_msl_threads_hint(&src, [64, 1, 1]), [8, 4, 1]);
        assert!(src.ends_with("kernel void k() {}"));
        assert_eq!(dump_files("0123456789abcdef", b"DXBC", None).len(), 1, "no MSL: the container alone");
    }

    #[test]
    fn d3d12_render_state_values_become_metals() {
        // ZERO, ONE, SRC_ALPHA, INV_SRC_ALPHA, DEST_COLOR, BLEND_FACTOR.
        let got: Vec<u64> = [1, 2, 5, 6, 9, 14].iter().map(|&b| blend_factor(D3D12_BLEND(b))).collect();
        assert_eq!(got, [0, 1, 4, 5, 6, 11]);
        assert_eq!(blend_op(D3D12_BLEND_OP_REV_SUBTRACT), 2);
        assert_eq!(compare(D3D12_COMPARISON_FUNC_LESS_EQUAL), 3);
        assert_eq!(compare(D3D12_COMPARISON_FUNC(0)), 7);
        assert_eq!(stencil_op(D3D12_STENCIL_OP_REPLACE), 2);
        assert_eq!(write_mask(0xf), 0xf);
        assert_eq!(write_mask(1), 8, "red");
        assert_eq!(write_mask(8), 1, "alpha");
    }

    #[test]
    fn graphics_state_becomes_targets_depth_and_raster() {
        let mut g = GraphicsState::default();
        g.targets.NumRenderTargets = 2;
        g.targets.RTFormats[0] = windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT(28);
        g.targets.RTFormats[1] = windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT(10);
        g.depth_format = windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT(20);
        g.topology = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
        g.rasterizer.CullMode = D3D12_CULL_MODE_NONE;
        g.rasterizer.FrontCounterClockwise = true.into();
        let (t, d, used, r) = graphics(&g).unwrap();
        assert_eq!(t.colors[..3], [mtl::RGBA8_UNORM, mtl::RGBA16_FLOAT, 0]);
        assert_eq!((t.depth, t.stencil), (mtl::DEPTH32_FLOAT_STENCIL8, mtl::DEPTH32_FLOAT_STENCIL8));
        assert_eq!(t.topology, 3);
        assert!(used);
        assert_eq!((d.compare, d.write, d.stencil), (1, 1, 0), "less, written, no stencil");
        assert_eq!((r.cull, r.winding, r.clip), (0, 1, 0));
        // D3D12's default blend: one, zero, add, every channel.
        assert_eq!(t.blend[0], blend_word(false, [1, 0, 0], [1, 0, 0], 15));
    }

    /// Opaque conservative-raster geometry drawn to three or more colour
    /// targets and depth is scene geometry; blending, too few targets, no
    /// depth, no conservative rasterization or stencil ops that count are not.
    #[test]
    fn scene_conservative_pipelines_are_opaque_multi_target_ones() {
        use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT;
        let scene = |change: &dyn Fn(&mut GraphicsState)| {
            let mut g = GraphicsState::default();
            g.targets.NumRenderTargets = 3;
            for i in 0..3 {
                g.targets.RTFormats[i] = DXGI_FORMAT(28);
            }
            g.depth_format = DXGI_FORMAT(20);
            g.topology = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
            g.rasterizer.ConservativeRaster = D3D12_CONSERVATIVE_RASTERIZATION_MODE_ON;
            change(&mut g);
            graphics(&g).unwrap().3.scene
        };
        assert!(scene(&|_| {}));
        assert!(!scene(&|g| g.rasterizer.ConservativeRaster = D3D12_CONSERVATIVE_RASTERIZATION_MODE_OFF), "not conservative");
        assert!(!scene(&|g| g.targets.NumRenderTargets = 2), "two colour targets");
        assert!(!scene(&|g| g.depth_format = DXGI_FORMAT(0)), "no depth target");
        assert!(!scene(&|g| g.blend.RenderTarget[0].BlendEnable = true.into()), "blending");
        let stencil = |back: D3D12_STENCIL_OP| {
            move |g: &mut GraphicsState| {
                g.depth.StencilEnable = true.into();
                g.depth.FrontFace.StencilPassOp = D3D12_STENCIL_OP_REPLACE;
                g.depth.BackFace.StencilPassOp = back;
            }
        };
        assert!(scene(&stencil(D3D12_STENCIL_OP_REPLACE)), "stencil replace is replay-safe");
        assert!(!scene(&stencil(D3D12_STENCIL_OP_INCR)), "stencil increment is not");
    }

    #[test]
    fn append_aligned_vertex_elements_align_to_four_bytes() {
        use windows::Win32::Graphics::Direct3D12::D3D12_INPUT_ELEMENT_DESC;
        use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT;
        let name = c"TEXCOORD";
        let desc = [
            D3D12_INPUT_ELEMENT_DESC {
                SemanticName: windows::core::PCSTR(name.as_ptr().cast()),
                SemanticIndex: 0,
                Format: DXGI_FORMAT(61), // R8_UNORM (1 byte)
                InputSlot: 0,
                AlignedByteOffset: u32::MAX,
                ..Default::default()
            },
            D3D12_INPUT_ELEMENT_DESC {
                SemanticName: windows::core::PCSTR(name.as_ptr().cast()),
                SemanticIndex: 1,
                Format: DXGI_FORMAT(41), // R32_FLOAT (4 bytes)
                InputSlot: 0,
                AlignedByteOffset: u32::MAX,
                ..Default::default()
            },
        ];
        let (inputs, slots, _) = vertex_inputs(&desc).expect("vertex inputs");
        assert_eq!(slots, 1);
        assert_eq!(inputs[0].offset, 0);
        assert_eq!(inputs[1].offset, 4);
    }

    /// A subobject as a pipeline stream holds it: its kind, then its data.
    #[repr(C, align(8))]
    struct Sub<T>(u32, T);

    fn read<T>(g: &mut GraphicsState, kind: u32, data: T) {
        let sub = Sub(kind, data);
        // SAFETY: a whole subobject of `kind`.
        unsafe { g.read(kind, std::ptr::from_ref(&sub).cast()) };
    }

    /// One colour target (RGBA8), depth (D32S8), triangles, no input layout.
    fn base_state() -> GraphicsState {
        let mut g = GraphicsState::default();
        g.targets.NumRenderTargets = 1;
        g.targets.RTFormats[0] = windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT(28);
        g.depth_format = windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT(20);
        g.topology = D3D12_PRIMITIVE_TOPOLOGY_TYPE_TRIANGLE;
        g
    }

    /// The render key of a title pipeline with `g` and made-up programs.
    fn key_of(g: &GraphicsState) -> [u8; 32] {
        let (targets, ..) = graphics(g).expect("a state Metal takes");
        let (inputs, ..) = vertex_inputs(&g.inputs).expect("an input layout Metal takes");
        let first = if rect_list(g, &inputs) {
            crate::metal::Program::Geometry { vertex: b"vertex", geometry: b"geometry" }
        } else {
            crate::metal::Program::Vertex(b"vertex")
        };
        crate::metal::render_key(first, Some(b"pixel"), &targets, &inputs)
    }

    /// What Metal sets per draw or keeps in a depth-stencil state of its
    /// own (or does not have) is not part of the render pipeline.
    #[test]
    fn state_metal_sets_per_draw_leaves_the_render_key_alone() {
        let base = key_of(&base_state());
        let same: [(&str, fn(&mut GraphicsState)); 18] = [
            ("depth test", |g| g.depth.DepthEnable = false.into()),
            ("depth compare", |g| g.depth.DepthFunc = D3D12_COMPARISON_FUNC_ALWAYS),
            ("depth write", |g| g.depth.DepthWriteMask = D3D12_DEPTH_WRITE_MASK_ZERO),
            ("stencil test", |g| g.depth.StencilEnable = true.into()),
            ("stencil masks", |g| {
                g.depth.StencilReadMask = 0x0f;
                g.depth.StencilWriteMask = 0xf0;
            }),
            ("stencil ops", |g| {
                g.depth.FrontFace.StencilPassOp = D3D12_STENCIL_OP_REPLACE;
                g.depth.BackFace.StencilFunc = D3D12_COMPARISON_FUNC_EQUAL;
            }),
            ("cull", |g| g.rasterizer.CullMode = D3D12_CULL_MODE_FRONT),
            ("winding", |g| g.rasterizer.FrontCounterClockwise = true.into()),
            ("fill", |g| g.rasterizer.FillMode = D3D12_FILL_MODE_WIREFRAME),
            ("depth bias", |g| g.rasterizer.DepthBias = 4),
            ("slope bias", |g| g.rasterizer.SlopeScaledDepthBias = 1.5),
            ("bias clamp", |g| g.rasterizer.DepthBiasClamp = 0.25),
            ("depth clip", |g| g.rasterizer.DepthClipEnable = false.into()),
            ("conservative", |g| {
                g.rasterizer.ConservativeRaster = D3D12_CONSERVATIVE_RASTERIZATION_MODE_ON;
            }),
            ("sample mask", |g| g.sample_mask = 1),
            ("strip cut", |g| read(g, 13, D3D12_INDEX_BUFFER_STRIP_CUT_VALUE_0xFFFF.0)),
            ("depth bounds", |g| {
                read(g, 21, D3D12_DEPTH_STENCIL_DESC1 { DepthBoundsTestEnable: true.into(), ..Default::default() });
            }),
            ("quads drawn as triangles", |g| g.topology = D3D12_PRIMITIVE_TOPOLOGY_TYPE(QUADS)),
        ];
        for (what, change) in same {
            let mut g = base_state();
            change(&mut g);
            assert!(g.describe() != base_state().describe(), "{what}: a title pipeline of its own");
            assert_eq!(key_of(&g), base, "{what}: the same render pipeline");
        }
    }

    /// What the render pipeline is compiled from changes its key.
    #[test]
    fn what_metal_compiles_changes_the_render_key() {
        use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT;
        let base = key_of(&base_state());
        let other: [(&str, fn(&mut GraphicsState)); 13] = [
            ("target format", |g| g.targets.RTFormats[0] = DXGI_FORMAT(10)),
            ("target count", |g| {
                g.targets.NumRenderTargets = 2;
                g.targets.RTFormats[1] = DXGI_FORMAT(28);
            }),
            ("blending", |g| g.blend.RenderTarget[0].BlendEnable = true.into()),
            ("blend factor", |g| {
                g.blend.RenderTarget[0].BlendEnable = true.into();
                g.blend.RenderTarget[0].SrcBlend = D3D12_BLEND_SRC_ALPHA;
            }),
            ("blend operation", |g| {
                g.blend.RenderTarget[0].BlendEnable = true.into();
                g.blend.RenderTarget[0].BlendOp = D3D12_BLEND_OP_MAX;
            }),
            ("write mask", |g| g.blend.RenderTarget[0].RenderTargetWriteMask = 1),
            ("blend of a second target", |g| {
                g.targets.NumRenderTargets = 2;
                g.targets.RTFormats[1] = DXGI_FORMAT(28);
                g.blend.IndependentBlendEnable = true.into();
                g.blend.RenderTarget[1].RenderTargetWriteMask = 0;
            }),
            ("alpha to coverage", |g| g.blend.AlphaToCoverageEnable = true.into()),
            ("depth format", |g| g.depth_format = DXGI_FORMAT(40)),
            ("no depth", |g| g.depth_format = DXGI_FORMAT(0)),
            ("samples", |g| g.samples.Count = 4),
            ("lines", |g| g.topology = D3D12_PRIMITIVE_TOPOLOGY_TYPE_LINE),
            ("rectangles (a geometry program)", |g| g.topology = D3D12_PRIMITIVE_TOPOLOGY_TYPE(RECTANGLES)),
        ];
        for (what, change) in other {
            let mut g = base_state();
            change(&mut g);
            assert!(key_of(&g) != base, "{what}: another render pipeline");
        }
        // An input layout, and an element of it.
        let name = c"TEXCOORD";
        let element = |format: i32, offset: u32| D3D12_INPUT_ELEMENT_DESC {
            SemanticName: windows::core::PCSTR(name.as_ptr().cast()),
            Format: DXGI_FORMAT(format),
            AlignedByteOffset: offset,
            ..Default::default()
        };
        let with = |e: D3D12_INPUT_ELEMENT_DESC| {
            let mut g = base_state();
            let layout = D3D12_INPUT_LAYOUT_DESC { pInputElementDescs: &e, NumElements: 1 };
            read(&mut g, 12, layout);
            key_of(&g)
        };
        let float2 = with(element(16, 0));
        assert!(float2 != base, "an input layout");
        assert!(with(element(2, 0)) != float2, "an element's format");
        assert!(with(element(16, 8)) != float2, "an element's offset");
        // The programs themselves.
        let (targets, ..) = graphics(&base_state()).unwrap();
        let key = |vs: &[u8], ps: Option<&[u8]>| {
            crate::metal::render_key(crate::metal::Program::Vertex(vs), ps, &targets, &[])
        };
        assert_eq!(key(b"vertex", Some(b"pixel")), base);
        assert!(key(b"vertex2", Some(b"pixel")) != base, "another vertex program");
        assert!(key(b"vertex", Some(b"pixel2")) != base, "another pixel program");
        assert!(key(b"vertex", None) != base, "no pixel program");
        let mesh = crate::metal::render_key(crate::metal::Program::Mesh(b"vertex"), Some(b"pixel"), &targets, &[]);
        assert!(mesh != base, "a mesh program of the same bytes");
    }

    /// Blending a target of an integer format is off on Metal, whatever the
    /// title asks: the same render pipeline.
    #[test]
    fn blending_an_integer_target_is_the_same_render_pipeline() {
        let mut g = base_state();
        g.targets.RTFormats[0] = windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT(30);
        let off = key_of(&g);
        g.blend.RenderTarget[0].BlendEnable = true.into();
        assert_eq!(key_of(&g), off);
    }

    /// A render pipeline owns the one a rectangle list is drawn with, made
    /// on its first such draw: they are released together.
    #[test]
    fn a_render_pipeline_owns_its_lazy_rectangle_pipeline() {
        let r = SharedRender::new(7, [0; 3], None);
        assert_eq!(r.owned(), [7], "not made yet");
        let _ = r.rect_gs.set(None);
        assert_eq!(r.owned(), [7], "none could be made");
        // Made-up handles: never released.
        std::mem::forget(r);
        let r = SharedRender::new(7, [0; 3], None);
        let _ = r.rect_gs.set(Some((11, [1, 2, 3])));
        assert_eq!(r.owned(), [7, 11]);
        std::mem::forget(r);
    }

    /// Title pipelines that hold one render pipeline keep it alive.
    #[test]
    fn a_render_pipeline_lives_while_a_title_pipeline_holds_it() {
        let r = Arc::new(SharedRender::new(0, [4, 2, 1], None));
        let held = r.clone();
        drop(r);
        assert_eq!(held.threads, [4, 2, 1]);
        assert_eq!(Arc::strong_count(&held), 1);
    }

    /// One key, one making: later asks get what the first made while
    /// anything holds it; a failure is not kept.
    #[test]
    fn a_key_is_made_once_while_held() {
        let cache = Shared::<u32>::default();
        let made = std::sync::atomic::AtomicUsize::new(0);
        let make = |v: u32| {
            made.fetch_add(1, Ordering::Relaxed);
            Ok(Arc::new(v))
        };
        let (a, hit) = cache.get_or_make([1; 32], || make(10)).unwrap();
        assert!(!hit);
        let (b, hit) = cache.get_or_make([1; 32], || make(20)).unwrap();
        assert!(hit && Arc::ptr_eq(&a, &b) && *b == 10);
        let (c, _) = cache.get_or_make([2; 32], || make(30)).unwrap();
        assert_eq!(*c, 30, "another key");
        drop((a, b));
        let (d, hit) = cache.get_or_make([1; 32], || make(40)).unwrap();
        assert!(!hit && *d == 40, "made again once nothing held it");
        assert!(cache.get_or_make([3; 32], || Err("refused".to_owned())).is_err());
        let (e, hit) = cache.get_or_make([3; 32], || make(50)).unwrap();
        assert!(!hit && *e == 50, "a failure is not kept");
        assert_eq!(made.load(Ordering::Relaxed), 4);
    }

    /// Two workers asking for one key at once: one makes it, the other
    /// waits and gets it.
    #[test]
    fn workers_asking_for_one_key_at_once_make_it_once() {
        let cache = Arc::new(Shared::<u32>::default());
        let made = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let workers: Vec<_> = (0..8)
            .map(|_| {
                let (cache, made) = (cache.clone(), made.clone());
                std::thread::spawn(move || {
                    cache
                        .get_or_make([9; 32], || {
                            made.fetch_add(1, Ordering::Relaxed);
                            std::thread::sleep(std::time::Duration::from_millis(50));
                            Ok(Arc::new(7))
                        })
                        .unwrap()
                        .0
                })
            })
            .collect();
        let got: Vec<Arc<u32>> = workers.into_iter().map(|w| w.join().unwrap()).collect();
        assert_eq!(made.load(Ordering::Relaxed), 1);
        assert!(got.iter().all(|g| Arc::ptr_eq(g, &got[0])));
    }

    /// Pruning drops the keys nothing holds, never one a worker is making.
    #[test]
    fn pruning_keeps_a_key_being_made() {
        let cache = Shared::<u32>::default();
        let kept = cache.get_or_make([1; 32], || Ok(Arc::new(1))).unwrap().0;
        drop(cache.get_or_make([2; 32], || Ok(Arc::new(2))).unwrap());
        // A worker between taking key 3's slot and storing what it made.
        let slot = cache.slot([3; 32]);
        let making = slot.made.lock().unwrap();
        cache.prune();
        assert_eq!(cache.keys(), 2, "key 1 is held and key 3 is being made; key 2 is gone");
        drop(making);
        drop(slot);
        drop(kept);
        cache.prune();
        assert_eq!(cache.keys(), 0);
    }

    /// diagnostics: a render pipeline in `MACBOX_PIPELINE_LOG`, by its
    /// render key and whether another title pipeline had made it.
    #[cfg(feature = "diagnostics")]
    #[test]
    fn the_pipeline_log_names_a_render_pipeline_by_its_key() {
        let key = [0xab; 32];
        assert_eq!(render_log(&key, true), format!("{}\tshared", "ab".repeat(32)));
        assert_eq!(render_log(&[0; 32], false), format!("{}\tmade", "00".repeat(32)));
    }

    #[test]
    fn parse_msl_threads_hint_accepts_valid_and_falls_back() {
        assert_eq!(parse_msl_threads_hint("// threads: 8, 8, 1\nkernel void main() {}", [64, 1, 1]), [8, 8, 1]);
        assert_eq!(parse_msl_threads_hint("// threads: 16x4x1\n", [64, 1, 1]), [16, 4, 1]);
        assert_eq!(parse_msl_threads_hint("kernel void main() {}", [64, 1, 1]), [64, 1, 1]);
        assert_eq!(parse_msl_threads_hint("// threads: 0, 8, 1\n", [64, 1, 1]), [64, 1, 1]);
    }
}
