// node tools/dev/player_rules_cases.js -- PlayerRules.js: what a player on the bus is, its song, and whose turn on the record it is
const fs = require("fs");
const src = fs.readFileSync(__dirname + "/../../modules/common/components/PlayerRules.js", "utf8").replace(/^\.pragma library/m, "");
const R = new Function(src + "; return { kindOf, ignored, streamWords, songOf, sameSong, titleOf, choose, twin };")();
let fails = 0, n = 0;
const ck = (name, got, want) => {
    const ok = JSON.stringify(got) === JSON.stringify(want);
    n++;
    if (!ok) fails++;
    console.log("PLAYERRULES " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  got " + JSON.stringify(got) + " want " + JSON.stringify(want)));
};
const B = "org.mpris.MediaPlayer2.";
const kind = (bus, identity, desktopEntry, categories) => R.kindOf({ bus: B + bus, identity: identity || "", desktopEntry: desktopEntry || "", categories: categories || [] });
ck("apps", [kind("spotify", "Spotify", "spotify", ["Audio", "Music", "Player", "AudioVideo"]), kind("vlc", "VLC media player", "vlc"), kind("mpv", "mpv", "mpv"),
    kind("strawberry", "Strawberry", "org.strawberrymusicplayer.strawberry"), kind("kdeconnect.mpris_000001", "Spotify - Phone")], ["app", "app", "app", "app", "app"]);
ck("browsers by their bus name", [kind("firefox.instance_1_42", "Mozilla Firefox", "firefox"), kind("firefox.instance_1_9", "Zen", "zen"), kind("chromium.instance77", "Chromium"),
    kind("chromium.instance77", "Google Chrome"), kind("brave.instance4", "Brave"), kind("vivaldi.instance4", "Vivaldi"), kind("plasma-browser-integration", "Mozilla Firefox")],
    ["browser", "browser", "browser", "browser", "browser", "browser", "browser"]);
ck("chromium's name with nothing said about itself is a browser", kind("chromium.instance77"), "browser");
ck("a program built on Electron is an app, at chromium's bus name", [kind("chromium.instance9", "TIDAL Hi-Fi"), kind("chromium.instance9", "YouTube Music")], ["app", "app"]);
ck("a browser nobody listed, by its desktop entry", kind("newbrowser.instance1", "New", "new", ["Network", "WebBrowser"]), "browser");
ck("a word inside another is no browser", [kind("zenmusic", "ZenMusic"), kind("operator", "Operator")], ["app", "app"]);
ck("other names of a player that is here", [kind("playerctld"), kind("mpd"), kind("mpd.instance1"), kind("mpDris2"), kind("mpdevil", "mpdevil")], ["echo", "echo", "echo", "echo", "app"]);
ck("VLC's two names are one program, mpv's are two", [R.twin("vlc", ["vlc", "vlc.instance7"]), R.twin("vlc.instance7", ["vlc", "vlc.instance7"]), R.twin("vlc", ["vlc", "spotify"]), R.twin("mpv", ["mpv", "mpv.instance7"])], [true, false, false, false]);
const F = { bus: B + "kdeconnect.mpris_000001", identity: "Spotify - Phone", desktopEntry: "" };
ck("ignore: any of its names, any case, an empty word ignores nobody", [R.ignored(F, ["kdeconnect"]), R.ignored(F, ["PHONE"]), R.ignored(F, ["", " "]), R.ignored(F, []), R.ignored(F, ["vlc"])], [true, true, false, false, false]);
ck("where its sound is", R.streamWords({ bus: B + "vlc.instance12", identity: "VLC media player", desktopEntry: "vlc" }), ["vlc", "vlc media player"]);
const meta = { "xesam:title": "Told", "xesam:artist": ["A", "B"], "xesam:album": "Blurred", "xesam:albumArtist": ["A"], "mpris:length": 215000000, "xesam:trackNumber": 4, "mpris:artUrl": "https://x/y" };
const s = R.songOf(meta, 7, "spotify");
ck("a song in mpd's shape", [s.id, s.title, s.artist, s.albumArtist, s.album, s.duration, s.track, s.art, s.recordKey, s.coverUrl], [7, "Told", "A, B", "A", "Blurred", 215, 4, "https://x/y", "", ""]);
ck("without an album artist it is the first artist", R.songOf({ "xesam:title": "T", "xesam:artist": ["A", "B"], "xesam:album": "L" }, 1, "x").albumArtist, "A");
ck("a single is a record of its own", R.songOf({ "xesam:title": "T", "xesam:artist": ["A"] }, 1, "vlc").recordKey, "vlc\nA\nT");
ck("no title: the file's name; nothing at all: no song", [R.songOf({ "xesam:url": "file:///m/My%20Song.v2.ogg" }, 1, "vlc").title, R.songOf({}, 1, "vlc"), R.songOf(null, 1, "vlc"), R.titleOf("", "file:///m/50%.ogg")],
    ["My Song.v2", null, null, "50%"]);
ck("a stream without a length", R.songOf({ "xesam:title": "T", "mpris:length": -1 }, 1, "x").duration, 0);
ck("the same song with its cover come later; another song under one id", [R.sameSong(s, R.songOf(Object.assign({}, meta, { "mpris:artUrl": "" }), 8, "spotify")), R.sameSong(s, R.songOf(Object.assign({}, meta, { "xesam:title": "U" }), 7, "spotify"))], [true, false]);

const P = (id, state, since) => ({ id: id, inPlay: state !== "stop", playing: state === "play", since: since || 0 });
const c = R.choose;
ck("mpd alone", [c([P("mpd", "stop")], "", null), c([P("mpd", "play", 1)], "mpd", null)], ["mpd", "mpd"]);
ck("nobody at all", c([], "mpd", null), "");
ck("mpd paused in a song, spotify begins: spotify", c([P("mpd", "pause", 1), P("s", "play", 2)], "mpd", null), "s");
ck("who plays keeps it when a second one begins", [c([P("mpd", "play", 1), P("s", "play", 2)], "mpd", null), c([P("mpd", "play", 3), P("s", "play", 2)], "s", null)], ["mpd", "s"]);
ck("it stops and another plays: that one", c([P("mpd", "pause", 1), P("s", "play", 2), P("v", "pause", 3)], "mpd", null), "s");
ck("everybody is quiet: it stays where it was", [c([P("mpd", "pause", 1), P("s", "pause", 2)], "s", null), c([P("mpd", "stop"), P("s", "pause", 2)], "mpd", null)], ["s", "mpd"]);
ck("who had it is gone or has no song: one with a song, mpd first, else mpd", [c([P("mpd", "pause", 1), P("v", "pause", 2)], "s", null), c([P("mpd", "stop"), P("v", "pause", 2)], "s", null), c([P("mpd", "stop"), P("s", "stop", 2)], "s", null)], ["mpd", "v", "mpd"]);
ck("two play and nobody has it: the last to begin", c([P("mpd", "play", 1), P("s", "play", 2)], "", null), "s");
ck("the hand: a paused player over one that plays", c([P("mpd", "pause", 1), P("s", "play", 2)], "mpd", { id: "mpd", at: 2 }), "mpd");
ck("the hand holds until another BEGINS", c([P("mpd", "pause", 1), P("s", "play", 2), P("v", "play", 3)], "mpd", { id: "mpd", at: 2 }), "v");
ck("the hand's player gone: the rule again", c([P("mpd", "pause", 1), P("s", "play", 2)], "v", { id: "v", at: 2 }), "s");
ck("mpd chosen though it is stopped", c([P("mpd", "stop"), P("s", "pause", 2)], "mpd", { id: "mpd", at: 2 }), "mpd");
ck("no mpd: the one with a song", c([P("s", "pause", 0)], "mpd", null), "s");
console.log("PLAYERRULES RESULT " + (fails === 0 ? "PASS" : "FAIL") + " (" + (n - fails) + "/" + n + ")");
process.exit(fails === 0 ? 0 : 1);
