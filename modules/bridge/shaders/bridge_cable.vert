#version 440

// =============================================================================
// bridge_cable.vert -- Qt Quick ShaderEffect vertex stage for the bridge's USB-C
// cable (CableStub.qml). Having its own vertex stage lets the pair link at GLSL
// 300 es on OpenGL ES contexts (NVIDIA dGPU-only mode) instead of falling back
// to GLSL ES 1.00.
// =============================================================================

layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;

layout(location = 0) out vec2 qt_TexCoord0;

// The uniform block, IDENTICAL to bridge_cable.frag (tools/dev/shader_ubo_match.py).
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 view;      // quad width, height (stage px), device px per stage px, camera distance (stage px)
    vec4 geom;      // port origin x, y (stage px in quad), px per mm, phone half thickness (stage px)
    vec4 poseA;     // seat (0..1), hover (0..1), phone halfH (stage px: camera pitch), rollCos
    vec4 poseB;     // rollSin, zoom, spare, spare
    vec4 lightA;    // key light dir (world xyz), strength
    vec4 lightB;    // fill light dir (world xyz), strength
    vec4 stripA;    // strip light center (world xyz, pointer-slid), strength
    vec4 stripB;    // strip axis (world xyz), half length
    vec4 skyC;      // room sky rgb, room strength
    vec4 groundC;   // room ground rgb, horizon softness
    vec4 shadowA;   // cast shadow rgb, strength
    vec4 shadowB;   // shadowOffsetX, shadowOffsetY, shadowSoftness, shadowHeight (stage px)
    vec4 tune;      // strip sharpness, frame mirror, side strength, spare
};

out gl_PerVertex { vec4 gl_Position; };

void main() {
    qt_TexCoord0 = qt_MultiTexCoord0;
    gl_Position = qt_Matrix * qt_Vertex;
}
