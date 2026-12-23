#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_radial.frag -- ThemeCurtain's "radial": a ring opens in the old picture at `origin` (the theme button) and widens until
// the corner furthest from it is through.
//
// The front is a distance from `origin` over the furthest corner's distance, wobbled by two slow noise waves so it is a hand-drawn
// circle and not a compass one, feathered by `soft`. A thin bright rim sits on the picture side of the front and a soft shadow falls
// from it onto the new desktop (premultiplied black: the curtain lets the live desktop through there, it cannot sample it). Progress 0
// leaves every pixel untouched and 1 leaves none, whatever the seed: the front starts and ends outside the field (the wobble is at most
// 5 % of the reach either way, and the front allows 6 %).
//
// THIN SHELL: the numbers are curtain_reveal.glsl's (one copy, shared with the live curtain); this holds the opaque picture and says which style it is.
// =============================================================================
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;       // the item, in item px
    vec2 origin;     // where the reveal starts, in item px (the theme button)
    float progress;  // 0 = the old picture covers everything, 1 = nothing of it is left
    float soft;      // the feather of the front, in item px (unused by this style)
    float seed;      // draws the tiles' orientation (truchet), so two switches do not open alike
};
layout(binding = 1) uniform sampler2D src;   // the old frame (a capture of the output)
const float style = 0.0;
#include "curtain_reveal.glsl"

void main() {
    vec2 px = qt_TexCoord0 * size;
    vec4 c = vec4(texture(src, qt_TexCoord0).rgb, 1.0);
    float sh;
    float a = curtainShade(px, c, sh);
    fragColor = vec4(c.rgb * a, a + sh * (1.0 - a)) * qt_Opacity;
}
