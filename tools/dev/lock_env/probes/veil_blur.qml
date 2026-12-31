pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "../../../../modules/lockscreen/lock"
import "../../../../modules/lockscreen/veil"

// veil_blur_probe.sh substitutes this fixed picture for the screen copy in
// its sandbox. No lock surface, compositor, keyboard or authentication.
ShellRoot {
    settings.watchFiles: false

    FloatingWindow {
        id: win
        implicitWidth: 1600
        implicitHeight: 900
        visible: true

        Item {
            id: stage
            anchors.fill: parent
            readonly property alias fixture: captured

            // Only the capture contains the lock popup. The real page
            // underneath is available again when the compositor answers.
            Image {
                id: page
                anchors.fill: parent
                source: "file://" + Quickshell.env("FIXTURE")
                visible: compositor.unlockReady
            }
            Image {
                id: captured
                anchors.fill: parent
                visible: false
                source: page.source
                Rectangle {
                    id: popup
                    x: 664
                    y: 32
                    width: 272
                    height: 310
                }
            }

            DesktopLayer {
                id: desk
                anchors.fill: parent
                boot: Quickshell.env("BOOT") === "1"
                veilHost: veil
                // Withhold the final fade to prove the clear itself removes the blur.
                config: ({ blurInMs: 1, unlockHoldMs: 120000 })
                hypr: QtObject {
                    id: compositor
                    readonly property bool frozen: false
                    property bool requested: false
                    property bool unlockReady: false
                    function screenSettled(name) {}
                    function prepareUnlock() { compositor.requested = true; }
                }
            }
            LockVeil {
                id: veil
                anchors.fill: parent
                running: false
                boot: desk.boot
                still: desk.still
                opacity: 1 - desk.fadeOut
                barRect: Qt.rect(600, 0, 400, 32)
                presence: 0
            }
        }

        readonly property BootBackdrop wallpaper: desk.still as BootBackdrop
        readonly property bool ready: desk.settled && (!desk.boot || (win.wallpaper !== null && win.wallpaper.ready))
        onReadyChanged: if (win.ready) Qt.callLater(win.next)
        property int job: -3
        property string shot
        function next() {
            const poses = ["rise", "locked", "clear", "gone"];
            const count = veil.proposals.length;
            const i = ++win.job;
            if (i >= poses.length * count) {
                console.info("VEIL_BLUR RENDERED");
                quitTimer.start();
                return;
            }
            if (i < 0) {
                win.shot = i === -2 ? "sharp" : "blurred";
                veil.presence = i === -2 ? 0 : 1;
                veil.visible = false;
                grab.start();
                return;
            }
            const pose = poses[Math.floor(i / count)];
            const name = veil.proposals[i % count];
            if (pose === "clear" && !desk._unlocking) {
                // Let the popup retract before xray is ready. The ground must
                // stay covered, even with no material over it.
                desk.beginUnlock();
                desk.hints = [];
                veil.visible = false;
                win.shot = "pending";
                win.job--;
                grab.start();
                return;
            }
            compositor.unlockReady = compositor.requested;
            veil.visible = true;
            win.shot = name + "-" + pose;
            // The outgoing fronts arrive at the middle at different times.
            const middle = { relief: 0.5, gooey: 0.56, dimples: 0.32, keycaps: 0.28, paper: 0.72, dials: 0.57, louvres: 0.56 };
            const age = pose === "gone" ? 1.3 : pose === "clear" ? middle[name] : 0;
            veil.popupRect = age > 0 ? Qt.rect(800, 32, 1, 0) : Qt.rect(popup.x, popup.y, popup.width, popup.height);
            veil.presence = pose === "rise" ? 1 - Math.pow(1 - (name === "gooey" ? 0.073 : 0.29), 3) : 1;
            veil.clearPulses();
            veil.proposal = name;
            veil.seek(1800);
            if (age > 0) {
                veil.pulse("ok", 800, 230);
                veil.seek(1800 + age);
            }
            grab.start();
        }

        Timer {
            id: quitTimer
            interval: 0
            onTriggered: Qt.quit()
        }
        Timer {
            id: grab
            interval: 0
            onTriggered: stage.grabToImage(result => {
                if (!result.saveToFile(Quickshell.env("OUT") + "/" + win.shot + ".png")) {
                    console.error("Could not save " + win.shot);
                    quitTimer.start();
                    return;
                }
                win.next();
            })
        }
        Timer {
            interval: 0
            running: !desk.boot
            onTriggered: {
                desk._st = "s0";
                // A popup hint arrives between the request and its answer.
                // The first copy must be retried. At the deadline the last
                // copy must use the final mask and proceed.
                desk._secureAt = Date.now();
                desk._captureS0();
                desk.hints = [[popup.x, popup.y, popup.width, popup.height / 2]];
                desk._s0Judged("ink", 1, 1);
                if (desk.stage !== "s0") {
                    console.error("Accepted a moving popup");
                    quitTimer.start();
                    return;
                }
                desk._secureAt = 0;
                desk._captureS0();
                desk.hints = [[popup.x, popup.y, popup.width, popup.height]];
                desk._s0Judged("ink", 1, 1);
            }
        }
    }
}
