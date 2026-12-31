#version 440
// silk_print.vert -- Qt Quick's own ShaderEffect vertex shader, written out so that the pair links at GLSL ES 3.00 on an ES context
// (silicon_board.vert says why). The uniform block is silk_print.frag's.
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 qt_TexCoord0;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;          // the mask, texels
    vec2 sheet;         // the sheet of lettering, px (HI a texel): for each slot its Material picture, and its Blueprint picture under that
    vec4 slot0;         // x, y, w, h of a slot in the mask, texels
    vec4 slot1;
    vec4 slot2;
    vec4 rows;          // where each slot's pictures begin in the sheet, px
};

void main() {
    qt_TexCoord0 = qt_MultiTexCoord0;
    gl_Position = qt_Matrix * qt_Vertex;
}
