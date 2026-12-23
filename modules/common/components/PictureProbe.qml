pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

// =============================================================================
// PictureProbe.qml -- does a captured picture hold anything? The one check behind every capture that feeds a picture (the sleep veil's
// SleepCapture, the lock's S0 in DesktopLayer): a ScreencopyView copied through a ShaderEffectSource can come out EMPTY -- all transparent
// (the copy never got the frame) or all black (the frame was black) -- and drawn as a picture that is a black screen.
//
// HOW. A tiny item (`cols` x `rows`, never drawn: `visible: false`) draws `source` over OPAQUE BLACK with Qt's default ShaderEffect pass,
// and `judge()` grabs it at that size. The source is mipmapped (both captures are), so each sample is the average of its region of the
// picture: a picture with ink anywhere has non-black samples. Over black, "transparent" and "black" are one answer and the grab is opaque
// (a grab of a transparent item lies about its faint pixels). The grab is written as XPM -- text -- and read back by a
// FileView, so the verdict needs no process. The grab renders the probe's own pass, whose sampling of `source` is what brings a
// scheduled copy in: the texture judged IS the one the picture then draws (a ShaderEffectSource with `live: false` copies once).
//
//   source       the texture provider to judge (a ShaderEffectSource of a capture, mipmapped)
//   file         where the grab is written to be read back (one file per probe; it is overwritten)
//   judge()      start; `judged(verdict, inked, samples)` follows a frame or two later
//                verdict "ink" (some sample is brighter than `inkLevel`), "empty" (none is), "unknown" (no grab could be made or read:
//                the caller keeps the picture, as it did before there was a check)
//   luma         the picture's mean LINEAR luminance over the samples (0 black .. 1 white; Rec. 709 weights on sRGB decoded per sample),
//                set before `judged` is emitted (NaN: none). Each sample is the source's mip average of its region, encoded: decoding
//                after averaging reads a mixed region a little dark -- ltop's screen term (ScreenLuma) samples finely enough for that.
// =============================================================================
Item {
    id: root

    property var source: null
    property string file: ""
    property int cols: 16
    property int rows: 9
    // the brightest channel of a sample, 0..255, at or below which it is no ink
    property int inkLevel: 2

    readonly property bool busy: root._busy
    readonly property real luma: root._luma

    signal judged(string verdict, int inked, int samples)

    width: root.cols
    height: root.rows
    visible: false

    property bool _busy: false
    property real _luma: NaN

    function judge(): void {
        if (root._busy)
            return;
        if (!root.source || root.file === "") {
            root.judged("unknown", 0, 0);
            return;
        }
        root._busy = true;
        const asked = root.grabToImage(result => {
            root._busy = false;
            root._luma = NaN;
            if (!result.saveToFile(root.file)) {
                root.judged("unknown", 0, 0);
                return;
            }
            back.reload();
            const r = root._read(back.text());
            root._luma = r.samples > 0 ? r.luma : NaN;
            root.judged(r.samples === 0 ? "unknown" : (r.inked > 0 ? "ink" : "empty"), r.inked, r.samples);
        }, Qt.size(root.cols, root.rows));
        if (!asked) {
            root._busy = false;
            root.judged("unknown", 0, 0);
        }
    }

    // An XPM: a header "w h ncolors cpp", the colour table ("<code> c #rrggbb" or "c None"), then one quoted row per line. Counts the
    // samples whose colour has a channel above inkLevel, and sums their linear luminance.
    function _read(text: string): var {
        const q = [];
        const re = /"([^"]*)"/g;
        let m;
        while ((m = re.exec(text)) !== null)
            q.push(m[1]);
        if (q.length < 1)
            return { inked: 0, samples: 0, luma: 0 };
        const head = q[0].trim().split(/\s+/).map(x => parseInt(x));
        const w = head[0], h = head[1], n = head[2], cpp = head[3];
        if (!(w > 0 && h > 0 && n > 0 && cpp > 0) || q.length < 1 + n + h)
            return { inked: 0, samples: 0, luma: 0 };
        const ink = {};
        const lum = {};
        const lin = c => {
            const v = c / 255;
            return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
        };
        for (let i = 1; i <= n; i++) {
            const line = q[i];
            const code = line.substring(0, cpp);
            const hex = /\bc\s+#([0-9A-Fa-f]{6})\b/.exec(line.substring(cpp));
            let lit = false;
            if (hex) {
                const v = parseInt(hex[1], 16);
                lit = Math.max((v >> 16) & 255, (v >> 8) & 255, v & 255) > root.inkLevel;
                lum[code] = 0.2126 * lin((v >> 16) & 255) + 0.7152 * lin((v >> 8) & 255) + 0.0722 * lin(v & 255);
            }
            ink[code] = lit;
        }
        let inked = 0, samples = 0, sum = 0;
        for (let y = 0; y < h; y++) {
            const row = q[1 + n + y];
            for (let x = 0; x + cpp <= row.length; x += cpp) {
                samples++;
                const code = row.substring(x, x + cpp);
                if (ink[code] === true)
                    inked++;
                sum += lum[code] || 0;
            }
        }
        return { inked: inked, samples: samples, luma: samples > 0 ? sum / samples : 0 };
    }

    Rectangle {
        anchors.fill: parent
        color: "black"
    }
    // Qt's default ShaderEffect pass: `source`, premultiplied, over the black
    ShaderEffect {
        anchors.fill: parent
        property var source: root.source
    }
    FileView {
        id: back
        path: root.file
        blockAllReads: true
        printErrors: false
    }
}
