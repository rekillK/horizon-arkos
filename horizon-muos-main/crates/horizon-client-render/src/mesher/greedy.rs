//! 2D greedy meshing of coplanar opaque full-cube faces within a 16x16x16 section.
//!
//! Merges adjacent axis-aligned faces with identical sprite layer, uniform lighting,
//! and uniform colour into single quads (up to 16x16 blocks), cutting vertex buffer
//! footprint and triangle count on tile-based GPUs such as Mali-G31 MP2.
//!
//! Merged sections encode vertex UVs at [`GREEDY_UV_STEPS`] (`2048.0`, `2^-11`) per block
//! instead of [`super::UV_STEPS`] (`32768.0`, `2^-15`), allowing `[0, 16]` block-tiled UVs
//! to fit in `u16` while `terrain.wgsl`'s `tile_uv` wraps per-block sprite sampling.

use super::{OPAQUE_LAYER, SectionMesh, TerrainVertex};
use std::sync::OnceLock;

/// Fixed-point UV steps per block used by greedy-merged sections (`2^11`).
/// Exact power of two so `1.0 / GREEDY_UV_STEPS` carries zero mantissa bits in `f32`,
/// preserving `terrain.wgsl`'s `instance_visibility` fade encoding in `origin.w`.
pub const GREEDY_UV_STEPS: f32 = 2048.0;
const GREEDY_STEP_U16: u16 = 2048;
const UV_SHIFT: u32 = 4; // 32768 / 2048 = 16 = 2^4
const ONE_UV_MIN: u16 = 32768 - 16;
const ONE_UV_MAX: u16 = 32768 + 16;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    Off,
    /// Only merge quads whose UV orientation matches identically (preserves random block rotations).
    Exact,
    /// Also merge uniform full-cube faces whose block models had random 90-degree variant rotations.
    Fast,
}

