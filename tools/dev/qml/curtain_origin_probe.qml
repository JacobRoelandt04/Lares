pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/shell"

// =============================================================================
// curtain_origin_probe.qml -- where the theme curtain starts (shell.jsonc `theme.curtainOrigin`), offscreen; run by
// tools/dev/curtain_origin_probe.sh. ThemeControl with no config (no curtain is wanted, nothing runs); its `_originOf` is the one
// rule both readers (ThemeWipe, ThemeCurtains) take as a share of their output.
//
//   cursor    null: the readers keep the pointer's place
//   static    the middle of every output, exactly
//   dynamic   a new place each run, inside 0.12 .. 0.88, clustered about the middle (a cloud, not a uniform spread)
//   other     an unknown word is the cursor
//
// Prints `COP ok|FAIL <check>` and `COP RESULT PASS|FAIL (n/n checks)`.
// =============================================================================
ShellRoot {
    id: root

    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("COP " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }

    ThemeControl {
        id: tc
        live: false
    }

    Timer {
        interval: 0
        running: true
        onTriggered: {
            root.check("cursor: no share (the pointer's place)", tc._originOf("cursor") === null, JSON.stringify(tc._originOf("cursor")));
            const s = tc._originOf("static");
            root.check("static: the middle of the output", !!s && s.x === 0.5 && s.y === 0.5, JSON.stringify(s));
            root.check("an unknown word is the cursor", tc._originOf("middle") === null, JSON.stringify(tc._originOf("middle")));
            const n = 600;
            let inside = true, sx = 0, sy = 0, sxx = 0, near = 0;
            const seen = {};
            for (let i = 0; i < n; i++) {
                const d = tc._originOf("dynamic");
                if (!d || !(d.x >= 0.12 && d.x <= 0.88 && d.y >= 0.12 && d.y <= 0.88))
                    inside = false;
                if (!d)
                    break;
                sx += d.x;
                sy += d.y;
                sxx += (d.x - 0.5) * (d.x - 0.5);
                if (Math.abs(d.x - 0.5) < 0.15 && Math.abs(d.y - 0.5) < 0.15)
                    near++;
                seen[d.x.toFixed(6) + "," + d.y.toFixed(6)] = true;
            }
            const distinct = Object.keys(seen).length;
            const mx = sx / n, my = sy / n, sd = Math.sqrt(sxx / n);
            root.check("dynamic: every place inside 0.12 .. 0.88", inside, "");
            root.check("dynamic: a new place each run", distinct > n * 0.95, distinct + " of " + n);
            root.check("dynamic: a cloud about the middle (mean, spread)", Math.abs(mx - 0.5) < 0.03 && Math.abs(my - 0.5) < 0.03 && sd > 0.1 && sd < 0.17,
                       JSON.stringify([mx.toFixed(3), my.toFixed(3), sd.toFixed(3)]));
            // a uniform spread over the clamp would put ~17 % within 0.15 of the middle on both axes; the cloud puts ~47 %
            root.check("dynamic: biased towards the middle (not a uniform spread)", near > n * 0.35, near + " of " + n);
            console.log("COP RESULT " + (root.fails === 0 && root.checks > 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + " checks)");
            quitT.start();
        }
    }
    Timer {
        id: quitT
        interval: 0
        onTriggered: Qt.quit()
    }
}
