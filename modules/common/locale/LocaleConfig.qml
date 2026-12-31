pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "../components"
import "../system"
import "../components/JsonComments.js" as JsonComments
import "Notation.js" as N
import "."

// =============================================================================
// LocaleConfig.qml -- how times and dates are written: `config/locale.jsonc` (or the older places ConfigFile still reads), else its example
// (.examples/locale.jsonc), else, for a format that is null, empty or not there, the SYSTEM (LC_TIME, by way of Qt.locale()).
//
//   { "timeFormat": "HH:mm", "dateFormat": "dddd d MMMM" }         Qt's formats (Qt.formatDateTime)
//
// The two formats are printed as they are by the lock only. What everything else needs of them is `style` (Notation.js): 12 or 24 hours, a
// leading zero, the sign between the figures, the day or the month first. The one reader is the singleton Notation; an instance of its own
// is a probe's.
//
// TWO ConfigFiles, each on its own static path: a FileView loads synchronously on its FIRST path only, so one view repointed from locale.jsonc
// to the example would hand back the previous file's bytes. Both watch their file: an edit is picked up without a restart.
// =============================================================================
Item {
    id: root

    visible: false

    property string path: RepoRoot.dir + "/config/locale.jsonc"
    property string examplePath: RepoRoot.dir + "/.examples/locale.jsonc"

    // What the file says, "" where it says nothing.
    readonly property string timeFormat: root._pick("timeFormat")
    readonly property string _date: root._pick("dateFormat")

    // The system's: only its notation is taken, not its words.
    readonly property var _system: {
        const l = Qt.locale();
        return { time: l.timeFormat(Locale.ShortFormat), date: l.dateFormat(Locale.LongFormat), firstDay: l.firstDayOfWeek };
    }
    readonly property var style: N.fromFormats(root.timeFormat || root._system.time, root._date || root._system.date)
    readonly property string dateFormat: root._date || (root.style.monthFirst ? "dddd, MMMM d" : "dddd d MMMM")
    // The day a week starts on, 0 = Sunday.
    readonly property int firstDay: root._system.firstDay % 7

    // Which file answered: "user", "example" or "defaults" (a probe reads it).
    readonly property string source: root._user ? "user" : (root._example ? "example" : "defaults")

    property var _user: null
    property var _example: null

    function _parse(text) {
        try {
            const o = JSON.parse(JsonComments.strip(text));
            return o !== null && typeof o === "object" && !Array.isArray(o) ? o : null;
        } catch (e) {
            return null;
        }
    }
    function _pick(key) {
        for (const o of [root._user, root._example]) {
            if (o && typeof o[key] === "string" && o[key].length > 0)
                return o[key];
        }
        return "";
    }

    ConfigFile {
        id: userFile
        path: root.path
        onLoaded: root._user = root._parse(userFile.text())
        onLoadFailed: root._user = null
    }
    ConfigFile {
        id: exampleFile
        path: root.examplePath
        onLoaded: root._example = root._parse(exampleFile.text())
        onLoadFailed: root._example = null
    }
    // blockLoading reads at the first assignment, before the handlers exist:
    // take what is there now.
    Component.onCompleted: {
        root._user = root._parse(userFile.text());
        root._example = root._parse(exampleFile.text());
    }
}
