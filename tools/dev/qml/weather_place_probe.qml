pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import "modules/weather/data"
import "modules/weather/data/WeatherModel.js" as WM

// weather_place_probe -- the real WeatherService on New York, then Brussels, for tools/dev/weather_place_probe.sh. With WP_ZONE it has no config
// file, and a geoclue that answers nothing: the place is the city of the system's time zone.
Scope {
    id: root
    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, saw: string): void {
        root.checks++;
        if (!ok) root.fails++;
        console.log("WP " + (ok ? "ok   " : "FAIL ") + name + (ok ? "" : ": " + saw));
    }
    readonly property string zone: Quickshell.env("WP_ZONE") ?? ""
    WeatherService {
        id: svc
        locationClient: root.zone !== "" ? "/bin/false" : ""
    }
    // October's window, asked in winter: the change of 1 November is in it
    OpenMeteoSource { id: src }
    FileView {
        id: asked
        path: Quickshell.env("WP_LOG")
        blockLoading: true
        watchChanges: false
    }
    function urls(): var {
        asked.reload();
        asked.waitForJob();
        return asked.text().split("\n").filter(u => u !== "");
    }
    function time(ms: real): string { return WM.format({}, svc.model.zone).time(ms); }

    property int at: 0
    property double since: Date.now()
    readonly property var steps: root.zone !== "" ? root.zoneSteps : root.placeSteps
    readonly property var zoneSteps: [
        [() => svc.model !== null, () => {
            const l = svc.model.location, u = root.urls();
            root.check("zone.name", l.name === root.zone && l.source === "zone", l.name + ", " + l.source);
            const units = ["temperature", "wind", "speed", "pressure", "precipitation", "distance"].map(k => svc.config.units[k]).join(" ");
            root.check("zone.units", units === Quickshell.env("WP_UNITS"), units);
            root.check("zone.lists", svc.config.locations.length === 0 && svc.locations.length === 1, svc.locations.length + " places");
            root.check("zone.first", u.length > 0 && u.filter(x => x.indexOf("open-meteo") >= 0).every(x => x.indexOf(root.zone === "New York" ? "latitude=40.71" : "latitude=51.48") >= 0), u.join(" "));
        }]
    ]
    readonly property var placeSteps: [
        [() => svc.model !== null && svc.model.location.name === "New York", () => {
            root.check("ny.sunrise", root.time(svc.model.daily[0].sunriseMs) === "07:17" || root.time(svc.model.daily[0].sunriseMs) === "08:17", root.time(svc.model.daily[0].sunriseMs));
            root.check("ny.today", svc.model.daily[0].isToday && root.time(svc.model.daily[0].dateMs) === "00:00", root.time(svc.model.daily[0].dateMs));
        }],
        [() => svc.model.warnings.length > 0 || Date.now() - root.since > 5000, () => {
            const w = svc.model.warnings;
            root.check("ny.warning", w.length === 1 && w[0].level === 2 && w[0].title === "Winter Storm Warning", JSON.stringify(w));
            root.check("ny.point", root.urls().some(x => x.indexOf("api.weather.gov/alerts/active?point=40.71,-74.01") >= 0), root.urls().join(" "));
        }],
        [() => Date.now() - root.since > 1500, () => {
            const u = root.urls();
            root.check("ny.nokmi", u.every(x => x.indexOf("meteo.be") < 0), "KMI was asked");
            root.check("ny.index", svc.model.aqIndex === "eaqi" && u.every(x => x.indexOf("irceline") < 0), svc.model.aqIndex);
            svc.selectLocation(1);
        }],
        [() => svc.model !== null && svc.model.location.name === "Brussels", () => {
            root.check("be.sunrise", root.time(svc.model.daily[0].sunriseMs) === "08:43" || root.time(svc.model.daily[0].sunriseMs) === "09:43", root.time(svc.model.daily[0].sunriseMs));
            root.check("be.index", svc.model.aqIndex === "belaqi", svc.model.aqIndex);
        }],
        [() => Date.now() - root.since > 1500, () => {
            const u = root.urls();
            root.check("be.kmi", u.some(x => x.indexOf("app.meteo.be") >= 0 && x.indexOf("lat=50.85") >= 0), "KMI was not asked");
            root.check("be.once", !u.some(x => x.indexOf("meteoalarm") >= 0) && svc.model.warnings.length === 0, "MeteoAlarm was asked too, or New York's warning stayed");
            root.check("be.irceline", u.some(x => x.indexOf("irceline") >= 0), "IRCEL was not asked");
            src._askZone({ timezone: "America/New_York", utc_offset_seconds: root.nyNow(), daily: { time: ["2025-10-28"] } });
        }],
        [() => src.forecast !== null, () => {
            const z = src.forecast.zone_offsets;
            root.check("steps", root.nyNow() === -18000 ? z === "1761627600000:-14400 1762063200000:-18000" : z === "0:-14400", z);
            src.stop();
            src._askZone({ timezone: "Nowhere/Land", utc_offset_seconds: 5400, daily: { time: ["2025-10-28"] } });
            src.forecast = null;
        }],
        [() => src.forecast !== null, () => root.check("unknown", src.forecast.zone_offsets === "0:5400", src.forecast.zone_offsets)]
    ]
    function nyNow(): int { return svc.config && root._ny !== 0 ? root._ny : -18000; }
    property int _ny: 0
    Connections {
        target: svc
        function onUpdated() {
            if (svc.model && svc.model.location.name === "New York" && svc.model.zone !== "")
                root._ny = WM.offsetAt(Date.now(), svc.model.zone);
        }
    }
    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            const s = root.steps[root.at], ok = s[0]();
            if (!ok && Date.now() - root.since < 6000) return;
            if (ok) s[1](); else root.check("step" + root.at, false, "it never came: " + svc.lastError);
            root.at++;
            root.since = Date.now();
            if (!ok || root.at === root.steps.length) {
                console.log("WEATHER_PLACE RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + root.checks + " checks)");
                Qt.quit();
            }
        }
    }
}
