#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_peel.frag -- ThemeCurtain's "peel": the old picture comes away like a sheet, its edge travelling from `origin` across the
// screen towards the far side.
//
// The front is a straight line moving along the direction from `origin` to the middle of the screen. Ahead of it the old picture, with a lit lip along the edge
// (the sheet curling up towards the viewer, a bright band that falls off over 64 px and a slight darkening behind it);
// behind it the new desktop, with the sheet's shadow lying on it (premultiplied black, 40 px, squared falloff). Nothing is drawn of the
// sheet's underside: the curtain is one flat picture. Progress 0 leaves every pixel untouched and 1 leaves none: the front starts one
// lip before the first corner and ends one shadow past the last.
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
const float style = 1.0;
#include "curtain_reveal.glsl"

void main() {
    vec2 px = qt_TexCoord0 * size;
    vec4 c = vec4(texture(src, qt_TexCoord0).rgb, 1.0);
    float sh;
    float a = curtainShade(px, c, sh);
    fragColor = vec4(c.rgb * a, a + sh * (1.0 - a)) * qt_Opacity;
}