/// Active greedy meshing mode, controlled by `HORIZON_GREEDY_MESH` (`off`/`0`, `exact`, `fast`/`1`).
/// Defaults to `Fast` on `aarch64` embedded targets, `Off` elsewhere unless requested.
pub fn mode() -> Mode {
    static MODE: OnceLock<Mode> = OnceLock::new();
    *MODE.get_or_init(|| {
        match std::env::var("HORIZON_GREEDY_MESH")
            .ok()
            .as_deref()
            .map(str::trim)
        {
            Some("0" | "off" | "false") => Mode::Off,
            Some("exact") => Mode::Exact,
            Some("1" | "fast" | "on" | "true") => Mode::Fast,
            _ if cfg!(target_arch = "aarch64") => Mode::Fast,
            _ => Mode::Off,
        }
    })
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct CellKey {
    layer: u16,
    light: u16,
    color: u32,
    uv_flags: u8,
}

struct EligibleQuad {
    slice_idx: usize,
    u: usize,
    v: usize,
    key: CellKey,
}

#[inline]
fn is_int_in(v: f32, max: i32) -> Option<i32> {
    let r = v.round();
    if (v - r).abs() < 1e-4 {
        let i = r as i32;
        (0..=max).contains(&i).then_some(i)
    } else {
        None
    }
}

#[inline]
fn is_zero_uv(v: u16) -> bool {
    v <= 16
}

#[inline]
fn is_one_uv(v: u16) -> bool {
    (ONE_UV_MIN..=ONE_UV_MAX).contains(&v)
}

#[inline]
fn default_uv_flags(axis: usize, positive: bool) -> u8 {
    // Matches `mesher::standard_uv` for each of the 6 cube faces:
    // (axis, positive) -> (uv0_flip, uv1_flip, uv_swapped)
    // bit 0: uv0_flip, bit 1: uv1_flip, bit 2: uv_swapped
    match (axis, positive) {
        (0, false) => 0b110, // West (-X): u_axis=Y, v_axis=Z -> [z, 1-y] => swapped, uv1_flip
        (0, true) => 0b111,  // East (+X): [1-z, 1-y] => swapped, uv0_flip, uv1_flip
        (1, false) => 0b110, // Down (-Y): u_axis=Z, v_axis=X -> [x, 1-z] => swapped, uv1_flip
        (1, true) => 0b100,  // Up (+Y): [x, z] => swapped
        (2, false) => 0b011, // North (-Z): u_axis=X, v_axis=Y -> [1-x, 1-y] => uv0_flip, uv1_flip
        (2, true) => 0b010,  // South (+Z): [x, 1-y] => uv1_flip
        _ => 0,
    }
}

fn classify_quad(q: &[TerrainVertex; 4], mode: Mode) -> Option<EligibleQuad> {
    let layer = q[0].layer;
    if layer & OPAQUE_LAYER == 0 {
        return None;
    }
    let color = q[0].color;
    let light = q[0].light;
    if q[1..].iter().any(|v| v.layer != layer || v.color != color || v.light != light) {
        return None;
    }

    let p = q.map(|v| v.pos);
    let axis = (0..3).find(|&a| p.iter().all(|c| (c[a] - p[0][a]).abs() < 1e-4))?;
    let plane = is_int_in(p[0][axis], 16)? as usize;
    let (u_axis, v_axis) = ((axis + 1) % 3, (axis + 2) % 3);

    let mut u_vals = [0i32; 4];
    let mut v_vals = [0i32; 4];
    for i in 0..4 {
        u_vals[i] = is_int_in(p[i][u_axis], 16)?;
        v_vals[i] = is_int_in(p[i][v_axis], 16)?;
    }
    let u_min = *u_vals.iter().min()?;
    let u_max = *u_vals.iter().max()?;
    let v_min = *v_vals.iter().min()?;
    let v_max = *v_vals.iter().max()?;
    if u_max - u_min != 1 || v_max - v_min != 1 || u_min >= 16 || v_min >= 16 {
        return None;
    }
    for i in 0..4 {
        if (u_vals[i] != u_min && u_vals[i] != u_max)
            || (v_vals[i] != v_min && v_vals[i] != v_max)
        {
            return None;
        }
    }

    // Winding check (identical to `sides::bucket`).
    let area = |a: usize, b: usize, c: usize| {
        (p[b][u_axis] - p[a][u_axis]) * (p[c][v_axis] - p[a][v_axis])
            - (p[b][v_axis] - p[a][v_axis]) * (p[c][u_axis] - p[a][u_axis])
    };
    let (a0, a1) = (area(0, 1, 2), area(0, 2, 3));
    let positive = if a0 > 0.0 && a1 > 0.0 {
        true
    } else if a0 < 0.0 && a1 < 0.0 {
        false
    } else {
        return None;
    };

    // Verify all 4 UVs are full-sprite corners [0, 1] x [0, 1].
    for v in q {
        if !(is_zero_uv(v.uv[0]) || is_one_uv(v.uv[0]))
            || !(is_zero_uv(v.uv[1]) || is_one_uv(v.uv[1]))
        {
            return None;
        }
    }

    let uv_flags = match mode {
        Mode::Off => return None,
        Mode::Fast => default_uv_flags(axis, positive),
        Mode::Exact => {
            let mut flags = 0u8;
            // Determine whether uv[0] varies with u_axis or v_axis by comparing corners
            // where u_vals[i] == u_min vs u_max and v_vals[i] == v_min vs v_max.
            let mut u0_at_umin = None;
            let mut u0_at_umax = None;
            let mut u0_at_vmin = None;
            let mut u0_at_vmax = None;
            let mut v0_at_umin = None;
            let mut v0_at_umax = None;
            let mut v0_at_vmin = None;
            let mut v0_at_vmax = None;

            for i in 0..4 {
                let u_is_max = u_vals[i] == u_max;
                let v_is_max = v_vals[i] == v_max;
                let uv0_one = is_one_uv(q[i].uv[0]);
                let uv1_one = is_one_uv(q[i].uv[1]);
                if !u_is_max {
                    u0_at_umin = Some(uv0_one);
                    v0_at_umin = Some(uv1_one);
                } else {
                    u0_at_umax = Some(uv0_one);
                    v0_at_umax = Some(uv1_one);
                }
                if !v_is_max {
                    u0_at_vmin = Some(uv0_one);
                    v0_at_vmin = Some(uv1_one);
                } else {
                    u0_at_vmax = Some(uv0_one);
                    v0_at_vmax = Some(uv1_one);
                }
            }
            // Check consistent axis alignment: either uv0 tracks u_axis and uv1 tracks v_axis,
            // or swapped.
            let unswapped = (0..4).all(|i| {
                let u_is_max = u_vals[i] == u_max;
                let v_is_max = v_vals[i] == v_max;
                let expect_u = u_is_max ^ !u0_at_umax.unwrap_or(false);
                let expect_v = v_is_max ^ !v0_at_vmax.unwrap_or(false);
                is_one_uv(q[i].uv[0]) == expect_u && is_one_uv(q[i].uv[1]) == expect_v
            }) && (u0_at_umin != u0_at_umax)
                && (v0_at_vmin != v0_at_vmax);

            if unswapped {
                if u0_at_umin == Some(true) {
                    flags |= 1;
                }
                if v0_at_vmin == Some(true) {
                    flags |= 2;
                }
                flags
            } else {
                let swapped = (0..4).all(|i| {
                    let u_is_max = u_vals[i] == u_max;
                    let v_is_max = v_vals[i] == v_max;
                    let expect_u = v_is_max ^ !u0_at_vmax.unwrap_or(false);
                    let expect_v = u_is_max ^ !v0_at_umax.unwrap_or(false);
                    is_one_uv(q[i].uv[0]) == expect_u && is_one_uv(q[i].uv[1]) == expect_v
                }) && (u0_at_vmin != u0_at_vmax)
                    && (v0_at_umin != v0_at_umax);
                if !swapped {
                    return None;
                }
                flags |= 4;
                if u0_at_vmin == Some(true) {
                    flags |= 1;
                }
                if v0_at_umin == Some(true) {
                    flags |= 2;
                }
                flags
            }
        }
    };

    let slice_idx = axis * 34 + usize::from(positive) * 17 + plane;
    Some(EligibleQuad {
        slice_idx,
        u: u_min as usize,
        v: v_min as usize,
        key: CellKey {
            layer,
            light,
            color,
            uv_flags,
        },
    })
}

#[inline]
fn rescale_uv(v: u16) -> u16 {
    ((u32::from(v) + (1 << (UV_SHIFT - 1))) >> UV_SHIFT).min(u32::from(u16::MAX)) as u16
}

fn emit_greedy_quad(
    out: &mut Vec<TerrainVertex>,
    axis: usize,
    positive: bool,
    plane: usize,
    u0: usize,
    v0: usize,
    w: usize,
    h: usize,
    key: CellKey,
) {
    let (u_axis, v_axis) = ((axis + 1) % 3, (axis + 2) % 3);
    let plane_f = plane as f32;
    let u_lo = u0 as f32;
    let u_hi = (u0 + w) as f32;
    let v_lo = v0 as f32;
    let v_hi = (v0 + h) as f32;

    let uv0_flip = key.uv_flags & 1 != 0;
    let uv1_flip = key.uv_flags & 2 != 0;
    let uv_swapped = key.uv_flags & 4 != 0;

    let make_vertex = |du: usize, dv: usize, u_pos: f32, v_pos: f32| -> TerrainVertex {
        let mut pos = [0.0f32; 3];
        pos[axis] = plane_f;
        pos[u_axis] = u_pos;
        pos[v_axis] = v_pos;

        let (a, a_max, b, b_max) = if uv_swapped {
            (dv, h, du, w)
        } else {
            (du, w, dv, h)
        };
        let u_uv = ((if uv0_flip { a_max - a } else { a }) as u16) * GREEDY_STEP_U16;
        let v_uv = ((if uv1_flip { b_max - b } else { b }) as u16) * GREEDY_STEP_U16;

        TerrainVertex {
            pos,
            uv: [u_uv, v_uv],
            layer: key.layer,
            light: key.light,
            color: key.color,
        }
    };

    if positive {
        out.push(make_vertex(0, 0, u_lo, v_lo));
        out.push(make_vertex(w, 0, u_hi, v_lo));
        out.push(make_vertex(w, h, u_hi, v_hi));
        out.push(make_vertex(0, h, u_lo, v_hi));
    } else {
        out.push(make_vertex(0, 0, u_lo, v_lo));
        out.push(make_vertex(0, h, u_lo, v_hi));
        out.push(make_vertex(w, h, u_hi, v_hi));
        out.push(make_vertex(w, 0, u_hi, v_lo));
    }
}

/// Greedily merges coplanar opaque full-cube faces in `mesh.solid` when `mode != Mode::Off`.
///
/// Only mutates `mesh` (and sets `mesh.greedy_tiled = true`, rescaling all remaining UVs to
/// [`GREEDY_UV_STEPS`]) when at least one pair of quads actually merges.
pub fn merge_section(mesh: &mut SectionMesh, mode: Mode) {
    if mode == Mode::Off || mesh.solid.len() < 8 {
        return;
    }

    let (quads, rest) = mesh.solid.as_chunks::<4>();
    debug_assert!(rest.is_empty(), "solid vertices come in quads");

    // 3 axes * 2 sides * 17 planes = 102 slices.
    let mut slice_counts = [0u16; 102];
    let mut eligible: Vec<Option<EligibleQuad>> = Vec::with_capacity(quads.len());
    for q in quads {
        let e = classify_quad(q, mode);
        if let Some(ref eq) = e {
            slice_counts[eq.slice_idx] += 1;
        }
        eligible.push(e);
    }

    // Quick exit if no slice has at least 2 eligible quads to merge.
    if !slice_counts.iter().any(|&c| c >= 2) {
        return;
    }

    // Partition eligible quads from mergeable slices into per-slice bins.
    let mut slice_quads: [Vec<EligibleQuad>; 102] = std::array::from_fn(|_| Vec::new());
    let mut non_merged: Vec<[TerrainVertex; 4]> = Vec::new();

    for (q, eq) in quads.iter().zip(eligible.into_iter()) {
        match eq {
            Some(eq) if slice_counts[eq.slice_idx] >= 2 => {
                slice_quads[eq.slice_idx].push(eq);
            }
            _ => non_merged.push(*q),
        }
    }

    let mut merged: Vec<TerrainVertex> = Vec::with_capacity(mesh.solid.len() / 2);
    let mut any_merged = false;

    for (slice_idx, list) in slice_quads.iter().enumerate() {
        if list.is_empty() {
            continue;
        }
        let axis = slice_idx / 34;
        let rem = slice_idx % 34;
        let positive = rem >= 17;
        let plane = rem % 17;

        let mut grid = [None::<CellKey>; 256];
        let mut occupied = 0usize;
        for eq in list {
            let slot = &mut grid[eq.v * 16 + eq.u];
            if slot.is_some() {
                // Overlapping face on the exact same cell: keep extra copy untouched.
                let mut quad = Vec::with_capacity(4);
                emit_greedy_quad(&mut quad, axis, positive, plane, eq.u, eq.v, 1, 1, eq.key);
                merged.extend_from_slice(&quad);
            } else {
                *slot = Some(eq.key);
                occupied += 1;
            }
        }

        let before_quads = merged.len() / 4;
        for v0 in 0..16 {
            for u0 in 0..16 {
                let Some(key) = grid[v0 * 16 + u0] else {
                    continue;
                };
                let mut w = 1usize;
                while u0 + w < 16 && grid[v0 * 16 + u0 + w] == Some(key) {
                    w += 1;
                }
                let mut h = 1usize;
                'expand_v: while v0 + h < 16 {
                    let row = (v0 + h) * 16;
                    for du in 0..w {
                        if grid[row + u0 + du] != Some(key) {
                            break 'expand_v;
                        }
                    }
                    h += 1;
                }
                for dv in 0..h {
                    let row = (v0 + dv) * 16;
                    for du in 0..w {
                        grid[row + u0 + du] = None;
                    }
                }
                emit_greedy_quad(&mut merged, axis, positive, plane, u0, v0, w, h, key);
            }
        }
        let after_quads = merged.len() / 4 - before_quads;
        if after_quads < occupied {
            any_merged = true;
        }
    }

    if !any_merged {
        return;
    }

    // Rescale remaining unmerged solid and translucent vertices from UV_STEPS (32768)
    // to GREEDY_UV_STEPS (2048).
    for mut q in non_merged {
        for v in &mut q {
            v.uv[0] = rescale_uv(v.uv[0]);
            v.uv[1] = rescale_uv(v.uv[1]);
        }
        merged.extend_from_slice(&q);
    }
    for v in &mut mesh.translucent {
        v.uv[0] = rescale_uv(v.uv[0]);
        v.uv[1] = rescale_uv(v.uv[1]);
    }

    mesh.solid = merged;
    mesh.solid_tints.clear();
    mesh.greedy_tiled = true;
}

