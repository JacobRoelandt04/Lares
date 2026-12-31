pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/ltop/data"
import "modules/common/components"

// =============================================================================
// ltop_power_probe.qml -- ltop's total power (LtopPower + LtopPowerModel.js) fed scripted ticks, offscreen, and PictureProbe's
// luminance read on known pictures. Run by tools/dev/ltop_power_probe.sh (a private state dir, a stand-in backlight file).
// Prints `LTOPP <check> ok|FAIL <detail>` and one `LTOP_POWER_PROBE RESULT PASS|FAIL` line.
//
//   luma       PictureProbe's mean linear luminance: grey #808080 reads 0.216, half white / half black 0.5
//   battery    discharging, the total is the battery's watts (no `power` field: an older daemon)
//   sampler    the screen is asked for in a lesson on battery (20 s), not on AC with ltop closed, every 5 s with it open on AC
//   lesson     its quick ticks come while the screen can be seen, and stop while it cannot
//   estimate   the lessons (battery days with the load, the dGPU and the screen moving) teach the model and end; on AC the estimate
//              says "learned" and is within 6 % of the truth
//   place      another one brings a lesson back
//   sensor     a tick with power.totalW shows the sensor, on AC and on battery
//   off        power.estimate false: AC with no sensor shows nothing
//   state      power-model.json is written and a second LtopPower starts from it
// =============================================================================
ShellRoot {
    id: root

    property int fails: 0
    readonly property string stateDir: Quickshell.env("LTOPP_STATE") || ""
    readonly property string blFile: Quickshell.env("LTOPP_BL") || ""
    readonly property string xpmDir: Quickshell.env("LTOPP_TMP") || "/tmp"

    function check(name: string, ok: bool, detail: var): void {
        if (!ok)
            root.fails++;
        console.log("LTOPP " + name + " " + (ok ? "ok" : "FAIL") + (detail !== undefined ? " " + JSON.stringify(detail) : ""));
    }

    // ---- the world ------------------------------------------------------------------------------------------------------------------
    property int _seed: 2024
    function rnd(): real {
        root._seed = (root._seed * 1103515245 + 12345) & 0x7fffffff;
        return root._seed / 0x7fffffff;
    }
    function gauss(): real {
        let u = 0, v = 0;
        while (u === 0)
            u = root.rnd();
        while (v === 0)
            v = root.rnd();
        return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * v);
    }
    readonly property var truth: [5.0, 1.10, 1.0, 8.0]
    readonly property real bl: 0.6
    property var _w: ({ t: 0, cpu: 6, cpuUntil: 0, gpu: 0, gpuUntil: 0, luma: 0.3, lumaUntil: 0, gauge: -1 })
    // one tick of the world at second w.t; status: the battery's
    function worldTick(status: string, extra: var): var {
        const w = root._w;
        if (w.t >= w.cpuUntil) {
            w.cpu = [3, 6, 10, 16, 25, 36][Math.floor(root.rnd() * 6)];
            w.cpuUntil = w.t + 60 + Math.floor(root.rnd() * 150);
        }
        if (w.t >= w.gpuUntil) {
            w.gpu = root.rnd() < 0.3 ? 15 + root.rnd() * 40 : 0;
            w.gpuUntil = w.t + 120 + Math.floor(root.rnd() * 200);
        }
        if (w.t >= w.lumaUntil) {
            w.luma = root.rnd() < 0.5 ? 0.05 + root.rnd() * 0.1 : 0.6 + root.rnd() * 0.3;
            w.lumaUntil = w.t + 40 + Math.floor(root.rnd() * 120);
        }
        const cpu = Math.max(0.5, w.cpu + root.gauss() * 0.4);
        const gpu = w.gpu > 0 ? w.gpu + root.gauss() : 0;
        const tr = root.truth[0] + root.truth[1] * cpu + root.truth[2] * gpu + root.truth[3] * root.bl * w.luma;
        w.gauge = w.gauge < 0 ? tr : w.gauge + (tr - w.gauge) * (1 - Math.exp(-1 / 10));
        const r1 = v => Math.round(v * 10) / 10;
        const wall = 1.7e12 + w.t * 1000;
        const t = {
            wall: wall,
            cpu: { watts: r1(cpu) },
            gpus: [{ id: "card1", vendor: "intel", separate: false, state: "read", watts: r1(3 + root.rnd()) },
                w.gpu > 0 ? { id: "card0", vendor: "nvidia", separate: true, state: "read", watts: r1(gpu) } : { id: "card0", vendor: "nvidia", separate: true, state: "asleep" }],
            sensors: { battery: { status: status, percent: 60, seconds: 9000, watts: status === "discharging" ? r1(w.gauge + root.gauss() * 0.5) : status === "charging" ? 48.3 : 0 } }
        };
        for (const k in (extra || {}))
            t[k] = extra[k];
        w.t++;
        return { tick: t, truth: tr, luma: w.luma, wall: wall };
    }
    property bool _blind: false
    property double _still: 0
    // feed n ticks to p; the screen sampled every 20 s of a lesson (as ScreenLuma does), unless it is not to be seen
    function feed(p: var, n: int, status: string, extra: var): var {
        const out = [];
        for (let i = 0; i < n; i++) {
            const s = root.worldTick(status, extra);
            p.tick = s.tick;
            // (ScreenLuma: at once when it is asked, then every 20 s)
            if (!p.lumaWanted)
                root._still = 0;
            else if (!root._blind && s.wall - root._still >= 20000) {
                root._still = s.wall;
                p.takeLuma(s.luma, s.wall);
            }
            out.push({ truth: s.truth, w: p.totalW, kind: p.kind });
        }
        return out;
    }

    // ---- the pictures -----------------------------------------------------------------------------------------------------------------
    FloatingWindow {
        id: win
        implicitWidth: 200
        implicitHeight: 120
        visible: true
        color: "#000000"

        Rectangle {
            id: grey
            width: 64
            height: 36
            color: "#808080"
        }
        Item {
            id: halves
            y: 40
            width: 64
            height: 36
            Rectangle { width: 32; height: 36; color: "#ffffff" }
            Rectangle { x: 32; width: 32; height: 36; color: "#000000" }
        }
        ShaderEffectSource { id: greyTex; sourceItem: grey; mipmap: true; live: false; visible: false; textureSize: Qt.size(128, 72) }
        ShaderEffectSource { id: halfTex; sourceItem: halves; mipmap: true; live: false; visible: false; textureSize: Qt.size(128, 72) }
        PictureProbe { id: greyProbe; source: greyTex; cols: 32; rows: 18; file: root.xpmDir + "/ltopp-grey.xpm" }
        PictureProbe { id: halfProbe; source: halfTex; cols: 32; rows: 18; file: root.xpmDir + "/ltopp-half.xpm" }
    }
    Connections {
        target: greyProbe
        function onJudged(verdict: string, inked: int, samples: int) {
            root.check("luma: grey #808080 reads 0.216", Math.abs(greyProbe.luma - 0.2159) < 0.02, { luma: greyProbe.luma, verdict: verdict });
            halfTex.scheduleUpdate();
            halfProbe.judge();
        }
    }
    Connections {
        target: halfProbe
        function onJudged(verdict: string, inked: int, samples: int) {
            root.check("luma: half white, half black reads 0.5", Math.abs(halfProbe.luma - 0.5) < 0.03, { luma: halfProbe.luma, samples: samples });
            root.powerRun();
        }
    }

    Component {
        id: powerC
        LtopPower {
            backlightMax: 100
        }
    }

    // the model's directory is made by a process at the start: the run waits for it as an hours-long run would have
    property var _p: null
    function powerRun(): void {
        root._p = powerC.createObject(win.contentItem, { stateDir: root.stateDir, backlightFile: root.blFile });
        startLater.start();
    }
    Timer {
        id: startLater
        interval: 500
        onTriggered: root.powerRun2(root._p)
    }
    Timer {
        id: again
        interval: 500
    }
    function powerRun2(p: var): void {
        // battery: an older daemon's tick has no `power`
        root.feed(p, 5, "discharging", {});
        root.check("battery: discharging shows the battery's watts", p.kind === "battery" && p.totalW === p.tick.sensors.battery.watts, { kind: p.kind, w: p.totalW });
        root.check("sampler: the screen is asked for while discharging, every 20 s", p.lumaWanted && p.lumaIntervalMs === 20000, { wanted: p.lumaWanted, ms: p.lumaIntervalMs });
        root.check("lesson: on while the screen is seen", p.lesson === true);
        // locked for two minutes: no still lands
        root._blind = true;
        root.feed(p, 120, "discharging", {});
        root.check("lesson: rests while the screen is not", p.lesson === false && p.lumaWanted, { why: p.lastWhy });
        root._blind = false;
        p.takeLuma(0.3, 1.7e12 + root._w.t * 1000);
        root.check("lesson: goes on with the next still", p.lesson === true);
        // half an hour on battery on every day a lesson is due
        let days = 0;
        for (; days < 40 && p.model.plan.due !== null; days++) {
            root._w.t = Math.max(root._w.t, Math.ceil((p.model.plan.due - 1.7e12) / 1000));
            root._w.gauge = -1;
            root.feed(p, 1800, "discharging", {});
        }
        root.check("estimate: the model learned on battery", hasLearned(p), { n: p.model ? p.model.n : -1, samples: p.model ? p.model.samples : -1, why: p.lastWhy });
        root.check("lesson: they end", p.model.plan.due === null && !p.lesson && !p.lumaWanted && p.lastWhy === "taught", { days: days, plan: p.model.plan });
        // plugged in: charging; the estimate (after the settle of its own short smoothing)
        const ac = root.feed(p, 1200, "charging", {});
        let err = 0, n = 0;
        for (let i = 20; i < ac.length; i++) {
            if (Math.abs(ac[i].truth - ac[i - 20].truth) > 1.5)
                continue;
            err += Math.abs(ac[i].w - ac[i].truth) / ac[i].truth;
            n++;
        }
        root.check("estimate: on AC the kind is estimate and says learned", p.kind === "estimate" && /learned/.test(p.source), { kind: p.kind, source: p.source });
        root.check("estimate: on AC within 6 % of the truth", n > 200 && err / n < 0.06, { meanErrPct: Math.round(err / n * 1000) / 10, n: n });
        root.check("sampler: on AC with ltop closed the screen is not asked for", !p.lumaWanted, { wanted: p.lumaWanted });
        p.open = true;
        root.feed(p, 1, "charging", {});
        root.check("sampler: ltop open on AC asks every 5 s", p.lumaWanted && p.lumaIntervalMs === 5000, { wanted: p.lumaWanted, ms: p.lumaIntervalMs });
        // sensor
        root.feed(p, 1, "charging", { power: { totalW: 42.5, source: "psys" } });
        root.check("sensor: on AC the sensor wins", p.kind === "sensor" && p.totalW === 42.5 && p.source === "psys", { kind: p.kind, w: p.totalW, source: p.source });
        root.feed(p, 1, "discharging", { power: { totalW: 17.25, source: "psys" } });
        root.check("sensor: on battery the sensor wins too", p.kind === "sensor" && p.totalW === 17.25, { kind: p.kind, w: p.totalW });
        root.feed(p, 1, "charging", { power: { totalW: null, source: null } });
        root.check("sensor: a null sensor falls back to the estimate", p.kind === "estimate", { kind: p.kind });
        p.open = false;
        // place: the first one is noted, the next asks for a lesson, on battery alone
        p.place = "kernel 7.3";
        root.feed(p, 2, "discharging", {});
        p.place = "kernel 7.4";
        root.feed(p, 2, "charging", {});
        root.check("place: nothing on AC", !p.lumaWanted && p.model.plan.due === null);
        root.feed(p, 2, "discharging", {});
        root.check("place: a new one brings a lesson back", p.lumaWanted && p.model.plan.due !== null, { plan: p.model.plan });
        // off
        p.estimate = false;
        root.feed(p, 1, "charging", {});
        root.check("off: power.estimate false shows nothing on AC", p.kind === "" && isNaN(p.totalW), { kind: p.kind, w: p.totalW });
        p.estimate = true;
        // state
        const samples = p.model.samples;
        const plan = JSON.stringify(p.model.plan);
        p.flush();
        p.destroy();
        // (the file is written beside this thread)
        again.triggered.connect(() => root.stateRun(samples, plan));
        again.start();
    }
    function hasLearned(p: var): bool {
        return !!p.model && p.model.n >= 60 && p.model.samples > 200;
    }
    function stateRun(samples: int, plan: string): void {
        const q = powerC.createObject(win.contentItem, { stateDir: root.stateDir, backlightFile: root.blFile }) as LtopPower;
        root._w.gauge = -1;
        root.feed(q, 2, "charging", {});
        root.check("state: power-model.json brings the model back", !!q.model && q.model.samples === samples && /learned/.test(q.source),
            { samples: q.model ? q.model.samples : -1, want: samples, source: q.source });
        root.check("state: and its plan", JSON.stringify(q.model.plan) === plan, { plan: q.model.plan });
        q.destroy();
        console.log("LTOP_POWER_PROBE RESULT " + (root.fails === 0 ? "PASS" : "FAIL (" + root.fails + " checks)"));
        Qt.callLater(Qt.quit);
    }

    Timer {
        interval: 200
        running: true
        onTriggered: {
            greyTex.scheduleUpdate();
            greyProbe.judge();
        }
    }
    Timer {
        interval: 60000
        running: true
        onTriggered: {
            console.log("LTOP_POWER_PROBE RESULT FAIL (timeout)");
            Qt.quit();
        }
    }
}
