#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_rest.frag -- a live item in a window of its own, the other side of the live curtain's line: what is left of it where curtain_ghost.frag's old copy has gone
// (ThemeCrossfade, a pill over the shell). The two add up to the old copy on the old side and the live item on the new, with nothing of the new under the old.
// =============================================================================
// ONE PACK PER STYLE (tools/dev/bake_shaders.sh VARIANTS): with every style behind a runtime `style` the pack compiled ~3.3x the instructions of the
// three-style one (SIMD16: 238 -> 783, docs/agent_added_files_and_folders/curtains_compile_cost.md), so ThemeWipe & co. load curtain_rest_<style>.frag.qsb,
// the one style's function alone (curtain_reveal.glsl CURTAIN_ONLY_*). The plain pack keeps the dispatch on `style`.
// QSB-VARIANT: curtain_rest_radial CURTAIN_ONLY_RADIAL
// QSB-VARIANT: curtain_rest_peel CURTAIN_ONLY_PEEL
// QSB-VARIANT: curtain_rest_louvres CURTAIN_ONLY_LOUVRES
// QSB-VARIANT: curtain_rest_herringbone CURTAIN_ONLY_HERRINGBONE
// QSB-VARIANT: curtain_rest_hexes CURTAIN_ONLY_HEXES
// QSB-VARIANT: curtain_rest_argyle CURTAIN_ONLY_ARGYLE
// QSB-VARIANT: curtain_rest_chevron CURTAIN_ONLY_CHEVRON
// QSB-VARIANT: curtain_rest_truchet CURTAIN_ONLY_TRUCHET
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
    vec4 place;      // the item on the screen, in the wipe's item px: x, y, width, height
};
layout(binding = 1) uniform sampler2D source;
#include "curtain_reveal.glsl"

void main() {
    vec4 c = texture(source, qt_TexCoord0);
    vec4 unshaded = c;
    float sh;
    float a = curtainShade(place.xy + qt_TexCoord0 * place.zw, c, sh);
    fragColor = unshaded * (1.0 - a) * qt_Opacity;
}
