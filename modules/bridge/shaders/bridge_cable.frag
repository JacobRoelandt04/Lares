#version 440

// =============================================================================
// bridge_cable.frag -- a sleek brandless 90-degree right-angle braided USB-C
// cable (UGREEN L-connector design) traced per pixel from one quad
// (CableStub.qml), sharing the phone body's lamps, room reflections and
// cast-shadow geometry (bridge_body.frag).
//
// Drawn in cable-local millimetres (origin at the phone's USB-C port centre:
// x = 0 at the port, -x leftward along the bottom edge of the phone -- which
// becomes downward with gravity in landscape quarter 1; y = 0 flush against
// the phone's underside, +y away from the phone; z = 0 centred in the phone's
// thickness, +z toward the viewer). Every lighting direction and the cast
// shadow rotate by the phone's quarter roll (poseA.w, poseB.x).
//
// ANATOMY (1:1 scale with the phone, fitting cleanly inside the symmetric
// 30 px margin with zero popup height change):
//   y in [-6.5, 0.2] mm   stainless USB-C plug tongue (fully hidden inside port
//                         at rest; slides out downward on `seat < 1` with its
//                         stamped retention dimples)
//   x in [-4.50, +5.20],  sculpted velvety matte-black L-elbow flush against
//     y in [-0.55, 4.55]  the phone's underside and flush with the cylinder's
//                         front curve (no metallic rim peeking on the right)
//   x in [-14.2, +5.20]   brandless bead-blasted satin titanium-silver anodized
//                         aluminum cylinder (5.40 mm dia, y_axis = 3.90 mm)
//                         cradling the lower elbow cleanly below the black head
//   x in [-22.35, -14.05] smooth uninterrupted tapered matte-black silicone
//                         cableguard (4.56 mm -> 3.96 mm dia, zero grooves)
//   x < -22.15 mm         3.68 mm matte woven-fabric braided cord (2-over-2
//                         cylindrical twill with soft cloth sheen, fading out
//                         cleanly well clear of the popup container's border)
//
// GLSL 120 runs this too (offscreen context): no bit ops, no integer %, no
// textureLod, no constant arrays.
// =============================================================================

// QSB-NO-100ES: paired with bridge_cable.vert, so OpenGL ES links at 300 es.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

// The uniform block, IDENTICAL to bridge_cable.vert (tools/dev/shader_ubo_match.py).
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 view;      // quad width, height (stage px), device px per stage px, camera distance (stage px)
    vec4 geom;      // port origin x, y (stage px in quad), px per mm, phone half thickness (stage px)
    vec4 poseA;     // seat (0..1), hover (0..1), phone halfH (stage px: camera pitch), rollCos
    vec4 poseB;     // rollSin, zoom, spare, spare
    vec4 lightA;    // key light dir (world xyz), strength
    vec4 lightB;    // fill light dir (world xyz), strength
    vec4 stripA;    // strip light center (world xyz, pointer-slid), strength
    vec4 stripB;    // strip axis (world xyz), half length
    vec4 skyC;      // room sky rgb, room strength
    vec4 groundC;   // room ground rgb, horizon softness
    vec4 shadowA;   // cast shadow rgb, strength
    vec4 shadowB;   // shadowOffsetX, shadowOffsetY, shadowSoftness, shadowHeight (stage px)
    vec4 tune;      // strip sharpness, frame mirror, side strength, spare
};

const float PI = 3.14159265;
const float Y_AXIS = 3.90;       // barrel centreline below the phone's underside (mm): 1.20 mm clear L-step under the rim
const float R_BARREL = 2.70;     // 5.40 mm diameter anodized aluminum barrel (spans y = 1.20 .. 6.60 mm inside 8.1 mm margin)
const float R_CORD = 1.84;       // 3.68 mm diameter glossy braided nylon cord

// ---- lighting (matches bridge_body.frag) -------------------------------------------------------------------------

vec3 toWorld(vec3 v) {
    float cr = poseA.w;
    float sr = poseB.x;
    return vec3(v.x * cr - v.y * sr, v.x * sr + v.y * cr, v.z);
}

