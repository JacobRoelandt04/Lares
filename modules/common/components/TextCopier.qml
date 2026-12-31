import QtQuick
import Quickshell
import Quickshell.Io

// =============================================================================
// TextCopier.qml -- puts a text on the clipboard through `wl-copy`'s STDIN, one after another, and says when the clipboard holds it.
//
//   copy(text, secret, done)   `secret` adds --sensitive: the clipboard history keeps no copy. `done(ok)` (optional) runs once wl-copy
//                              has exited (ok = exit 0), or could not be started.
//
// The text never passes through an argument (every process may read those) and not through `Quickshell.clipboardText`, which cannot mark
// a secret. A probe puts its own program in `command`.
// =============================================================================
Scope {
    id: root

    property var command: ["wl-copy"]
    readonly property bool busy: root._job !== null

    property var _queue: []
    property var _job: null

    function copy(text: string, secret: bool, done: var): void {
        root._queue = root._queue.concat([{ text: text, secret: secret, done: done || null }]);
        root._next();
    }
    function _next(): void {
        if (root._job !== null || root._queue.length === 0)
            return;
        root._job = root._queue[0];
        root._queue = root._queue.slice(1);
        proc.command = root.command.concat(root._job.secret ? ["--sensitive"] : []);
        proc.stdinEnabled = true;
        proc.running = true;
    }
    function _settle(ok: bool): void {
        const job = root._job;
        if (job === null)
            return;
        root._job = null;
        if (job.done)
            job.done(ok);
        root._next();
    }

    Process {
        id: proc
        onStarted: {
            proc.write(root._job.text);
            proc.stdinEnabled = false;      // closing the channel is wl-copy's end of file
        }
        onExited: (code, status) => {
            missing.stop();
            root._settle(code === 0 && status === 0);
        }
        // a program that does not exist emits neither `started` nor `exited`: it only stops running
        onRunningChanged: if (!proc.running && root._job !== null) missing.restart()
    }
    Timer {
        id: missing
        interval: 0
        onTriggered: if (!proc.running) root._settle(false)
    }
}
