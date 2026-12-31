#version 440
// silk_run.frag -- the first of two passes that turn lettering into the silkscreen's distance field (SilkPrint.qml; the second is
// silk_print.frag): how far the nearest ink (r) and the nearest bare point (g) stand on this pixel's ROW, in pixels / 255, REACH at most.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 size;          // the sheet, px
};
layout(binding = 1) uniform sampler2D ink;      // the lettering, white on nothing

const int REACH = 26;

void main() {
    float dInk = float(REACH), dBare = float(REACH);
    for (int i = 0; i <= 2 * REACH; i++) {
        float dx = float(i - REACH);
        float x = qt_TexCoord0.x + dx / size.x;
        float a = x > 0.0 && x < 1.0 ? textureLod(ink, vec2(x, qt_TexCoord0.y), 0.0).a : 0.0;
        if (a > 0.5)
            dInk = min(dInk, abs(dx));
        else
            dBare = min(dBare, abs(dx));
    }
    fragColor = vec4(dInk / 255.0, dBare / 255.0, 0.0, 1.0);
}
