pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../../common/components"
import "../../common/components/RelTime.js" as Rel
import "PanelWords.js" as Words

// =============================================================================
// PadPanel.qml -- one test pad (LINK, ADDR, GATEWAY, DNS, NET): what the stage means in plain words, its result and detail, Re-test,
// and the fix. A login page in the way (`health.portal.present`) is the one fix with a button: "Open the login page" -> `openPortal()`.
//
//   vm         an AerialService or an AerialMock
//   targetKey  the pad's id ("link" | "addr" | "gateway" | "dns" | "net")
// =============================================================================
PanelFrame {
    id: panel

    property var vm: null
    property string targetKey: "net"

    signal dismissed()
    // the pad panel links to the network watch panel
    signal watchRequested()

    readonly property var pad: {
        const l = panel.vm ? panel.vm.health.pads : [];
        for (let i = 0; i < l.length; i++)
            if (l[i].id === panel.targetKey)
                return l[i];
        return null;
    }
    readonly property string state: panel.pad ? panel.pad.state : "unknown"   // qmllint disable property-override
    readonly property var words: Words.pad(panel.targetKey)
    readonly property bool portal: !!panel.vm && panel.vm.health.portal.present === true
    readonly property bool wantsKeys: false
    // the watch row: the length asked for (seconds, "0" until stopped) and whether one runs
    property string watchFor: "3600"
    readonly property bool watching: !!panel.vm && panel.vm.watch.state === "running"
    readonly property string _elapsedWords: {
        const w = panel.vm ? panel.vm.watch : null;
        const s = w ? Math.max(0, Math.round((w.samples - w.startMs) / 1000)) : 0;
        return s < 60 ? s + " s" : s < 3600 ? Math.floor(s / 60) + " min" : Math.floor(s / 3600) + " h " + (Math.floor(s / 60) % 60) + " min";
    }

    title: panel.words.title
    subtitle: panel.state === "ok" ? "Working" : panel.state === "warn" ? "Needs attention" : panel.state === "fail" ? "Not working"
        : panel.state === "testing" ? "Testing" : "Not looked at yet"
    subtitleTone: panel.state === "ok" ? 5 : panel.state === "warn" ? 3 : panel.state === "fail" ? 4 : 1


    BoundaryClock { id: clock }
    readonly property var rel: panel.pad && panel.pad.atMs > 0 ? Rel.format(panel.pad.atMs, clock.now, { justNow: "just now", suffix: " ago" }) : null
    onRelChanged: if (panel.rel) clock.request(panel.rel.nextMs)

    PanelPage {
        look: panel.look
        pageId: "pad"
        shown: true

        PanelCard {
            look: panel.look
            PText {
                look: panel.look
                tone: 1
                width: parent.width
                wrapMode: Text.WordWrap
                text: panel.words.means
            }
            PText {
                look: panel.look
                tone: panel.state === "ok" ? 5 : panel.state === "warn" ? 3 : panel.state === "fail" ? 4 : 0
                width: parent.width
                wrapMode: Text.WordWrap
                text: panel.state === "testing" ? "Testing now." : Words.padState(panel.targetKey, panel.state)
            }
            FactRow { look: panel.look; label: "Detail"; value: panel.pad ? panel.pad.detail : "" }
            FactRow { look: panel.look; label: "Took"; value: panel.pad && panel.pad.ms > 0 ? panel.pad.ms + " ms" : "" }
            FactRow { look: panel.look; label: "Tested"; value: panel.rel ? panel.rel.text : "" }
            ButtonRow {
                PanelButton {
                    objectName: "padRetest"
                    look: panel.look
                    text: "Test again"
                    enabled: panel.state !== "testing"
                    visible: panel.targetKey !== "link" && panel.targetKey !== "addr"
                    onClicked: if (panel.vm) panel.vm.testPad(panel.targetKey)
                }
                PanelButton {
                    objectName: "padPortal"
                    look: panel.look
                    accent: true
                    text: "Open the login page"
                    visible: panel.targetKey === "net" && panel.portal
                    onClicked: if (panel.vm) panel.vm.openPortal()
                }
            }
        }
        PanelCard {
            look: panel.look
            visible: panel.targetKey !== "link" && panel.targetKey !== "addr" && !!panel.vm
            PText {
                look: panel.look
                strong: false
                width: parent.width
                text: panel.watching ? "Watching · " + panel._elapsedWords : "Watch for a while"
            }
            PText {
                look: panel.look
                tone: 1
                width: parent.width
                wrapMode: Text.WordWrap
                shown: !panel.watching
                text: "One test shows one moment. A watch measures the Wi-Fi, the router, its DNS and the internet on their own, and says where a slowdown was."
            }
            ChoiceList {
                id: durations
                objectName: "watchDurations"
                look: panel.look
                visible: !panel.watching
                height: panel.watching ? 0 : implicitHeight
                options: [{ key: "900", label: "15 minutes" }, { key: "3600", label: "1 hour" }, { key: "28800", label: "8 hours" }, { key: "0", label: "Until stopped" }]
                current: panel.watchFor
                onChosen: k => panel.watchFor = k
            }
            ButtonRow {
                PanelButton {
                    objectName: "watchStart"
                    look: panel.look
                    accent: true
                    text: "Start"
                    visible: !panel.watching
                    onClicked: if (panel.vm) panel.vm.startWatch(parseInt(panel.watchFor))
                }
                PanelButton {
                    objectName: "watchStopHere"
                    look: panel.look
                    text: "Stop"
                    visible: panel.watching
                    onClicked: if (panel.vm) panel.vm.stopWatch()
                }
                PanelButton {
                    objectName: "watchOpen"
                    look: panel.look
                    text: panel.watching ? "Show the watch" : "Last watch"
                    visible: panel.watching || (!!panel.vm && panel.vm.watch.state === "done")
                    onClicked: panel.watchRequested()
                }
            }
        }
        PanelCard {
            look: panel.look
            visible: panel.targetKey === "net" && panel.portal
            PText {
                look: panel.look
                tone: 3
                width: parent.width
                wrapMode: Text.WordWrap
                text: "This network asks you to log in before the internet works. Open the login page, finish it, and the test passes by itself."
            }
        }
    }
}
