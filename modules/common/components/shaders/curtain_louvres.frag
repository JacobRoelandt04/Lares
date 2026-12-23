#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_louvres.frag -- ThemeCurtain's "louvres": the old picture is a row of vertical slats, and each turns edge-on and is gone,
// the turning travelling out from `origin`'s column (the lock's Louvres veil, played the other way).
//
// A slat is 64 px wide. Its own progress is the screen's, delayed by its distance from `origin` in x (at most half of the whole run), so the
// last slat starts turning at 0.5 and has turned by 1. A turning slat narrows to its centre line (its visible half width is cos of the
// angle) and shades from lit to dark across its width, as a slat does when its far edge is the one that turns away from the light.
// `soft` is unused (the edge of a slat is one pixel of antialiasing). Progress 0 leaves every pixel untouched and 1 leaves none: a
// slat of no width draws nothing.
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
const float style = 2.0;
#include "curtain_reveal.glsl"

void main() {
    vec2 px = qt_TexCoord0 * size;
    vec4 c = vec4(texture(src, qt_TexCoord0).rgb, 1.0);
    float sh;
    float a = curtainShade(px, c, sh);
    fragColor = vec4(c.rgb * a, a + sh * (1.0 - a)) * qt_Opacity;
}
