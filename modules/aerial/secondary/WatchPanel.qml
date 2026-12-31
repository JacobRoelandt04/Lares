pragma ComponentBehavior: Bound

import QtQuick
import "../../common/locale"


// =============================================================================
// WatchPanel.qml -- the network watch (docs/aerial.md "The network watch"): what tools/aerial/lares-netwatch has measured, one strip a
// layer (Wi-Fi, Gateway, Router DNS, Public DNS, Internet), the faults it found and, once the run is over, the verdict in words.
// It only shows: the watch is its own process, and Stop is the one intent.
//
//   vm   an AerialService or an AerialMock (fact `watch`, intent `stopWatch`)
// =============================================================================
PanelFrame {
    id: panel

    property var vm: null

    signal dismissed()

    readonly property var w: panel.vm ? panel.vm.watch : null
    readonly property string runState: panel.w ? panel.w.state : "idle"
    readonly property bool wantsKeys: false
    readonly property var verdict: panel.w ? panel.w.verdict : null
    readonly property var faults: panel.w && panel.w.faults ? panel.w.faults : []
    readonly property int _shownFaults: Math.min(6, panel.faults.length)

    readonly property var names: ({ link: "Wi-Fi", gateway: "Gateway", rdns: "Router DNS", pdns: "Public DNS", net: "Internet" })
    readonly property var layerIds: ["link", "gateway", "rdns", "pdns", "net"]

    function _dur(ms: real): string {
        const s = Math.max(1, Math.round(ms / 1000));
        if (s < 60)
            return s + " s";
        const m = Math.floor(s / 60);
        if (m < 60)
            return m + " min " + (s % 60 > 0 && m < 10 ? (s % 60) + " s" : "").trim();
        return Math.floor(m / 60) + " h " + (m % 60) + " min";
    }
    function _clock(ms: real): string {
        return Notation.text(ms, "HH:mm");
    }
    readonly property real _elapsed: panel.w ? Math.max(0, (panel.runState === "running" ? panel.w.samples : panel.w.endMs) - panel.w.startMs) : 0

    title: "Network watch"
    subtitle: panel.runState === "running" ? "Watching · " + panel._dur(panel._elapsed)
        : panel.runState === "done" ? (panel.verdict ? panel.verdict.headline : "Finished") + " · " + panel._dur(panel._elapsed)
        : "Not watching"
    subtitleTone: panel.runState === "done" && panel.verdict && panel.verdict.verdict !== "clean" ? 3 : panel.runState === "done" ? 5 : 1

    PanelPage {
        look: panel.look
        pageId: "watch"
        shown: true

        PanelCard {
            look: panel.look
            PText {
                look: panel.look
                tone: 1
                width: parent.width
                wrapMode: Text.WordWrap
                shown: panel.runState === "idle"
                text: "No watch has run yet. Start one from a test pad (DNS, Gateway, NET): it measures every layer on its own, and says at the end where the slowness was."
            }
            PText {
                look: panel.look
                tone: 4
                width: parent.width
                wrapMode: Text.WordWrap
                shown: panel.runState === "done" && !!panel.w && panel.w.crashed === true
                text: "The watch ended without a word (its process is gone). What it measured so far is below."
            }
            Repeater {
                model: panel.runState === "idle" ? 0 : panel.layerIds.length
                delegate: WatchStrip {
                    id: row
                    required property int index
                    look: panel.look
                    watch: panel.w
                    layerId: panel.layerIds[row.index]
                    label: panel.names[panel.layerIds[row.index]]
                    width: parent.width
                }
            }
            Item {
                width: parent.width
                height: panel.runState === "idle" ? 0 : Math.ceil(fromText.implicitHeight)
                visible: panel.runState !== "idle"
                PText {
                    id: fromText
                    look: panel.look
                    small: true
                    tone: 2
                    text: panel.w && panel.w.spanStartMs > 0 ? panel._clock(panel.w.spanStartMs) : ""
                }
                PText {
                    look: panel.look
                    small: true
                    tone: 2
                    x: parent.width - width
                    text: panel.w && panel.w.spanEndMs > 1 ? panel._clock(panel.w.spanEndMs) : ""
                }
            }
            ButtonRow {
                PanelButton {
                    objectName: "watchStop"
                    look: panel.look
                    text: "Stop"
                    visible: panel.runState === "running"
                    onClicked: if (panel.vm) panel.vm.stopWatch()
                }
            }
        }

        PanelCard {
            look: panel.look
            visible: panel.runState === "done" || panel.runState === "running"
            PText {
                look: panel.look
                tone: panel.runState === "done" ? 0 : 1
                width: parent.width
                wrapMode: Text.WordWrap
                text: panel.runState === "done" ? (panel.verdict ? panel.verdict.words : "The watch ended with no verdict.") : "The verdict comes when the watch ends."
            }
        }

        PanelCard {
            look: panel.look
            visible: panel.runState === "running" || panel.faults.length > 0
            PText {
                look: panel.look
                tone: 1
                shown: panel.faults.length === 0
                width: parent.width
                text: "No fault so far."
            }
            Repeater {
                model: panel._shownFaults
                delegate: Item {
                    id: frow
                    required property int index
                    readonly property var f: panel.faults[panel.faults.length - 1 - frow.index]
                    width: parent.width
                    height: Math.ceil(whenText.implicitHeight)
                    PText {
                        id: whenText
                        look: panel.look
                        small: true
                        tone: 1
                        width: 44
                        text: frow.f ? panel._clock(frow.f.startMs) : ""
                    }
                    PText {
                        look: panel.look
                        x: 52
                        width: parent.width - 52 - 76
                        elide: Text.ElideRight
                        text: frow.f ? panel.names[frow.f.l] + (frow.f.kind === "slow" ? " slow" : " down") : ""
                    }
                    PText {
                        look: panel.look
                        small: true
                        tone: frow.f && frow.f.ongoing ? 3 : 1
                        x: parent.width - width
                        width: 76
                        horizontalAlignment: Text.AlignRight
                        text: frow.f ? (frow.f.ongoing ? "now · " : "") + panel._dur(frow.f.endMs - frow.f.startMs) : ""
                    }
                }
            }
            PText {
                look: panel.look
                small: true
                tone: 2
                shown: panel.faults.length > panel._shownFaults
                width: parent.width
                text: "and " + (panel.faults.length - panel._shownFaults) + " earlier"
            }
        }
    }
}
