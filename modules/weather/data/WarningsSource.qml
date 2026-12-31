pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io
import "../../common/system"

// =============================================================================
// WarningsSource.qml -- the official warnings for one place, for every country
// (Belgium's come with KMI's bundle, KmiSource).
//
// tools/weather/weather_warnings.py asks: MeteoAlarm in Europe, the US weather
// service, the WMO elsewhere; the place's time zone says which. It runs beside
// the shell because one country's feed is a megabyte of XML. It writes its
// answer to $XDG_CACHE_HOME/lares/weather/warnings-<lat>_<lon>.json, which is
// read here once per place, stale-first; what is over by now WeatherModel
// leaves out. A failure keeps what there is and asks again after retryMs.
// =============================================================================
Item {
    id: root

    // ---- Inputs ------------------------------------------------------------
    property var lat: null
    property var lon: null
    property string zone: ""               // the place's, "" until the forecast has named it
    property bool wanted: true
    property string cacheDir: ""
    property int everyMs: 15 * 60000
    property int retryMs: 2 * 60000
    // MeteoAlarm hands out a whole country at a time, up to a megabyte, and warns hours ahead
    readonly property int countryEveryMs: 30 * 60000

    // ---- Outputs -----------------------------------------------------------
    property var warnings: []              // WeatherModel's `warnings`
    property string lastError: ""

    readonly property string place:
        root.wanted && root.zone !== "" && root.lat !== null && root.lon !== null ? root.lat + "_" + root.lon : ""

    property var _view: null

    onPlaceChanged: root._activate()
    Component.onCompleted: root._activate()

    Component {
        id: cacheComp
        FileView {
            id: cv
            preload: true
            watchChanges: false
            printErrors: false
            onLoaded: if (cv === root._view) root._cacheRead(text())
            onLoadFailed: if (cv === root._view) root.refresh()
        }
    }

    function _activate(): void {
        timer.stop();
        lane.cancel();
        if (root._view) root._view.destroy();
        root._view = null;
        root.warnings = [];
        root.lastError = "";
        if (root.place !== "")
            root._view = cacheComp.createObject(root, { path: root.cacheDir + "/warnings-" + root.place + ".json" });
    }

    function _cacheRead(text: string): void {
        let c = null;
        try { c = JSON.parse(text); } catch (e) { c = null; }
        if (!c || typeof c.savedAtMs !== "number" || !Array.isArray(c.warnings)) { root.refresh(); return; }
        root.warnings = c.warnings;
        root._schedule(c.savedAtMs + root._every(c.source) - Date.now());
    }

    function _every(source: string): int {
        return source === "meteoalarm" ? Math.max(root.everyMs, root.countryEveryMs) : root.everyMs;
    }
    function _schedule(delayMs: real): void {
        timer.interval = Math.max(0, Math.floor(delayMs));
        timer.restart();
    }
    function refresh(): void { if (root.place !== "") root._schedule(0); }

    Timer { id: timer; onTriggered: root._ask() }
    ProcLane { id: lane; timeoutMs: 120000 }

    function _ask(): void {
        if (root.place === "" || lane.busy) return;
        lane.run(["python3", "-I", RepoRoot.dir + "/tools/weather/weather_warnings.py", root.zone, String(root.lat), String(root.lon),
                  root.cacheDir + "/warnings-" + root.place + ".json"], r => {
            let a = null;
            try { a = JSON.parse(r.out); } catch (e) { a = null; }
            if (r.code !== 0 || !a) {
                root.lastError = "warnings: " + (r.err.trim().split("\n").pop() || "no answer");
                root._schedule(root.retryMs);
                return;
            }
            root.lastError = "";
            root.warnings = a.warnings;
            root._schedule(root._every(a.source));
        });
    }
}
