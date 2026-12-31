import QtQuick

// =============================================================================
// MotionBlur.qml
//
// Directional motion blur via a custom fragment shader (shaders/motion_blur.
// frag.qsb). Captures the source item into an offscreen texture, then samples
// it N times along `direction` with a triangular weight centred on the real
// position — produces a streak along the direction of motion rather than an
// isotropic Gaussian.
//
// Usage:
//
//   Item { id: content; ... }
//   MotionBlur {
//       source: content
//       amount: <0..1 velocity signal>
//       direction: Qt.vector2d(1, 0)   // horizontal streak
//   }
//
// `source` and `direction` both default-fit the common horizontal-scroll
// use case. When `amount <= threshold` the shader is bypassed and the
// source renders directly so the effect pipeline is idle at rest.
//
// The shader taps 15 samples, so this is not free — keep `amount` bound to
// a heuristic that only ramps up while something is actually moving.
// =============================================================================
Item {
    id: root

    // Device px per design px here (the nearest ScaleRoot's, else the window's).
    DeviceScale {
        id: dev
    }

    // --- Public API ---
    property Item source: null
    // Optional Flickable enclosing `source` (with MotionBlur as a sibling of
    // `source` inside `viewport.contentItem`). When set, capture and blur cover
    // only the visible viewport slice instead of the whole content height — so
    // a 1500-row list never allocates an oversized GPU texture or scales UV
    // blur offsets by content height.
    property Flickable viewport: null
    property real amount: 0
    property real threshold: 0.02
    property vector2d direction: Qt.vector2d(1, 0)

    readonly property bool _sliced: root.viewport !== null && root.source !== null
    readonly property real _clipX: root._sliced ? Math.max(0, root.viewport.contentX - root.source.x) : 0
    readonly property real _clipY: root._sliced ? Math.max(0, root.viewport.contentY - root.source.y) : 0
    readonly property real _clipW: root._sliced
        ? Math.max(0, Math.min(root.source.width - root._clipX,
                               root.viewport.contentX + root.viewport.width - (root.source.x + root._clipX)))
        : (root.source ? root.source.width : 0)
    readonly property real _clipH: root._sliced
        ? Math.max(0, Math.min(root.source.height - root._clipY,
                               root.viewport.contentY + root.viewport.height - (root.source.y + root._clipY)))
        : (root.source ? root.source.height : 0)

    x: root.source ? root.source.x + root._clipX : 0
    y: root.source ? root.source.y + root._clipY : 0
    width: root._clipW
    height: root._clipH

    readonly property bool _active: root.source !== null
                                    && root.amount > root.threshold
                                    && root.width > 0
                                    && root.height > 0

    // Source-texture capture. Detached (`sourceItem: null`) while idle so Qt
    // does not allocate an offscreen QSGRhiLayer texture at rest; when active
    // and sliced, `sourceRect` captures only the visible viewport window.
    ShaderEffectSource {
        id: srcTex
        anchors.fill: parent
        sourceItem: root._active ? root.source : null
        sourceRect: root._sliced ? Qt.rect(root._clipX, root._clipY, root._clipW, root._clipH)
                                 : Qt.rect(0, 0, 0, 0)
        live: root._active
        hideSource: root._active
        visible: false
        textureSize: root._active
            ? dev.texSize(Math.min(srcTex.width, 4096), Math.min(srcTex.height, 4096))
            : Qt.size(1, 1)
    }

    // Blur pass. Reads from `srcTex` into the shader's `src` sampler,
    // samples along `direction`, writes the averaged result to the
    // scene. Visible only while active; when not, source renders
    // directly (no shader pipeline cost).
    ShaderEffect {
        anchors.fill: parent
        visible: root._active

        property variant src: srcTex
        property real amount: root.amount
        property vector2d dir: root.direction

        fragmentShader: "shaders/motion_blur.frag.qsb"
    }
}
