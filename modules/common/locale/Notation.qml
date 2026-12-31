pragma Singleton

import QtQuick
import Quickshell

import "Notation.js" as N

// Notation.qml -- how THIS user's times and dates are written: config/locale.jsonc, else the system (LocaleConfig). Every module writes a time
// through it; a library file is handed `style`. Read inside a binding, a change of the file reaches the text at once. What each writes: Notation.js.
Singleton {
    id: root

    readonly property var style: own.style
    readonly property string dateFormat: own.dateFormat
    readonly property int firstDay: own.firstDay
    readonly property string source: own.source

    function text(at: var, pattern: string): string {
        return N.text(at, pattern, own.style);
    }
    function clock(h: int, m: int): string {
        return N.clock(h, m, own.style);
    }
    function hour(h: int): string {
        return N.hour(h, own.style);
    }
    function day(d: int, month: int): string {
        return N.day(d, month, own.style);
    }
    // The time without am / pm: a clock that is looked at now.
    function figures(at: var): string {
        const d = new Date(at);
        return N.figures(d.getHours(), d.getMinutes(), own.style);
    }
    // The lock's face: the file's own format to the letter, else the figures.
    function face(at: var): string {
        return own.timeFormat !== "" ? Qt.formatDateTime(new Date(at), own.timeFormat) : root.figures(at);
    }

    LocaleConfig {
        id: own
    }
}
