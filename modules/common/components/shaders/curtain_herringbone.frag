#version 440
#extension GL_GOOGLE_include_directive : enable
// =============================================================================
// curtain_herringbone.frag -- ThemeCurtain's "herringbone": the old picture is parquet: planks twice as long as wide, laid in a herringbone of alternating +-45 degree pairs, and each plank folds flat onto its long edge and is gone, the folding travelling out from `origin`.
//
// A THIN SHELL: the numbers are curtain_reveal.glsl's (the live curtain's line, one copy for both), this only holds the opaque picture and
// says which style it is. `soft` is unused. Progress 0 leaves every pixel untouched and 1 leaves none, whatever the seed and the origin.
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
const float style = 3.0;
#include "curtain_reveal.glsl"

void main() {
    vec2 px = qt_TexCoord0 * size;
    vec4 c = vec4(texture(src, qt_TexCoord0).rgb, 1.0);
    float sh;
    float a = curtainShade(px, c, sh);
    fragColor = vec4(c.rgb * a, a + sh * (1.0 - a)) * qt_Opacity;
}
