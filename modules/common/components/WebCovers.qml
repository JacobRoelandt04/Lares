pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "../system"

// =============================================================================
// WebCovers.qml -- the cover of a song whose player gives only an address for it (Spotify): fetched once, kept as a file.
//
//   coverFor(address)   its file's url, or "" (reads only)
//   coming(address)     asks for it when nobody has; true while it is on its way
//   resolved(address)   it is here, or it will not come (coverFor says which)
//
// `allowed` false (player.jsonc others.webCovers): nothing is ever fetched, and what is in the cache is not shown either.
//
// WHAT COMES BACK IS SOMEBODY ELSE'S. The address is any program's word, so: http and https only, also after a redirect, `maxBytes` and
// `seconds` at most, no ~/.curlrc, and the first bytes must be a picture's or nothing is kept. The file is named after the address's hash;
// the cache keeps the `keep` last used.
// =============================================================================
Item {
    id: root

    property bool allowed: true
    property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || ((Quickshell.env("HOME") || "") + "/.cache")) + "/lares/web-covers"
    property int maxBytes: 10000000
    property int seconds: 15
    property int keep: 200
    // A cover that did not come is asked for again after this long (the network was away).
    property int retryMs: 60000

    signal resolved(string address)

    // address -> { url, at, asked }: url "" with asked = on its way; "" without = it did not come, at `at`
    property var _known: ({})

    function coverFor(address: string): string {
        const k = root._known[address];
        return root.allowed && k ? k.url : "";
    }
    function coming(address: string): bool {
        if (!root.allowed || !/^https?:\/\//i.test(address))
            return false;
        const k = root._known[address];
        if (k && (k.asked || k.url !== "" || Date.now() - k.at < root.retryMs))
            return k.asked;
        root._known[address] = { url: "", at: Date.now(), asked: true };
        // the newest first: the song that plays now, not the one skipped a moment ago
        lane.run(["sh", "-c", root._script, "sh", address, root.cacheDir, Qt.md5(address), String(root.maxBytes), String(root.seconds), String(root.keep)], r => {
            const name = r.code === 0 ? r.out.trim() : "";
            root._known[address] = { url: name !== "" ? "file://" + encodeURI(root.cacheDir + "/" + name).replace(/#/g, "%23").replace(/\?/g, "%3F") : "", at: Date.now(), asked: false };
            root.resolved(address);
        }, true);
        return true;
    }

    // $1 address, $2 directory, $3 hash, $4 bytes, $5 seconds, $6 how many are kept. Prints the file's name.
    readonly property string _script:
        'mkdir -p "$2" || exit 1; cd "$2" || exit 1\n'
        + 'for f in "$3".jpg "$3".png "$3".webp "$3".gif; do [ -s "$f" ] && { touch "$f"; printf %s "$f"; exit 0; }; done\n'
        + 'curl -q -g -sSfL --proto =http,https --proto-redir =http,https --max-redirs 3 --max-filesize "$4" --max-time "$5" -o "$3.part" --url "$1" || { rm -f "$3.part"; exit 1; }\n'
        + 'case "$(od -An -tx1 -N12 "$3.part" | tr -d " \\n")" in\n'
        + '    ffd8ff*) e=jpg ;; 89504e47*) e=png ;; 47494638*) e=gif ;; 52494646????????57454250) e=webp ;; *) rm -f "$3.part"; exit 1 ;;\n'
        + 'esac\n'
        + '[ "$(stat -c %s "$3.part")" -le "$4" ] || { rm -f "$3.part"; exit 1; }\n'
        + 'mv -f "$3.part" "$3.$e" && printf %s "$3.$e"\n'
        + 'ls -1t | tail -n +"$(($6 + 1))" | while read -r f; do rm -f "./$f"; done\n'
        + 'exit 0'

    ProcLane {
        id: lane
        timeoutMs: (root.seconds + 5) * 1000
    }
}