float sideLight(vec3 r, float blur) {
    float wide = clamp(blur * 2.5, 0.0, 1.0);
    float toSide = dot(normalize(vec2(abs(r.x), r.z) + 1.0e-5), vec2(0.5299, 0.8480));
    return pow(max(toSide, 0.0), mix(420.0, 8.0, wide)) * (1.0 - smoothstep(0.45, 0.85, abs(r.y))) * tune.z * mix(1.0, 0.10, wide);
}

vec3 room(vec3 r, float blur) {
    float up = -r.y;
    float soft = max(groundC.a, 0.02) + blur;
    vec3 c = mix(groundC.rgb, skyC.rgb, smoothstep(-soft, soft, up + 0.15 * r.z)) * skyC.a;
    float keen = 1.0 - clamp(blur * 2.2, 0.0, 1.0);
    c *= 1.0 - 0.56 * smoothstep(0.76, 1.0, dot(r, vec3(0.10, 0.34, 0.935))) * keen;
    vec3 mid = normalize(stripA.xyz);
    vec3 axis = normalize(stripB.xyz);
    vec3 nearest = normalize(mid + axis * clamp(dot(r, axis), -stripB.w, stripB.w));
    float sharp = mix(tune.x, 6.0, clamp(blur * 2.5, 0.0, 1.0));
    c += vec3(pow(max(dot(r, nearest), 0.0), sharp)) * stripA.w * (1.0 - 0.55 * clamp(blur * 2.0, 0.0, 1.0));
    c += vec3(pow(max(dot(r, normalize(lightA.xyz)), 0.0), 5.0)) * lightA.w * mix(0.16, 0.40, keen);
    c += vec3(sideLight(r, blur));
    return c;
}

float ggx(float nh, float a) {
    float a2 = a * a;
    float d = nh * nh * (a2 - 1.0) + 1.0;
    return a2 / (PI * d * d);
}

float lamps(vec3 n, vec3 v, float a) {
    vec3 l0 = normalize(lightA.xyz);
    vec3 l1 = normalize(lightB.xyz);
    float s0 = ggx(max(dot(n, normalize(l0 + v)), 0.0), a) * max(dot(n, l0), 0.0) * lightA.w;
    float s1 = ggx(max(dot(n, normalize(l1 + v)), 0.0), a) * max(dot(n, l1), 0.0) * lightB.w;
    return (s0 + s1) * 0.25;
}

float lambert(vec3 n) {
    return max(dot(n, normalize(lightA.xyz)), 0.0) * lightA.w + max(dot(n, normalize(lightB.xyz)), 0.0) * lightB.w;
}

float fresnel(float nv, float f0) {
    return f0 + (1.0 - f0) * pow(1.0 - clamp(nv, 0.0, 1.0), 5.0);
}

vec3 knee(vec3 c) {
    vec3 x = max(c, 0.0);
    return mix(x, 1.0 - 0.34 * exp(-(x - 0.66) / 0.34), step(0.66, x));
}

// Satin / bead-blasted anodized aluminum in open air.
vec3 shadeMetal(vec3 tint, float rough, float m, vec3 n, vec3 v, vec3 r) {
    float nv = max(dot(n, v), 0.0);
    float f = fresnel(nv, 0.0);
    vec3 f0 = mix(vec3(0.045), tint, m);
    float rEff = max(rough, mix(0.28, rough, smoothstep(0.08, 0.42, nv)));
    vec3 env = room(r, rEff) * mix(f0, vec3(1.0), f * 0.56);
    float diffGain = mix(0.50, 0.26, m);
    float ambGain = mix(0.36, 0.25, m);
    return env * mix(0.45, tune.y + 0.14, m)
         + tint * (ambGain + diffGain * lambert(n))
         + mix(vec3(1.0), tint, 0.40 * m) * lamps(n, v, max(rEff, 0.07)) * mix(1.05, 1.70, m);
}

