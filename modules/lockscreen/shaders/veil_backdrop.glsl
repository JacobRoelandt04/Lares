// The material is already premultiplied and includes its moving edge.
// Fill just the rest of the covered area with the blurred still. Ahead
// of the edge both terms vanish, leaving the sharp desktop untouched.
// A shadow can extend beyond the floor, so never subtract its opacity.
layout(binding = 1) uniform sampler2D backdrop;

vec4 overDesktop(vec4 material, float coverage) {
    return (material + texture(backdrop, qt_TexCoord0) * max(0.0, coverage - material.a)) * qt_Opacity;
}
