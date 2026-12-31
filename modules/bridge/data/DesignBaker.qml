import QtQuick
import Quickshell

import "../../common/components"
import "../../common/system"

// =============================================================================
// DesignBaker.qml -- has the pictures of a drawn phone painted (tools/bridge/phone_decor.py, which holds the protocol).
//
//   ask(name, sk, rough)   -> the request's id. `sk` is PhoneDesign.table()'s answer; `rough` for a slider under a hand
//   baked(...)             the seven pictures are <base>_<kind>.png. Only the last request of a name and kind is answered
//   failed(...)            they could not be painted, in words
//   need                   the Python packages that are not installed ([] : none): nothing is painted until they are
//   keep                   the program stays between requests (the editor's: loading numpy takes longer than a rough set)
//
// Otherwise the program runs only while something is asked, so nothing runs in a shell whose pictures are ready.
// =============================================================================
Item {
    id: root
    visible: false

    property bool keep: false
    property string python: "python3"
    property string tool: RepoRoot.dir + "/tools/bridge/phone_decor.py"
    property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/lares/bridge/phones"

    readonly property bool busy: Object.keys(root._out).length > 0
    readonly property var need: root._need

    signal baked(string name, int id, bool rough, string base)
    signal failed(string name, int id, string why)

    function ask(name: string, sk: var, rough: bool): int {
        const id = ++root._id;
        const out = Object.assign({}, root._out);
        out[name + (rough ? "\nrough" : "\nfull")] = { name: name, id: id, sk: sk, rough: rough };
        root._out = out;
        if (stream.running)
            root._send(out[name + (rough ? "\nrough" : "\nfull")]);
        return id;
    }

    property int _id: 0
    property var _out: ({})             // what is asked and not answered: "<name>\n<kind>" -> the request
    property var _need: []

    function _send(req: var): void {
        stream.write(JSON.stringify(req) + "\n");
    }
    function _drop(id: int): var {
        for (const k in root._out) {
            if (root._out[k].id !== id)
                continue;
            const out = Object.assign({}, root._out), req = out[k];
            delete out[k];
            root._out = out;
            return req;
        }
        return null;                    // (a newer request took its place)
    }
    function _line(text: string): void {
        if (text === "")
            return;
        let o = null;
        try {
            o = JSON.parse(text);
        } catch (e) {
            console.warn("DesignBaker: not a line of phone_decor.py: " + text.substring(0, 120));
            return;
        }
        const req = root._drop(o.id === undefined || o.id === null ? -1 : o.id);
        if (o.need !== undefined) {
            root._need = o.need;
            if (req)
                root.failed(req.name, req.id, "it needs the Python packages " + o.need.join(", "));
        } else if (o.error !== undefined) {
            console.warn("DesignBaker: " + o.error);
            if (req)
                root.failed(req.name, req.id, o.error);
        } else if (req) {
            root._need = [];
            root.baked(req.name, req.id, req.rough, o.base);
        }
    }

    SupervisedStream {
        id: stream
        what: "DesignBaker: phone_decor.py"
        stdinEnabled: true
        enabled: root.keep || root.busy
        command: ["setpriv", "--pdeathsig", "TERM", "--", root.python, "-B", root.tool, "--cache", root.cacheDir]
        onLine: text => root._line(text)
    }
    Connections {
        target: stream
        // a program that came (back) up is asked everything that waits
        function onRunningChanged(): void {
            if (stream.running)
                for (const k in root._out)
                    root._send(root._out[k]);
        }
    }
}
