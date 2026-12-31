.pragma library

// Place.js -- the line of tools/lib/system_place.sh, read (SystemPlace.qml).
//
//   read("BE\t+5050+00420\tEurope/Brussels", "en_US") -> { country: "BE", place: { name: "Brussels", lat: 50.83, lon: 4.33, elevation: null } }
//
// No line (UTC, a zone that was never set): the country of the system's locale, "" when that has none, and Greenwich, where UTC is counted from.

// "+5050", "-0740023": degrees, minutes and, in the long form, seconds
function _degrees(s, wide) {
    var d = Number(s.slice(1, 1 + wide)), m = Number(s.slice(1 + wide, 3 + wide)), sec = Number(s.slice(3 + wide) || 0);
    return Math.round((s[0] === "-" ? -1 : 1) * (d + m / 60 + sec / 3600) * 100) / 100;
}

function read(line, locale) {
    var hit = /^([A-Z]{2})\t([+-]\d{4}(?:\d\d)?)([+-]\d{5}(?:\d\d)?)\t(\S+)/.exec(line || "");
    if (hit === null) {
        var land = /^[a-z]+_([A-Z]{2})\b/.exec(locale || "");
        return { country: land ? land[1] : "", place: { name: "Greenwich", lat: 51.48, lon: 0, elevation: null } };
    }
    return { country: hit[1], place: { name: hit[4].split("/").pop().replace(/_/g, " "), lat: _degrees(hit[2], 2), lon: _degrees(hit[3], 3), elevation: null } };
}

// Roughly where a clock stands, with no process and no file (the lock's copy has no tools): the longitude its hours were made for, and the half
// of the world by the season it sets the clock forward in. Good for the sun's light, not for a forecast.
function byClock(year) {
    const winter = -new Date(year, 0, 1).getTimezoneOffset(), summer = -new Date(year, 6, 1).getTimezoneOffset();
    return { lat: winter > summer ? -35 : 45, lon: Math.min(winter, summer) / 4 };
}