// Velvety matte-black polycarbonate / silicone dielectric.
vec3 shadeDielectric(vec3 base, float rough, float f0v, float sheen, vec3 n, vec3 v, vec3 r) {
    float nv = max(dot(n, v), 0.0);
    float f = fresnel(nv, f0v);
    float rim = pow(1.0 - nv, 2.5) * sheen;
    vec3 env = room(r, rough) * f;
    float spec = lamps(n, v, max(rough, 0.09));
    vec3 diff = base * (0.42 + 0.58 * lambert(n));
    return diff + env * 0.72 + vec3(spec * (0.55 + 2.4 * f0v)) + (base * 0.7 + vec3(0.18)) * rim * (0.35 + 0.65 * lambert(n));
}

// Woven textile / braided fabric (soft wrap-diffuse + Charlie-like grazing cloth sheen, no plastic specular hotspots).
vec3 shadeFabric(vec3 base, vec3 n, vec3 v, vec3 r, vec3 strandDir) {
    vec3 l0 = normalize(lightA.xyz);
    vec3 l1 = normalize(lightB.xyz);
    // Soft wrap diffuse: textile yarns scatter light gently past the geometric terminator
    float wrap0 = clamp((dot(n, l0) + 0.36) / 1.36, 0.0, 1.0) * lightA.w;
    float wrap1 = clamp((dot(n, l1) + 0.36) / 1.36, 0.0, 1.0) * lightB.w;
    float diffTerm = wrap0 + wrap1;

    float nv = clamp(dot(n, v), 0.0, 1.0);
    // Broad velvety micro-fiber grazing sheen (concentrated near grazing edges, never sharp dots on bumps)
    float graze = pow(1.0 - nv, 2.15);
    // Subtle soft anisotropic textile sheen perpendicular to the yarn bundle axis
    vec3 h0 = normalize(l0 + v);
    float ht = dot(h0, strandDir);
    float sinTH = sqrt(max(0.0, 1.0 - ht * ht));
    float fiberSheen = pow(sinTH, 4.5) * clamp(dot(n, l0) + 0.25, 0.0, 1.0) * lightA.w * 0.115;

    // Heavily blurred room bounce (matte cloth absorbs crisp reflections)
    vec3 env = room(r, 0.90) * 0.085 * (0.35 + 0.65 * graze);
    vec3 sheenCol = mix(base * 1.50, vec3(0.34, 0.36, 0.40), 0.34);

    return base * (0.44 + 0.56 * diffTerm)
         + env
         + sheenCol * (graze * 0.32 * (0.40 + 0.60 * diffTerm) + fiberSheen);
}

// ---- 3D 90-degree UGREEN cable SDF (millimetres) -----------------------------------------------------------------

float sdRound2(vec2 p, vec2 b, float r) {
    float rr = min(r, min(b.x, b.y));
    vec2 q = abs(p) - b + rr;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rr;
}

float smin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

float sdExtrudeY(vec3 q, float y0, float y1, float hw, float hz, float cr, float edgeR) {
    float d2 = sdRound2(q.xz, vec2(hw, hz), cr);
    float ym = 0.5 * (y0 + y1);
    float yh = 0.5 * (y1 - y0);
    vec2 w = vec2(d2, abs(q.y - ym) - yh) + edgeR;
    return length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - edgeR;
}

// Horizontal cylinder along X centred at (y = Y_AXIS, z = 0) from x0 to x1 (x0 < x1).
float sdCylX(vec3 q, float x0, float x1, float rad, float edgeR) {
    float dr = length(vec2(q.y - Y_AXIS, q.z)) - rad;
    float xm = 0.5 * (x0 + x1);
    float xh = 0.5 * (x1 - x0);
    vec2 w = vec2(dr, abs(q.x - xm) - xh) + edgeR;
    return length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - edgeR;
}

// Signed distance (< 0 inside) to the matte-black sculpted L-insert region on the elbow head.
// Extends completely across the upper right end (zero metallic rim peeking beside the black plastic),
// bounded on the left at x = -4.50 and bottom at y = 4.55 with a smooth 2.45 mm lower-left fillet
// meeting the titanium-silver aluminum cylinder beneath and to the left.
float blackInsertSd(vec2 xy) {
    float dxL = -4.50 - xy.x;
    float dyB = xy.y - 4.55;
    float r = 2.45;
    vec2 c = vec2(dxL + r, dyB + r);
    return length(max(c, 0.0)) + min(max(c.x, c.y), 0.0) - r;
}

