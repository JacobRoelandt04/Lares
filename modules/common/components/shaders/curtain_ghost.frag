#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_ghost.frag -- a layer effect: an island's OLD copy, cut by the live curtain's line (ThemeIsland.wipeEffect). The island's rect is a hole
// in the old shell's picture, the live thing shows new under this copy, and the copy goes by the same function of the same pixel as everything
// else in the old world (curtain_reveal.glsl). `place` turns this item's texture coordinate into the window's item px.
// =============================================================================
// ONE PACK PER STYLE (tools/dev/bake_shaders.sh VARIANTS): with every style behind a runtime `style` the pack compiled ~3.3x the instructions of the
// three-style one (SIMD16: 238 -> 783, docs/agent_added_files_and_folders/curtains_compile_cost.md), so ThemeWipe & co. load curtain_ghost_<style>.frag.qsb,
// the one style's function alone (curtain_reveal.glsl CURTAIN_ONLY_*). The plain pack keeps the dispatch on `style`.
// QSB-VARIANT: curtain_ghost_radial CURTAIN_ONLY_RADIAL
// QSB-VARIANT: curtain_ghost_peel CURTAIN_ONLY_PEEL
// QSB-VARIANT: curtain_ghost_louvres CURTAIN_ONLY_LOUVRES
// QSB-VARIANT: curtain_ghost_herringbone CURTAIN_ONLY_HERRINGBONE
// QSB-VARIANT: curtain_ghost_hexes CURTAIN_ONLY_HEXES
// QSB-VARIANT: curtain_ghost_argyle CURTAIN_ONLY_ARGYLE
// QSB-VARIANT: curtain_ghost_chevron CURTAIN_ONLY_CHEVRON
// QSB-VARIANT: curtain_ghost_truchet CURTAIN_ONLY_TRUCHET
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
    vec4 place;      // the item in the window, item px: x, y, width, height
};
layout(binding = 1) uniform sampler2D source;
#include "curtain_reveal.glsl"

void main() {
    vec4 c = texture(source, qt_TexCoord0);
    float sh;
    float a = curtainShade(place.xy + qt_TexCoord0 * place.zw, c, sh);
    fragColor = c * a * qt_Opacity;
}
