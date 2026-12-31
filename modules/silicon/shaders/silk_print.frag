#version 440
// silk_print.frag -- the silkscreen with this machine's names printed on it (SilkPrint.qml): the baked mask, and in each slot the lettering's
// signed distance as tools/silicon/make_silkscreen.py computes it: positive inside, RANGE mm either side of the edge, the mean of HI x HI
// finer points a texel. r is Material's lettering, g Blueprint's.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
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
layout(binding = 1) uniform sampler2D silk;
layout(binding = 2) uniform sampler2D runs;     // silk_run.frag's answer

const int REACH = 26;
const int HI = 3;
const float PX_PER_MM = 24.0;
const float RANGE = 1.0;

bool within(vec2 t, vec4 r) { return t.x >= r.x && t.y >= r.y && t.x < r.x + r.z && t.y < r.y + r.w; }

void main() {
    vec4 base = textureLod(silk, qt_TexCoord0, 0.0);
    vec2 t = floor(qt_TexCoord0 * size);
    vec4 r = vec4(0.0);
    float row = 0.0;
    if (within(t, slot0)) { r = slot0; row = rows.x; }
    else if (within(t, slot1)) { r = slot1; row = rows.y; }
    else if (within(t, slot2)) { r = slot2; row = rows.z; }
    if (r.z > 0.0) {
        vec2 at = (t - r.xy) * float(HI) + vec2(0.0, row);
        vec2 sum = vec2(0.0);
        for (int k = 0; k < 2 * HI * HI; k++) {
            int face = k / (HI * HI);
            int n = k - face * HI * HI;
            int ny = n / HI;
            vec2 p = at + vec2(float(n - ny * HI), float(ny) + float(face) * r.w * float(HI)) + 0.5;
            vec2 d = vec2(1.0e6);
            for (int i = 0; i <= 2 * REACH; i++) {
                float dy = float(i - REACH);
                float y = p.y + dy;
                if (y > 0.0 && y < sheet.y) {
                    vec2 q = textureLod(runs, vec2(p.x, y) / sheet, 0.0).rg * 255.0;
                    d = min(d, dy * dy + q * q);
                }
            }
            float sd = d.x < 0.25 ? sqrt(d.y) - 0.5 : 0.5 - sqrt(d.x);
            sd = clamp(sd / PX_PER_MM, -RANGE, RANGE);
            if (face == 0) sum.x += sd; else sum.y += sd;
        }
        base.rg = max(base.rg, 0.5 + sum / float(HI * HI) / (2.0 * RANGE));
    }
    fragColor = base;
}