#[cfg(test)]
mod tests {
    use super::*;
    use horizon_assets::model::Direction;

    fn top_face(x: i32, z: i32, layer: u16, color: u32, light: u16) -> [TerrainVertex; 4] {
        let fx = x as f32;
        let fz = z as f32;
        let pts = [
            [fx, 16.0, fz],
            [fx, 16.0, fz + 1.0],
            [fx + 1.0, 16.0, fz + 1.0],
            [fx + 1.0, 16.0, fz],
        ];
        let uvs = [[0, 0], [0, 32768], [32768, 32768], [32768, 0]];
        std::array::from_fn(|i| TerrainVertex {
            pos: pts[i],
            uv: uvs[i],
            layer: layer | OPAQUE_LAYER,
            light,
            color,
        })
    }

    #[test]
    fn merges_flat_16x16_surface_into_single_quad() {
        let mut mesh = SectionMesh::default();
        for z in 0..16 {
            for x in 0..16 {
                mesh.solid
                    .extend_from_slice(&top_face(x, z, 7, 0xFF80_C040, 0x00F0));
            }
        }
        assert_eq!(mesh.solid.len(), 256 * 4);
        merge_section(&mut mesh, Mode::Exact);
        assert!(mesh.greedy_tiled);
        assert_eq!(mesh.solid.len(), 4);
        let max_u = mesh.solid.iter().map(|v| v.uv[0]).max().unwrap();
        let max_v = mesh.solid.iter().map(|v| v.uv[1]).max().unwrap();
        assert_eq!(max_u, 16 * GREEDY_STEP_U16);
        assert_eq!(max_v, 16 * GREEDY_STEP_U16);
        let _ = Direction::Up;
    }

    #[test]
    fn keeps_separate_quads_when_light_differs() {
        let mut mesh = SectionMesh::default();
        mesh.solid
            .extend_from_slice(&top_face(0, 0, 7, 0xFFFF_FFFF, 0x00F0));
        mesh.solid
            .extend_from_slice(&top_face(1, 0, 7, 0xFFFF_FFFF, 0x00E0));
        merge_section(&mut mesh, Mode::Exact);
        assert!(!mesh.greedy_tiled);
        assert_eq!(mesh.solid.len(), 8);
    }
}
