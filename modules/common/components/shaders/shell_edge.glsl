// =============================================================================
// shell_edge.glsl -- the shell's edge: one shadow and one ring, for what the gooey field draws (gooey_field.frag: bars, popups, the reel)
// and for the plates that float outside it (shell_plate.frag). `d` is the signed distance to the surface (> 0 outside).
// =============================================================================
// THE SHADOW's share at d: whole at the surface, 0 at `reach`. `spread` moves where the fall starts (the shape it falls from grown by it,
// px), `softness` (0 .. 1) is how much of the reach it takes: 1 falls over all of it, less holds the ink whole first. (0, 1) is the plain
// fall, to the bit: d - 0 is d and a division by 1 is exact.
float edgeFall(float d, float spread, float reach, float softness) {
    float u = clamp((1.0 - (d - spread) / reach) / max(softness, 0.001), 0.0, 1.0);
    return u * u * (3.0 - 2.0 * u);
}
// THE ONE-PIXEL RAMP of an outline at d = 0 (the surface's own; the ring's outer edge with d - its width): `g` is d's change per device
// pixel, `px` a device pixel in d's units.
float edgeRamp(float d, float g, float px) {
    return clamp(0.5 - d / max(g, 0.25 * px), 0.0, 1.0);
}
