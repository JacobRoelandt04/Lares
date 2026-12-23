#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_ground.frag -- the flat OLD ground of a ThemeIsland (IslandGround.qml), lying UNDER the live things that keep moving through the hole.
//
// It has the hole's exact shape: the same rounded box, the same hard test (theme_hole.frag, curtain_over.frag), so the two are complements pixel for pixel and nothing is
// counted twice where they meet, in either path. Under the live curtain (`cut` 1) it goes by the line, the same function of the same pixel as the rest of the old world; under
// the plain fade (`cut` 0) it is whole and the item's opacity is the picture's.
// =============================================================================
// ONE PACK PER STYLE (tools/dev/bake_shaders.sh VARIANTS): with every style behind a runtime `style` the pack compiled ~3.3x the instructions of the
// three-style one (SIMD16: 238 -> 783, docs/agent_added_files_and_folders/curtains_compile_cost.md), so ThemeWipe & co. load curtain_ground_<style>.frag.qsb,
// the one style's function alone (curtain_reveal.glsl CURTAIN_ONLY_*). The plain pack keeps the dispatch on `style`.
// QSB-VARIANT: curtain_ground_radial CURTAIN_ONLY_RADIAL
// QSB-VARIANT: curtain_ground_peel CURTAIN_ONLY_PEEL
// QSB-VARIANT: curtain_ground_louvres CURTAIN_ONLY_LOUVRES
// QSB-VARIANT: curtain_ground_herringbone CURTAIN_ONLY_HERRINGBONE
// QSB-VARIANT: curtain_ground_hexes CURTAIN_ONLY_HEXES
// QSB-VARIANT: curtain_ground_argyle CURTAIN_ONLY_ARGYLE
// QSB-VARIANT: curtain_ground_chevron CURTAIN_ONLY_CHEVRON
// QSB-VARIANT: curtain_ground_truchet CURTAIN_ONLY_TRUCHET
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;
    vec2 origin;
    float progress;
    float soft;
    float seed;
    float style;
    float px1;       // one device pixel, in item px
    float radius;    // the hole's corner radius, in item px
    float cut;       // 1: the line cuts it
    vec4 place;      // the hole in the window, item px: x, y, width, height
    vec4 ground;     // the old surface
};
#include "curtain_reveal.glsl"

void main() {
    vec2 px = place.xy + qt_TexCoord0 * place.zw;
    vec2 h = place.zw * 0.5;
    float rr = min(radius, min(h.x, h.y));
    vec2 q = abs(px - place.xy - h) - (h - vec2(rr));
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rr;
    if (d >= -0.25 * px1) {
        fragColor = vec4(0.0);
        return;
    }
    vec4 c = vec4(ground.rgb, 1.0);
    float a = 1.0;
    if (cut > 0.5) {
        float sh;
        a = curtainShade(px, c, sh);
    }
    fragColor = c * a * qt_Opacity;
}
