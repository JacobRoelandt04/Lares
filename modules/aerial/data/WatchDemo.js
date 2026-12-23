.pragma library

// =============================================================================
// WatchDemo.js -- a made-up network watch for the mock and the mockups: the lines lares-netwatch would have written (docs/aerial.md "The
// network watch"), a function of (scenario, startMs, nowMs), so a scene is the same every time.
//
//   records(scenario, startMs, nowMs, plannedMs)  -> [record]; the run is over (a `summary` line) once nowMs passes start + plannedMs
//   scenario: "clean" (no fault) | "faults" (the router's DNS drops twice, one gateway slowdown, the link roams) | "isp" (the line goes)
// =============================================================================

var PERIOD_MS = { link: 2000, gateway: 1000, rdns: 5000, pdns: 5000, net: 5000 };
var MIN = 60000;

// [layer, fromMinute, toMinute, state] windows per scenario
var PLAN = {
    clean: [],
    faults: [["rdns", 12, 14.2, "fail"], ["rdns", 31, 31.8, "fail"], ["gateway", 22, 23, "slow"], ["link", 40, 40.4, "fail"], ["gateway", 40, 40.4, "fail"],
            ["rdns", 40, 40.4, "fail"], ["pdns", 40, 40.4, "fail"], ["net", 40, 40.4, "fail"]],
    isp: [["rdns", 20, 26, "fail"], ["pdns", 20, 26, "fail"], ["net", 20, 26, "fail"]]
};
var VERDICT = {
    clean: { verdict: "clean", headline: "No fault", words: "No fault in {dur}." },
    faults: { verdict: "routerdns", headline: "The router's DNS", words: "The router's DNS: it stopped answering while the gateway and the public DNS were fine (2 of 3 faults, 3 min). Also Wi-Fi (1)." },
    isp: { verdict: "isp", headline: "The internet line", words: "The internet line: the router answered but nothing beyond it did (1 of 1 fault, 6 min)." }
};

function noise(i, k) {
    var x = Math.sin(i * 12.9898 + k * 78.233) * 43758.5453;
    return x - Math.floor(x);
}

function state(plan, layer, minute) {
    var s = "ok";
    for (var i = 0; i < plan.length; i++)
        if (plan[i][0] === layer && minute >= plan[i][1] && minute < plan[i][2])
            s = plan[i][3] === "fail" ? "fail" : (s === "fail" ? s : "slow");
    return s;
}

function records(scenario, startMs, nowMs, plannedMs) {
    var plan = PLAN[scenario] || [], out = [];
    var end = plannedMs > 0 ? startMs + plannedMs : nowMs, upTo = Math.min(nowMs, end), layers = ["link", "gateway", "rdns", "pdns", "net"];
    out.push({ t: "header", v: 1, tool: "lares-netwatch", startMs: startMs, plannedMs: plannedMs, config: {}, iface: "wlan0", type: "wifi", vpn: false });
    var base = { link: -58, gateway: 4, rdns: 14, pdns: 28, net: 31 };
    var thin = Math.min(2, Math.max(1, Math.floor((upTo - startMs) / 3600000 / 0.2)));        // keep a long run's demo small: one sample in `thin`
    for (var li = 0; li < layers.length; li++) {
        var l = layers[li], per = PERIOD_MS[l] * thin;
        for (var ms = startMs, i = 0; ms <= upTo; ms += per, i++) {
            var st = state(plan, l, (ms - startMs) / MIN), v = base[l] + (l === "link" ? Math.round(noise(i, li) * 6 - 3) : Math.round(noise(i, li) * base[l] * 0.6 * 10) / 10);
            var line = { t: "s", ms: ms, l: l, st: st };
            if (st !== "fail")
                line.v = st === "slow" ? v * 9 : v;
            out.push(line);
        }
    }
    // the fault lines, in time order of their start; one per window of a layer
    var faults = [];
    for (var p = 0; p < plan.length; p++) {
        var a = startMs + plan[p][1] * MIN, b = startMs + plan[p][2] * MIN;
        if (a > upTo)
            continue;
        faults.push({ t: "fault", open: false, l: plan[p][0], startMs: a, endMs: Math.min(b, upTo), durMs: Math.min(b, upTo) - a, kind: plan[p][3], ongoing: b > upTo });
    }
    for (var f = 0; f < faults.length; f++)
        out.push(faults[f].ongoing ? { t: "fault", open: true, l: faults[f].l, startMs: faults[f].startMs, kind: faults[f].kind } : faults[f]);
    if (scenario === "faults" && upTo > startMs + 40 * MIN)
        out.push({ t: "event", ms: startMs + 40 * MIN, kind: "roam" });
    if (plannedMs > 0 && nowMs >= end) {
        var v = VERDICT[scenario] || VERDICT.clean, d = plannedMs / MIN;
        out.push({ t: "summary", endMs: end, reason: "done", durationMs: plannedMs, layers: {}, faults: [],
                   verdict: { verdict: v.verdict, headline: v.headline, words: v.words.replace("{dur}", d >= 60 ? (d / 60) + " h" : d + " min"), dominant: v.verdict, evidence: {} } });
    }
    return out;
}
