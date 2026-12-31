#version 440
#extension GL_GOOGLE_include_directive : enable

// =============================================================================
// shell_plate.frag -- ShellPlate.qml: a rounded box of the shell's surface with the shell's ring just outside it and the shell's shadow
// round both, over anything (premultiplied, blends to nothing). What a popup is drawn with in gooey_field.frag, by the same functions.
// =============================================================================

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4  qt_Matrix;
    float qt_Opacity;
    float margin;       // the effect is the box grown by this on every side, px
    vec2  box;          // the box, px
    float radius;
    float ring;         // px outside the surface; 0 is off
    vec4  plateColor;
    vec4  ringColor;
    vec4  shadowColor;  // its alpha is the shadow's strength
    vec4  shadowShape;  // spread, reach (from the surface, the ring's width in it), softness, -
};

#include "shell_edge.glsl"

void main() {
    vec2 p = qt_TexCoord0 * (box + 2.0 * margin) - margin - 0.5 * box;
    float px = length(vec2(dFdx(p.x), dFdy(p.x)));
    float r = min(radius, 0.5 * min(box.x, box.y));
    vec2 q = abs(p) - 0.5 * box + r;
    float d = min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
    float g = min(length(vec2(dFdx(d), dFdy(d))), px);
    float cov = edgeRamp(d, g, px);
    vec4 ink = plateColor * cov;
    if (ring > 0.0)
        ink += ringColor * max(edgeRamp(d - ring, g, px) - cov, 0.0);
    vec4 shadow = shadowColor * edgeFall(d, shadowShape.x, shadowShape.y, shadowShape.z);
    fragColor = (ink + shadow * (1.0 - ink.a)) * qt_Opacity;
}