// Monolithic 90-degree head: horizontal 5.40 mm aluminum cylinder joined seamlessly to the flush
// matte-black upper elbow collar. The upper collar's half-Z (1.88 mm, hugging the 2.50 mm USB-C plug)
// sits strictly inside the cylinder's 2.70 mm radius across the entire front face (y >= 1.96 mm), so
// the surface stays 100% pure smooth cylinder across the curved black-to-silver seam (zero pinch or
// bulbous crease catching harsh light on the left bend) and rises tangentially to the phone above y = 1.96 mm.
float sdElbowHead(vec3 q) {
    // Horizontal anodized aluminum barrel (-14.20 .. +5.20 mm), chamfered ends
    float dCyl = sdCylX(q, -14.20, 5.20, R_BARREL, 0.30);

    // Slim flush upper collar rising to the phone's underside (x in [-4.45, +5.20], y in [-0.55, 3.90],
    // half-Z = 1.88 mm, right wall flush at +5.20 matching dCyl, gentle 0.55 mm vertical corner radius).
    vec2 neckXZ = vec2(q.x - 0.375, q.z);
    float dNeckXZ = sdRound2(neckXZ, vec2(4.825, 1.88), 0.55);
    float ym = 0.5 * (-0.55 + Y_AXIS);
    float yh = 0.5 * (Y_AXIS - (-0.55));
    vec2 wn = vec2(dNeckXZ, abs(q.y - ym) - yh) + 0.24;
    float dNeck = length(max(wn, 0.0)) + min(max(wn.x, wn.y), 0.0) - 0.24;

    float d = smin(dCyl, dNeck, 0.36);

    // razor-subtle 0.04 mm parting micro-groove where the matte-black insert meets the aluminum sleeve
    float bs = blackInsertSd(q.xy);
    float seam = exp(-pow(bs / 0.10, 2.0)) * step(-5.2, q.x) * step(1.25, q.y);
    d += 0.04 * seam;
    return d;
}

// Smooth uninterrupted matte-black silicone cableguard radius along X (-14.05 .. -22.35 mm).
float guardRadius(float vx) {
    float t = clamp((-14.05 - vx) / 8.30, 0.0, 1.0);
    // clean modern slight concave-to-straight taper matching the UGREEN reference photo
    float e = mix(t, pow(t, 0.84), 0.45);
    return mix(2.28, 1.98, e);
}

float sdGuard(vec3 q) {
    float rad = guardRadius(q.x);
    float dr = (length(vec2(q.y - Y_AXIS, q.z)) - rad) * 0.96;
    float xm = 0.5 * (-22.35 + (-14.05));
    float xh = 0.5 * (-14.05 - (-22.35));
    vec2 w = vec2(dr, abs(q.x - xm) - xh) + 0.15;
    return length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - 0.15;
}

// High-density horizontal braided nylon cord (3.68 mm diameter) running leftward from x = -22.15 mm.
float sdCord(vec3 q) {
    float dy = q.y - Y_AXIS;
    float phi = atan(dy, max(abs(q.z), 1.0e-4)) * (q.z >= 0.0 ? 1.0 : -1.0);
    float s = R_CORD * clamp(phi, -0.5 * PI, 0.5 * PI);
    float ax = -q.x;
    float pitch = 1.06;
    float bump = 0.028 * cos((ax * 0.94 + s * 1.06) / pitch * 2.0 * PI) * cos((ax * 0.94 - s * 1.06) / pitch * 2.0 * PI);
    float dr = length(vec2(dy, q.z)) - (R_CORD + bump);
    float dRight = q.x - (-22.15);
    return max(dr, dRight);
}

