// =============================================================================
// curtain_reveal.glsl -- THE LINE of the live curtain (modules/shell/ThemeWipe.qml): one function of a pixel and `progress`, included by
// every shader that draws a part of the old world (curtain_under: the desktop's still; curtain_over: the old shell; curtain_ghost: an
// island's old copy). The three are drawn in ONE window, in one frame, from one `progress`, so what the desktop does at a pixel the shell does
// at that pixel: there is no second clock and no second copy of the geometry to fall out of step.
//
// The numbers are the stand-alone curtain's (curtain_radial / _peel / _louvres.frag), which an output under a fullscreen window still
// uses. There the picture is opaque; here it is premultiplied, so "towards white" is towards white times its alpha.
//
//   float curtainShade(vec2 px, inout vec4 c, out float sh)
//       px   the pixel, in the window's item px
//       c    premultiplied, shaded in place (the rim, the lip, a turning slat)
//       sh   the sheet's shadow on the revealed side, 0..1 (black over whatever is there; only the topmost layer draws it)
//       returns the share of the sheet that still covers this pixel
//
// Progress 0 leaves every pixel untouched and 1 leaves none, whatever the seed (each style's front starts and ends outside the screen).
// Declared by the includer, in its uniform block: vec2 size, vec2 origin, float progress, float soft, float seed, float style
// (0 radial, 1 peel, 2 louvres, 3 herringbone, 4 hexes, 5 argyle, 6 chevron, 7 truchet). The stand-alone curtain's thin shells
// (curtain_<style>.frag) declare `const float style = N.0;` and include this file, so there is ONE copy of every style's numbers.
//
// THE TILED STYLES (louvres, and 3..7 the same way): a tiling x a delay field x a per-cell close. A cell's own progress is
//     lp = clamp((progress - D * delay) / (1 - D), 0, 1),   D = 0.5,
// delay being the cell centre's distance from `origin` over the furthest the style's metric reaches on this screen (0..1). lp <= 0 returns
// the picture untouched (coverage 1.0, no shading: the seam rule); lp = 1 draws nothing (coverage exactly 0). ThemeWipe's localFade
// (modules/shell/CurtainFade.js) inverts it: a rect whose cells' delays lie in [dmin, dmax] is covered for progress < D * dmin and gone for
// progress > D * dmax + (1 - D). Every metric below is monotone in (|dx|, |dy|), so the rect's extremes are its nearest and furthest corners.
//   3 herringbone  planks 2:1 at +-45 degrees, euclid; a plank folds flat onto its long edge
//   4 hexes        flat-top honeycomb, hex-ring distance; a cell shrinks to its centre with a turn of up to 30 degrees
//   5 argyle       diamonds, L1 distance (diagonal waves); a diamond collapses to its centre
//   6 chevron      V stripes (louvres in a zig-zag-warped coordinate), euclid; each arm folds across its band like a louvre slat
//   7 truchet      quarter-circle tiles, orientation by `seed`, euclid; the picture recedes onto the arcs and thins to ribbons
// A shape's edge is one pixel of antialiasing, grown by one pixel (so the first frame of a cell's turn is the picture, not a seam of 0.5s).
// =============================================================================
float curtainHash(vec2 p) {
    return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}
float curtainNoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(curtainHash(i), curtainHash(i + vec2(1.0, 0.0)), f.x), mix(curtainHash(i + vec2(0.0, 1.0)), curtainHash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float curtainRadial(vec2 px, inout vec4 c, out float sh) {
    float reach = length(max(origin, size - origin)) + 1.0;
    float shadowW = 36.0;
    float rimW = 5.0;
    float wob = (curtainNoise(px / 260.0 + vec2(seed * 11.0, 3.0)) - 0.5) * 0.10 * reach;
    float d = length(px - origin) + wob;
    float front = mix(-(soft + rimW + 0.06 * reach), reach + 0.06 * reach + shadowW + soft, progress);
    float a = smoothstep(front - soft * 0.5, front + soft * 0.5, d);
    float rim = (1.0 - smoothstep(0.0, rimW, d - front - soft * 0.5)) * a;
    c.rgb = mix(c.rgb, vec3(c.a), 0.16 * rim);
    float behind = front - soft * 0.5 - d;
    sh = 0.22 * (1.0 - smoothstep(0.0, shadowW, behind)) * step(0.0, behind);
    return a;
}

float curtainPeel(vec2 px, inout vec4 c, out float sh) {
    vec2 toward = size * 0.5 - origin;
    vec2 dir = length(toward) < 8.0 ? normalize(vec2(1.0, 0.35)) : normalize(toward);
    float lip = 64.0;
    float shadowW = 40.0;
    float s0 = min(min(dot(vec2(0.0, 0.0), dir), dot(vec2(size.x, 0.0), dir)), min(dot(vec2(0.0, size.y), dir), dot(size, dir)));
    float s1 = max(max(dot(vec2(0.0, 0.0), dir), dot(vec2(size.x, 0.0), dir)), max(dot(vec2(0.0, size.y), dir), dot(size, dir)));
    float front = mix(s0 - lip, s1 + shadowW, progress);
    float ahead = dot(px, dir) - front;
    float a = smoothstep(0.0, max(soft * 0.25, 1.0), ahead);
    float k = clamp(ahead / lip, 0.0, 1.0);
    float curl = (1.0 - k) * (1.0 - k);
    c.rgb = mix(c.rgb * (1.0 - 0.10 * smoothstep(0.0, 0.3, k) * (1.0 - k)), vec3(c.a), 0.20 * curl * a);
    float back = clamp(-ahead / shadowW, 0.0, 1.0);
    sh = 0.30 * (1.0 - back) * (1.0 - back) * (1.0 - a) * step(-shadowW, ahead);
    return a;
}

float curtainLouvres(vec2 px, inout vec4 c, out float sh) {
    sh = 0.0;
    float cells = floor(size.x / 64.0 + 0.5);
    float w = size.x / max(cells, 1.0);
    float i = floor(px.x / w);
    float centre = (i + 0.5) * w;
    float delay = clamp(abs(centre - origin.x) / max(max(origin.x, size.x - origin.x), 1.0), 0.0, 1.0);
    float lp = clamp((progress - 0.5 * delay) / 0.5, 0.0, 1.0);
    if (lp <= 0.0)
        return 1.0;
    float turn = lp * 1.57079632;
    float hw = 0.5 * w * cos(turn);
    float dist = abs(px.x - centre);
    float a = clamp(hw - dist + 0.5, 0.0, 1.0) * smoothstep(0.0, 1.0, hw);
    float side = clamp((px.x - centre) / max(hw, 1.0), -1.0, 1.0);
    c.rgb *= 1.0 - 0.30 * sin(turn) * (0.5 + 0.5 * side);
    c.rgb = mix(c.rgb, vec3(c.a), 0.10 * sin(turn) * smoothstep(hw - 3.0, hw, dist));
    return a;
}

// ---- the tiled styles' shared parts ----------------------------------------------------------------------------------------
float curtainLp(float delay) {
    return clamp((progress - 0.5 * clamp(delay, 0.0, 1.0)) / 0.5, 0.0, 1.0);
}
// coverage of a shape whose half extent is hw, at distance dist from its middle (both px); 0 exactly when hw is 0
float curtainEdge(float hw, float dist) {
    return clamp(hw - dist + 1.0, 0.0, 1.0) * smoothstep(0.0, 1.0, hw);
}

float curtainHerringbone(vec2 px, inout vec4 c, out float sh) {
    sh = 0.0;
    float W = 34.0;
    float k = 0.70710678;
    // (shifted off the lattice: a pixel centre on x == y would sit exactly on a plank edge and float noise would pick the plank)
    vec2 st = vec2(px.x + px.y, px.x - px.y) * (k / W) + vec2(0.013, 0.021);
    float i = floor(st.x);
    float j = floor(st.y);
    float e = mod(i - j, 4.0);
    bool horiz = e < 1.5;
    vec2 anchor = vec2(i, j);
    if (e > 0.5 && e < 1.5)
        anchor.x = i - 1.0;
    else if (e > 1.5 && e < 2.5)
        anchor.y = j - 1.0;
    vec2 cen = anchor + (horiz ? vec2(1.0, 0.5) : vec2(0.5, 1.0));
    vec2 l = st - cen;
    float across = (horiz ? l.y : l.x) * W;
    vec2 cs = (cen - vec2(0.013, 0.021)) * (W / (2.0 * k));
    vec2 cp = vec2(cs.x + cs.y, cs.x - cs.y);
    float reach = length(max(origin, size - origin)) + 1.0;
    float lp = curtainLp(length(cp - origin) / reach);
    if (lp <= 0.0)
        return 1.0;
    float turn = lp * 1.57079632;
    float hw = 0.5 * W * cos(turn);
    float dist = abs(across);
    float a = curtainEdge(hw, dist);
    float side = clamp(across / max(hw, 1.0), -1.0, 1.0);
    c.rgb *= 1.0 - 0.30 * sin(turn) * (0.5 + 0.5 * side);
    c.rgb = mix(c.rgb, vec3(c.a), 0.10 * sin(turn) * smoothstep(hw - 3.0, hw, dist));
    return a;
}

float curtainHexN(vec2 d) {
    d = abs(d);
    return max(d.y, 0.8660254 * d.x + 0.5 * d.y);
}

float curtainHexes(vec2 px, inout vec4 c, out float sh) {
    sh = 0.0;
    float cols = floor(size.x / 55.4256 + 0.5);
    float a = size.x / max(cols, 1.0) / 1.7320508;
    vec2 q = vec2(px.y, px.x) / (2.0 * a);
    vec2 r = vec2(1.0, 1.7320508);
    vec2 h = 0.5 * r;
    vec2 qa = mod(q, r) - h;
    vec2 qb = mod(q - h, r) - h;
    vec2 gv = dot(qa, qa) < dot(qb, qb) ? qa : qb;
    vec2 d = vec2(gv.y, gv.x) * (2.0 * a);
    vec2 cen = px - d;
    vec2 m = max(origin, size - origin);
    float lp = curtainLp(curtainHexN(cen - origin) / max(curtainHexN(m), 1.0));
    if (lp <= 0.0)
        return 1.0;
    float turn = lp * 1.57079632;
    float phi = lp * 0.5235988 * (curtainHash(floor(cen / (0.25 * a) + 0.5)) > 0.5 ? 1.0 : -1.0);
    float cs = cos(phi);
    float sn = sin(phi);
    vec2 dr = vec2(cs * d.x + sn * d.y, -sn * d.x + cs * d.y);
    float hw = a * (1.0 - lp);
    float dist = curtainHexN(dr);
    float cov = curtainEdge(hw, dist);
    float side = clamp(dot(dr, vec2(0.7071, 0.7071)) / max(hw, 1.0), -1.0, 1.0);
    c.rgb *= 1.0 - 0.28 * sin(turn) * (0.5 + 0.5 * side);
    c.rgb = mix(c.rgb, vec3(c.a), 0.14 * sin(turn) * smoothstep(hw - 3.0, hw, dist));
    return cov;
}

float curtainArgyle(vec2 px, inout vec4 c, out float sh) {
    sh = 0.0;
    float cols = floor(size.x / 45.2548 + 0.5);
    float hd = size.x / max(cols, 1.0);
    vec2 uv = px / hd;
    vec2 st = vec2(uv.x + uv.y, uv.x - uv.y) * 0.5;
    vec2 id = floor(st + 0.5);
    vec2 f = st - id;
    vec2 cen = vec2(id.x + id.y, id.x - id.y) * hd;
    vec2 m = max(origin, size - origin);
    float lp = curtainLp((abs(cen.x - origin.x) + abs(cen.y - origin.y)) / max(m.x + m.y, 1.0));
    if (lp <= 0.0)
        return 1.0;
    float turn = lp * 1.57079632;
    float side = hd * 1.41421356;
    float hw = 0.5 * side * (1.0 - lp);
    float mm = max(abs(f.x), abs(f.y));
    float dist = mm * side;
    float cov = curtainEdge(hw, dist);
    float lean = clamp((f.x - f.y) * side / max(hw, 1.0), -1.0, 1.0);
    c.rgb *= 1.0 - 0.30 * sin(turn) * (0.5 + 0.5 * lean);
    c.rgb = mix(c.rgb, vec3(c.a), 0.12 * sin(turn) * smoothstep(hw - 3.0, hw, dist));
    return cov;
}

// CHEVRON: louvres in a zig-zag-warped coordinate. v = y + amp * tri(x / lam) (tri a triangle wave in [-1, 1], amp = lam / 4: arms at 45 degrees), the
// bands are floor(v / bandH) -- full V stripes that tile the screen -- and a CELL is one arm of one band. It closes like a louvre slat across its own
// thickness: half-thickness 0.5 bandH cos(turn) in v, measured in px by dividing by |grad v| = sqrt(1 + slope^2) (constant, no derivatives).
float curtainChevron(vec2 px, inout vec4 c, out float sh) {
    sh = 0.0;
    float lam = size.x / max(floor(size.x / 128.0 + 0.5), 1.0);
    float bandH = size.y / max(floor(size.y / 56.0 + 0.5), 1.0);
    float amp = 0.25 * lam;
    float g = 1.41421356;
    // (shifted off the lattice: a pixel on a band's edge would let float noise pick the band, and the band is a whole other cell)
    float u = (px.x + 0.071) / lam;
    float v = px.y + 0.213 + amp * (abs(fract(u) * 2.0 - 1.0) * 2.0 - 1.0);
    float k = floor(v / bandH);
    float dv = v - (k + 0.5) * bandH;
    float jx = floor(u * 2.0);
    float xc = (jx + 0.5) * 0.5 * lam;
    float yc = (k + 0.5) * bandH - amp * (abs(fract(xc / lam) * 2.0 - 1.0) * 2.0 - 1.0);
    vec2 cen = vec2(xc, yc);
    float lp = curtainLp(length(cen - origin) / (length(max(origin, size - origin)) + 1.0));
    if (lp <= 0.0)
        return 1.0;
    float turn = lp * 1.57079632;
    float hw = 0.5 * bandH * cos(turn) / g;
    float dist = abs(dv) / g;
    float cov = curtainEdge(hw, dist);
    float dir = mod(jx, 2.0) < 0.5 ? 1.0 : -1.0;
    float side = clamp(dv / (0.5 * bandH), -1.0, 1.0) * dir;
    c.rgb *= 1.0 - 0.30 * sin(turn) * (0.5 + 0.5 * side);
    c.rgb = mix(c.rgb, vec3(c.a), 0.12 * sin(turn) * smoothstep(hw - 3.0, hw, dist));
    return cov;
}

// TRUCHET: square tiles, each with two quarter circles of radius half a tile about two opposite corners (which pair: a hash of the tile). The old
// picture is what lies within W = 0.5 (1 - lp) tiles of the nearer arc, so it recedes from the far corners onto the arcs and ends as ribbons that thin
// to nothing.
float curtainTruchet(vec2 px, inout vec4 c, out float sh) {
    sh = 0.0;
    float T = size.x / max(floor(size.x / 72.0 + 0.5), 1.0);
    vec2 p = px / T;
    vec2 id = floor(p);
    vec2 l = p - id;
    vec2 cen = (id + 0.5) * T;
    float lp = curtainLp(length(cen - origin) / (length(max(origin, size - origin)) + 1.0));
    if (lp <= 0.0)
        return 1.0;
    bool flip = curtainHash(id + vec2(seed * 13.7 + 0.31, seed * 5.3 + 0.17)) > 0.5;
    vec2 c1 = flip ? vec2(1.0, 0.0) : vec2(0.0, 0.0);
    vec2 c2 = flip ? vec2(0.0, 1.0) : vec2(1.0, 1.0);
    float s1 = length(l - c1) - 0.5;
    float s2 = length(l - c2) - 0.5;
    bool first = abs(s1) <= abs(s2);
    float so = first ? s1 : s2;
    float d = abs(so);
    float W = 0.5 * (1.0 - lp);
    float turn = lp * 1.57079632;
    float cov = clamp((W - d) * T + 1.0, 0.0, 1.0) * smoothstep(0.0, 1.0, W * T);
    float side = clamp(so / max(W, 0.001), -1.0, 1.0);
    c.rgb *= 1.0 - 0.30 * sin(turn) * (0.5 + 0.5 * side);
    c.rgb = mix(c.rgb, vec3(c.a), 0.14 * sin(turn) * smoothstep(W - 3.0 / T, W, d));
    return lp >= 1.0 ? 0.0 : cov;
}

// One style's pack (the includers' QSB-VARIANT lines define CURTAIN_ONLY_<STYLE>): only that function is reachable, so only it is compiled.
#if defined(CURTAIN_ONLY_RADIAL)
#define CURTAIN_PICK curtainRadial
#endif
#if defined(CURTAIN_ONLY_PEEL)
#define CURTAIN_PICK curtainPeel
#endif
#if defined(CURTAIN_ONLY_LOUVRES)
#define CURTAIN_PICK curtainLouvres
#endif
#if defined(CURTAIN_ONLY_HERRINGBONE)
#define CURTAIN_PICK curtainHerringbone
#endif
#if defined(CURTAIN_ONLY_HEXES)
#define CURTAIN_PICK curtainHexes
#endif
#if defined(CURTAIN_ONLY_ARGYLE)
#define CURTAIN_PICK curtainArgyle
#endif
#if defined(CURTAIN_ONLY_CHEVRON)
#define CURTAIN_PICK curtainChevron
#endif
#if defined(CURTAIN_ONLY_TRUCHET)
#define CURTAIN_PICK curtainTruchet
#endif
#ifdef CURTAIN_PICK
float curtainShade(vec2 px, inout vec4 c, out float sh) {
    return CURTAIN_PICK(px, c, sh);
}
#else
float curtainShade(vec2 px, inout vec4 c, out float sh) {
    if (style < 0.5)
        return curtainRadial(px, c, sh);
    if (style < 1.5)
        return curtainPeel(px, c, sh);
    if (style < 2.5)
        return curtainLouvres(px, c, sh);
    if (style < 3.5)
        return curtainHerringbone(px, c, sh);
    if (style < 4.5)
        return curtainHexes(px, c, sh);
    if (style < 5.5)
        return curtainArgyle(px, c, sh);
    if (style < 6.5)
        return curtainChevron(px, c, sh);
    return curtainTruchet(px, c, sh);
}
#endif
