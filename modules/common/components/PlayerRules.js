.pragma library

// PlayerRules.js -- what PlayerChoice decides with: what a player on the bus IS (a browser, a second name of one we have), what it is called,
// and whose turn on the record it is. Pure; tools/dev/player_rules_cases.js.

var PREFIX = "org.mpris.MediaPlayer2.";

// The words a browser goes by, as a bus name, a desktop id or an identity ("Mozilla Firefox").
var BROWSERS = ["firefox", "chromium", "chrome", "brave", "vivaldi", "opera", "edge", "msedge", "librewolf", "waterfox", "floorp", "zen", "mullvad",
    "epiphany", "falkon", "qutebrowser", "konqueror", "thorium", "helium", "plasma-browser-integration"];

function busName(dbusName) {
    var s = String(dbusName || "");
    return s.indexOf(PREFIX) === 0 ? s.substring(PREFIX.length) : s;
}

function _words(s) {
    return String(s || "").toLowerCase().split(/[^a-z0-9-]+/).filter(function (w) { return w !== ""; });
}
function _namesBrowser(s) {
    var w = _words(s);
    // "google-chrome-stable" is one word with its dashes, and three without them
    var all = w.concat(String(s || "").toLowerCase().split(/[^a-z0-9]+/));
    return all.some(function (x) { return BROWSERS.indexOf(x) >= 0; });
}

// "browser" | "echo" (another name of a player that is here already) | "app". `f`: { bus, desktopEntry, identity, categories }.
//
// THE ORDER. Firefox and its forks all sit at firefox.instance_*, nothing else does. A program built on Electron sits at chromium.instance*
// beside Chromium itself: there only its own name tells the two apart. The desktop entry's category knows a browser whose name nobody listed.
function kindOf(f) {
    var bus = busName(f.bus).toLowerCase();
    // playerctld repeats whichever player was last used; the three others are mpd, said over again by a bridge
    if (/^(playerctld|mpd|mpdris2?|mpd-mpris)(\.|$)/.test(bus))
        return "echo";
    if (/^firefox(\.|$)/.test(bus) || bus.indexOf("plasma-browser-integration") === 0)
        return "browser";
    if ((f.categories || []).indexOf("WebBrowser") >= 0)
        return "browser";
    if (/^chromium\.instance/.test(bus) && f.identity)
        return _namesBrowser(f.identity) ? "browser" : "app";
    return _namesBrowser(bus.split(".")[0]) || _namesBrowser(f.desktopEntry) || _namesBrowser(f.identity) ? "browser" : "app";
}

// VLC is on the bus twice: as vlc and as vlc.instance<pid>, one program. The plain name goes to its first window; every window has the other.
// Nobody else does this (a second mpv is mpv.instance<pid> because the plain name is taken: two programs).
function twin(bus, buses) {
    return busName(bus) === "vlc" && buses.some(function (b) { return busName(b).indexOf("vlc.instance") === 0; });
}

// Named in player.jsonc's others.ignore: any of the player's names holds the word ("kdeconnect" is kdeconnect.mpris_000001).
function ignored(f, words) {
    var hay = [busName(f.bus), f.desktopEntry, f.identity].join("\n").toLowerCase();
    return (words || []).some(function (w) { return String(w).trim() !== "" && hay.indexOf(String(w).trim().toLowerCase()) >= 0; });
}

// The words its sound may be found under in PipeWire, best first.
function streamWords(f) {
    var out = [];
    [f.desktopEntry, busName(f.bus).split(".")[0], f.identity].forEach(function (s) {
        var w = String(s || "").toLowerCase();
        if (w.length > 2 && out.indexOf(w) < 0)
            out.push(w);
    });
    return out;
}

// A title for a file that carries none: its name.
function titleOf(title, url) {
    if (String(title || "") !== "")
        return String(title);
    var s = String(url || "").split(/[?#]/)[0].replace(/\/+$/, "");
    s = s.substring(s.lastIndexOf("/") + 1);
    try {
        s = decodeURIComponent(s);
    } catch (e) {}
    var d = s.lastIndexOf(".");
    return d > 0 ? s.substring(0, d) : s;
}

function _text(v) {
    if (v === undefined || v === null)
        return "";
    return typeof v === "string" ? v : typeof v.length === "number" ? (v.length > 0 ? String(v[0]) : "") : String(v);
}

// A song in MpdService's shape, or null when the player names none. `m` is the raw metadata: Quickshell's own trackAlbumArtist is empty for a list.
// `recordKey` is which record it is on (AudioPlayerPopup._keyOf): a song that names no album is a single, a record of its own.
function songOf(m, id, name) {
    m = m || {};
    var url = _text(m["xesam:url"]);
    var title = titleOf(_text(m["xesam:title"]), url);
    if (title === "")
        return null;
    var artists = m["xesam:artist"];
    var artist = !artists ? "" : typeof artists === "string" ? artists : Array.prototype.slice.call(artists).join(", ");
    var album = _text(m["xesam:album"]);
    var albumArtist = _text(m["xesam:albumArtist"]) || _text(artists);
    var us = Number(m["mpris:length"]);
    return {
        id: id, pos: 0, file: "mpris:" + name + ":" + id,
        title: title, artist: artist, albumArtist: albumArtist, album: album,
        track: Number(m["xesam:trackNumber"]) || 0, disc: Number(m["xesam:discNumber"]) || 0, date: "", genre: "",
        duration: us > 0 ? us / 1e6 : 0, format: "", lastModified: 0,
        art: _text(m["mpris:artUrl"]), coverUrl: "",
        recordKey: album !== "" ? "" : name + "\n" + artist + "\n" + title
    };
}
// The same song said again (a cover or a length that came later)? Never by the track id alone: Jellyfin keeps one for all.
function sameSong(a, b) {
    return !!a && !!b && a.title === b.title && a.artist === b.artist && a.album === b.album;
}

// WHOSE TURN IT IS. `list` holds every player that may have the record, mpd first when it is there:
//   { id, inPlay: it has a song, playing or paused; playing; since: the order in which players began to play (0 never) }
// `now` is who has it, `pick` the one the hand chose ({ id, at }: at = the order's count at that moment) or null.
//
//   1  who has it and plays, keeps it, also when a second one starts
//   2  who the hand chose keeps it, playing or not, until another one BEGINS to play after that
//   3  else the one that plays, the last to begin first
//   4  else who has it, as long as it has a song (mpd: as long as it is there)
//   5  else one with a song, mpd before the others; else mpd; else nobody
function choose(list, now, pick) {
    var by = {};
    list.forEach(function (p) { by[p.id] = p; });
    var here = by[now];
    var stays = function (p) { return !!p && (p.inPlay || p.id === "mpd"); };
    if (here && here.playing)
        return now;
    var chosen = pick && stays(by[pick.id]) ? pick : null;
    var starts = list.filter(function (p) { return p.playing && (!chosen || p.id === chosen.id || p.since > chosen.at); });
    starts.sort(function (a, b) { return b.since - a.since; });
    if (starts.length > 0)
        return starts[0].id;
    if (chosen)
        return chosen.id;
    if (stays(here))
        return now;
    var songs = list.filter(function (p) { return p.inPlay; });
    return songs.length > 0 ? songs[0].id : by.mpd ? "mpd" : "";
}
