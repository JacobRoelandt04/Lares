pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "modules/auth/data"

// tools/dev/qml/password_ask_probe.qml -- PasswordAsk (the central password check's shell side) on a real AuthBroker,
// driven as the auth card drives it (broker.submit / broker.cancel), against a fake helper whose password is "right".
// tools/dev/password_ask_probe.sh runs it. Prints PAP lines and "PAP RESULT PASS|FAIL".
Scope {
    id: root
    property int fails: 0
    property var log: []

    function check(name: string, ok: bool, detail: string): void {
        if (!ok)
            root.fails++;
        console.log("PAP " + (ok ? "ok   " : "FAIL ") + name + (ok ? "" : "  [" + detail + "]"));
    }

    AuthBroker {
        id: authBroker
        registerOnBus: false
        okHoldMs: 0
        errorHoldMs: 0
        onClosed: (id, outcome) => root.log.push(id + "=" + outcome)
    }
    PasswordAsk {
        id: ask
        broker: authBroker
        onCancelled: id => root.log.push("cancelled:" + id)
    }

    // The fake helper: answers a turn later, as a socket reply does.
    property var seen: []
    function helper(secret, reply) {
        root.seen.push(secret);
        Qt.callLater(() => {
            if (secret === "right")
                reply(true);
            else if (secret === "refuse")
                reply(null, "not allowed");
            else
                reply(false);
        });
    }

    property int step: 0
    property string id1: ""
    property string id2: ""
    property string id3: ""
    property string id4: ""
    Timer {
        interval: 30
        repeat: true
        running: true
        onTriggered: {
            const b = authBroker;
            switch (root.step) {
            case 0: {
                root.id1 = ask.ask({ source: "ltop", title: "Send SIGTERM", body: "to 4242 (sshd), owned by root" }, root.helper);
                const r = b.record(root.id1);
                root.check("open: a face-less record with its prompt open", !!r && r.face === "none" && r.prompt.length > 0 && r.source === "ltop",
                           JSON.stringify(r));
                b.submit(root.id1, "wrong");
                break;
            }
            case 1: {
                const r = b.record(root.id1);
                root.check("wrong: the card says so and asks again", !!r && r.state === "failed" && r.prompt.length > 0 && r.failCount === 1 && r.isError,
                           JSON.stringify(r));
                b.submit(root.id1, "right");
                break;
            }
            case 2: {
                root.check("right: the request ends ok", root.log.indexOf(root.id1 + "=ok") >= 0, JSON.stringify(root.log));
                root.check("the helper heard each answer once", JSON.stringify(root.seen) === JSON.stringify(["wrong", "right"]), JSON.stringify(root.seen));
                root.id2 = ask.ask({ source: "ltop", title: "t" }, root.helper);
                b.submit(root.id2, "refuse");
                break;
            }
            case 3:
                root.check("refused: the request ends as an error", root.log.indexOf(root.id2 + "=error") >= 0, JSON.stringify(root.log));
                root.id3 = ask.ask({ source: "ltop", title: "t" }, root.helper);
                b.cancel(root.id3);
                break;
            case 4:
                root.check("the user's cancel reaches the caller", root.log.indexOf("cancelled:" + root.id3) >= 0 && !b.record(root.id3),
                           JSON.stringify(root.log));
                root.id4 = ask.ask({ source: "ltop", title: "t" }, root.helper);
                ask.cancel(root.id4);
                break;
            case 5:
                root.check("the caller's cancel takes the card away", !b.record(root.id4) && b.count === 0, "count " + b.count);
                console.log("PAP RESULT " + (root.fails === 0 ? "PASS" : "FAIL (" + root.fails + ")"));
                Qt.quit();
                break;
            }
            root.step++;
        }
    }
}
