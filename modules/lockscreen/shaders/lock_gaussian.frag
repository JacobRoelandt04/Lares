#version 440
// One axis of a Gaussian with sigma 4, cut at three sigma. No colour
// grading or grain. The lock never hands the picture to a compositor blur.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 stride;
};
layout(binding = 1) uniform sampler2D src;

void main() {
    vec3 sum = texture(src, qt_TexCoord0).rgb;
    float norm = 1.0;
    for (int i = 1; i <= 12; ++i) {
        float w = exp(-float(i * i) / 32.0);
        vec2 d = float(i) * stride;
        sum += w * (texture(src, qt_TexCoord0 + d).rgb + texture(src, qt_TexCoord0 - d).rgb);
        norm += 2.0 * w;
    }
    fragColor = vec4(sum / norm, 1.0) * qt_Opacity;
}