// Part ids: 1 stainless USB-C plug tongue (visible on unplug), 2 elbow+aluminum head, 5 smooth silicone guard, 6 braided cord
vec2 mapCable(vec3 q) {
    // 1. Stainless USB-C plug tongue seated completely inside the phone at rest (y <= 0.2 mm)
    float dPlug = sdExtrudeY(q, -6.5, 0.20, 4.125, 1.25, 1.25, 0.14);
    float best = dPlug;
    float part = 1.0;

    // 2. Two-piece 90-degree head (matte black L-insert + bead-blasted silver-grey aluminum barrel)
    float dHead = sdElbowHead(q);
    if (dHead < best) {
        best = dHead;
        part = 2.0;
    }

    // 5. Smooth tapered matte-black silicone cableguard
    float dG = sdGuard(q);
    if (dG < best) {
        best = dG;
        part = 5.0;
    }

    // 6. Braided nylon cord running leftward
    float dC = sdCord(q);
    if (dC < best) {
        best = dC;
        part = 6.0;
    }

    return vec2(best, part);
}

vec3 calcNormal(vec3 q, float h) {
    vec2 k = vec2(1.0, -1.0);
    return normalize(k.xyy * mapCable(q + k.xyy * h).x + k.yyx * mapCable(q + k.yyx * h).x
                   + k.yxy * mapCable(q + k.yxy * h).x + k.xxx * mapCable(q + k.xxx * h).x);
}

// ---- high-density braided nylon 2-over-2 twill weave (along horizontal X axis) -----------------------------------

vec4 braidEval(float s, float ax, float pxMm) {
    float pitch = 1.06;
    float u = (ax * 0.94 + s * 1.06) / pitch;
    float v = (ax * 0.94 - s * 1.06) / pitch;
    float iu = floor(u);
    float iv = floor(v);
    float fu = fract(u) - 0.5;
    float fv = fract(v) - 0.5;

    float hu = 0.5 + 0.5 * sin((v - iu + 0.5) * 0.5 * PI);
    float hv = 0.5 - 0.5 * sin((u - iv + 0.5) * 0.5 * PI);

    float archU = pow(max(cos(fu * PI), 0.0), 0.62);
    float archV = pow(max(cos(fv * PI), 0.0), 0.62);

    float zU = archU * (0.24 + 0.76 * hu);
    float zV = archV * (0.24 + 0.76 * hv);

    float pickU = smoothstep(-0.07, 0.07, zU - zV);
    float hTop = max(zU, zV);

    // sleek glossy obsidian-black UGREEN braid with subtle charcoal-slate strand contrast
    float altU = step(0.5, fract(iu * 0.5));
    float altV = step(0.5, fract(iv * 0.5));
    float toneU = mix(0.28, 0.85, altU);
    float toneV = mix(0.06, 0.52, altV);
    float shade = mix(toneV, toneU, pickU);

    float filFade = 1.0 - smoothstep(0.16, 0.40, pxMm / pitch);
    float filU = sin(fu * 8.0 * PI) * filFade;
    float filV = sin(fv * 8.0 * PI) * filFade;
    float fil = mix(filV, filU, pickU);

    return vec4(hTop, pickU, shade, fil);
}

// ---- cast shadow silhouette (2D analytical, horizontal 90-degree profile) ----------------------------------------

// Vertical bounds (yTop, yBot) in mm of the horizontal 90-degree cable at coordinate vx.
vec2 cableSpanY(float vx) {
    if (vx > -4.50)
        return vec2(0.0, Y_AXIS + R_BARREL);
    if (vx > -14.20)
        return vec2(Y_AXIS - R_BARREL, Y_AXIS + R_BARREL);
    if (vx > -22.35) {
        float r = guardRadius(vx);
        return vec2(Y_AXIS - r, Y_AXIS + r);
    }
    return vec2(Y_AXIS - R_CORD, Y_AXIS + R_CORD);
}

float cableShadowDist(vec2 relPx, float ppm, float travelMm) {
    float cr = poseA.w;
    float sr = poseB.x;
    // world shadow offset -> cable-local shadow offset (inverse roll)
    vec2 kW = shadowB.xy / max(shadowB.w, 1.0);
    vec2 kL = vec2(kW.x * cr + kW.y * sr, -kW.x * sr + kW.y * cr);
    // slightly tighter shadow height for the lower-profile horizontal cable so it stays crisp inside the 30 px margin
    vec2 sp = relPx - kL * (shadowB.w * 0.72);
    float vx = sp.x / ppm;
    float vy = sp.y / ppm - travelMm;
    float xClamped = min(vx, 5.20);
    vec2 span = cableSpanY(xClamped);
    float yMid = 0.5 * (span.x + span.y);
    float yHalf = 0.5 * (span.y - span.x);
    float dy = (abs(vy - yMid) - yHalf) * ppm;
    float dxR = (vx - 5.20) * ppm;
    if (dxR > 0.0)
        return length(vec2(dxR, max(dy, 0.0)));
    return dy;
}

