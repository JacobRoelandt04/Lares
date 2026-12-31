#version 440
// silk_run.vert -- Qt Quick's own ShaderEffect vertex shader, written out so that the pair links at GLSL ES 3.00 on an ES context
// (silicon_board.vert says why). The uniform block is silk_run.frag's.
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec2 qt_TexCoord0;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;          // the sheet, px
};

void main() {
    qt_TexCoord0 = qt_MultiTexCoord0;
    gl_Position = qt_Matrix * qt_Vertex;
}