// ---- main --------------------------------------------------------------------------------------------------------

void main() {
    vec2 p = qt_TexCoord0 * view.xy;
    float px = 1.0 / max(view.z, 0.25);              // one device pixel, in stage px
    float ppm = max(geom.z, 0.1);
    float pxMm = px / ppm;
    float D = max(view.w, 200.0);
    float travelMm = (1.0 - poseA.x) * 3.6;
    float zoom = max(poseB.y, 0.25);

    // coordinates relative to port mouth (stage px)
    vec2 rel = p - geom.xy;

    // flush join against the phone's projected bottom rim (half a pixel above halfH)
    float belowPort = smoothstep(-1.4 * px, -0.4 * px, rel.y);
    if (belowPort <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

    // smooth container-edge fade-out matching silicon / aerial:
    // the braided cord and its shadow dissolve completely 20 px before the left/side popup border
    // (clear of the 20 px rounded corner); as the cable slides downward during unplug (`seat < 1`),
    // `botBodyFade` widens smoothly so the barrel never clips sharply against the 30 px bottom border.
    float leftFade = smoothstep(20.0 * zoom, 60.0 * zoom, p.x);
    float botShadFade = smoothstep(0.5 * zoom, 5.5 * zoom, view.y - p.y);
    float botBodyFade = smoothstep(0.0, mix(1.0, 9.0, 1.0 - poseA.x) * zoom, view.y - p.y);
    if (leftFade <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }

    // ---- unified cast shadow on the popup surface ----
    float cr = poseA.w;
    float sr = poseB.x;
    vec2 kW = shadowB.xy / max(shadowB.w, 1.0);
    vec2 kL = vec2(kW.x * cr + kW.y * sr, -kW.x * sr + kW.y * cr);
    float soft = max(shadowB.z, 1.0);
    float sdC = cableShadowDist(rel, ppm, travelMm);
    float saCable = shadowA.a * (1.0 - smoothstep(-0.35 * (soft * 0.75), soft * 0.75, sdC)) * poseA.x;
    float sdPhone = rel.y - kL.y * shadowB.w;
    float saPhone = shadowA.a * (1.0 - smoothstep(-0.35 * soft, soft, sdPhone));
    float saAdd = max(0.0, saCable - saPhone) / max(1.0 - saPhone, 0.02);
    vec4 under0 = vec4(shadowA.rgb * saAdd, saAdd) * belowPort * leftFade * botShadFade;

    // fast reject outside the cable's vertical/right envelope
    if (rel.x > 6.2 * ppm + 2.0 * px || rel.y > (Y_AXIS + R_BARREL + 6.5) * ppm + 2.0 * px) {
        fragColor = under0 * qt_Opacity;
        return;
    }

    // ---- pinhole camera ray matching the phone's own camera ----
    vec3 camPx = vec3(0.0, -poseA.z, D);
    vec3 pixPx = vec3(rel.x, rel.y, 0.0);
    vec3 rwLocal = normalize(pixPx - camPx);
    vec3 ro = (camPx - vec3(0.0, 0.0, -geom.w)) / ppm;
    vec3 rd = rwLocal;
    rd += vec3(1.0e-6) * (1.0 - step(1.0e-6, abs(rd)));

    // ray-box intersection in mm (x runs from -60 to +6.2, y from -2 to 14, z from -3.5 to +3.5)
    vec3 bMin = vec3(-65.0, -2.0, -3.5);
    vec3 bMax = vec3(6.2, 14.5, 3.5);
    vec3 t0 = (bMin - ro) / rd;
    vec3 t1 = (bMax - ro) / rd;
    vec3 tlo = min(t0, t1);
    vec3 thi = max(t0, t1);
    float tn = max(max(tlo.x, tlo.y), tlo.z);
    float tf = min(min(thi.x, thi.y), thi.z);
    if (tn > tf || tf < 0.0) {
        fragColor = under0 * qt_Opacity;
        return;
    }

    // sphere trace half a pixel inside the surface (exact box-filter AA)
    float tt = max(tn, 0.0);
    float nearest = 1.0e6;
    vec3 qn = ro + rd * tt;
    float hitPart = 0.0;
    float cover = 0.0;
    for (int i = 0; i < 36; i++) {
        vec3 q = ro + rd * tt;
        vec3 qObj = vec3(q.x, q.y - travelMm, q.z);
        vec2 m = mapCable(qObj);
        float ds = m.x + 0.5 * pxMm;
        if (ds < nearest) {
            nearest = ds;
            qn = qObj;
            hitPart = m.y;
        }
        if (ds < 0.02 * pxMm) {
            cover = 1.0;
            break;
        }
        tt += max(ds, 0.22 * pxMm);
        if (tt > tf)
            break;
    }
    if (cover < 0.5)
        cover = clamp(1.0 - nearest / max(pxMm, 1.0e-4), 0.0, 1.0);
    if (cover <= 0.001) {
        fragColor = under0 * qt_Opacity;
        return;
    }

    vec3 nLocal = calcNormal(qn, max(0.36 * pxMm, 0.032));
    vec3 rwWorld = toWorld(rwLocal);
    vec3 vwWorld = -rwWorld;
    float hov = poseA.y;

    vec3 col = vec3(0.2);

    if (hitPart < 1.5) {
        // 1. Brushed stainless steel USB-C plug tongue (seen only while sliding out on unplug/hide)
        vec3 base = vec3(0.78, 0.80, 0.84);
        float dimpL = exp(-pow((qn.x + 2.05) / 0.34, 2.0) - pow((qn.y + 2.1) / 0.55, 2.0));
        float dimpR = exp(-pow((qn.x - 2.05) / 0.34, 2.0) - pow((qn.y + 2.1) / 0.55, 2.0));
        float dimp = clamp(dimpL + dimpR, 0.0, 1.0);
        base *= 1.0 - 0.30 * dimp;
        vec3 nw = toWorld(nLocal);
        col = shadeMetal(base, 0.24 + 0.14 * dimp, 1.0, nw, vwWorld, reflect(rwWorld, nw));
        float portAo = smoothstep(-0.15, 0.65, qn.y + travelMm);
        col *= mix(0.60, 1.0, portAo);
    } else if (hitPart < 4.5) {
        // 2. Two-piece 90-degree head: velvety matte-black L-insert + bright bead-blasted silver-grey aluminum barrel
        float bs = blackInsertSd(qn.xy);
        float isBlack = 1.0 - smoothstep(-0.09, 0.09, bs);

        // Bright bead-blasted titanium-silver anodized aluminum (matches the UGREEN reference barrel)
        vec3 aluBase = vec3(0.56, 0.58, 0.63) * (1.0 + 0.06 * hov);
        float aluRough = 0.25 - 0.025 * hov;
        // subtle fine axial sheen along the horizontal cylinder (dual flank along y)
        vec3 na = toWorld(normalize(nLocal + vec3(0.0, 0.08, 0.0)));
        vec3 nb = toWorld(normalize(nLocal - vec3(0.0, 0.08, 0.0)));
        vec3 c0 = shadeMetal(aluBase, aluRough, 0.92, na, vwWorld, reflect(rwWorld, na));
        vec3 c1 = shadeMetal(aluBase, aluRough, 0.92, nb, vwWorld, reflect(rwWorld, nb));
        vec3 aluCol = 0.5 * (c0 + c1);

        // Velvety satin-matte black polycarbonate L-insert (matches the photo's soft sheen along the elbow shoulder)
        vec3 blkBase = vec3(0.112, 0.118, 0.130) * (1.0 + 0.06 * hov);
        vec3 nw = toWorld(nLocal);
        vec3 blkCol = shadeDielectric(blkBase, 0.48, 0.038, 0.24, nw, vwWorld, reflect(rwWorld, nw));

        col = mix(aluCol, blkCol, isBlack);

        // razor-clean parting seam shadow between the matte-black insert and aluminum sleeve
        float seam = exp(-pow(bs / 0.12, 2.0)) * step(-5.2, qn.x) * step(1.25, qn.y);
        col *= 1.0 - 0.44 * seam;

        // subtle contact shadow right where the flush elbow kisses the phone's underside
        float flushAo = smoothstep(-0.05, 0.45, qn.y + travelMm) + (1.0 - step(-4.9, qn.x));
        col *= mix(0.68, 1.0, clamp(flushAo, 0.0, 1.0));
    } else if (hitPart < 5.5) {
        // 5. Smooth uninterrupted tapered matte-black silicone cableguard (no grooves)
        vec3 base = vec3(0.115, 0.120, 0.132) * (1.0 + 0.06 * hov);
        vec3 nw = toWorld(nLocal);
        col = shadeDielectric(base, 0.54, 0.036, 0.26, nw, vwWorld, reflect(rwWorld, nw));
        // tight contact shadow tucked into the beveled aluminum sleeve mouth
        float mouthAo = smoothstep(0.0, 0.72, -14.12 - qn.x);
        col *= mix(0.38, 1.0, mouthAo);
    } else {
        // 6. Tactile matte woven-fabric braided cord (2-over-2 twill wrapped around horizontal X cylinder)
        float dy = qn.y - Y_AXIS;
        float phi = asin(clamp(dy / R_CORD, -0.995, 0.995));
        float s = R_CORD * phi;
        float ax = -qn.x;
        vec3 tangS = vec3(0.0, cos(phi), -sin(phi));
        vec3 tangX = vec3(-1.0, 0.0, 0.0);

        vec4 br = braidEval(s, ax, pxMm);
        float eps = max(0.040, 0.22 * pxMm);
        float hsP = braidEval(s + eps, ax, pxMm).x;
        float hsM = braidEval(s - eps, ax, pxMm).x;
        float hxP = braidEval(s, ax + eps, pxMm).x;
        float hxM = braidEval(s, ax - eps, pxMm).x;
        float dHds = (hsP - hsM) / (2.0 * eps);
        float dHdx = (hxP - hxM) / (2.0 * eps);

        // gentler textile bump so individual woven yarns read as soft spun cloth, not glossy molded plastic ridges
        float bumpFade = 1.0 - smoothstep(0.45, 0.95, pxMm);
        vec3 nCyl = normalize(vec3(0.0, dy, max(qn.z, 0.05)));
        vec3 nWoven = normalize(nCyl - (tangS * dHds + tangX * dHdx) * 0.26 * bumpFade);
        vec3 nw = toWorld(nWoven);

        // yarn axis direction on the cylinder surface (alternating +/-45 deg diagonal twill strands)
        vec3 strandLocal = normalize(mix(tangX - tangS, tangX + tangS, br.y));
        vec3 strandWorld = toWorld(strandLocal);

        // matte charcoal-slate woven textile threads with fine spun-fiber micro-variation
        vec3 darkYarn = vec3(0.062, 0.066, 0.074);
        vec3 lightYarn = vec3(0.182, 0.188, 0.202);
        vec3 base = mix(darkYarn, lightYarn, br.z) * (1.0 + 0.06 * hov);
        base *= 1.0 + 0.09 * br.w;
        float weaveAo = 0.38 + 0.62 * clamp(br.x, 0.0, 1.0);
        base *= weaveAo;

        col = shadeFabric(base, nw, vwWorld, reflect(rwWorld, nw), strandWorld);

        // contact ambient occlusion where the braided textile emerges from inside the matte silicone mouth
        float mouthAo = smoothstep(0.0, 1.05, -22.25 - qn.x);
        col *= mix(0.34, 1.0, mouthAo);
    }

    vec4 fg = vec4(knee(col), 1.0) * belowPort * leftFade * botBodyFade;
    fragColor = (fg * cover + under0 * (1.0 - cover)) * qt_Opacity;
}
