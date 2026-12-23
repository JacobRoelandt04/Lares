pragma ComponentBehavior: Bound

import QtQuick

import "../../../common/theme"
import "../../../common/components"
import "SnapshotWords.js" as Words

// =============================================================================
// SnapshotRow.qml -- one snapshot's card on the snapshots page: carved, one material with the rest.
//
//   shut    title, when, size (no size on btrfs: D12)          (every card but the open one)
//   open    + what the update changed (the notable packages, from -> to; a click unfolds EVERY changed package inside the card),
//           + Roll back (btrfs) or Undo (restic) / Keep / Delete and the one line the plan gives
// =============================================================================
Item {
    id: card

    property var row: null
    property var plan: null              // the service's undoPlans[short]
    property var filesPlan: null         // the service's filesPlans[short] (btrfs /etc changes & diffs)
    property string backend: "restic"
    property string pendingTarget: ""
    property bool open: false
    property bool runActive: false
    property bool busy: false            // an action of the service's is out
    property real nowMs: Date.now()
    property string fontFamily: "Inter"
    property real cardRadius: 10
    property real pad: 12
    property int openMs: 260
    property int listCap: 300
    property real rowH: 17

    signal toggled()
    signal undoRequested()
    signal keepRequested(bool on)
    signal deleteRequested()
    signal wantsPlan()
    signal wantsFiles()
    signal wantsEtcDiff(string etcPath)
    signal targetChanged(real h)

    readonly property bool _has: !!card.row
    readonly property bool _isBtrfs: card.backend === "btrfs"
    readonly property var _changed: card._has ? card.row.changed : []
    readonly property var _notable: card._has ? card.row.notable : []
    readonly property var _rest: {
        const names = {};
        for (const n of card._notable) names[n.name] = true;
        return card._changed.filter(c => !names[c.name]);
    }
    readonly property int _more: card._rest.length
    readonly property real _inner: card.width - 2 * card.pad
    property bool listOpen: false
    property bool etcOpen: false
    property string openDiffPath: ""

    readonly property bool _hasUnfinished: card._has && card.row.unfinished
    readonly property real _unfinishedH: card._hasUnfinished ? 18 : 0
    readonly property var _etcList: card.filesPlan && card.filesPlan.state === "ok" && card.filesPlan.data
        && card.filesPlan.data.etc instanceof Array ? card.filesPlan.data.etc : []
    readonly property var _etcDiffs: card.filesPlan && card.filesPlan.diffs ? card.filesPlan.diffs : ({})
    readonly property bool _etcActive: card._isBtrfs && card.etcOpen && card._etcList.length > 0
    readonly property real _etcSummaryH: card._isBtrfs ? card.rowH : 0
    readonly property real _etcBlockH: card._etcActive ? Math.ceil(etcCol.implicitHeight) + 6 : 0

    readonly property real headH: card.pad + 18 + 3 + 15 + card.pad
    readonly property real _planH: Math.ceil(planText.implicitHeight)
    readonly property bool _says: !card.runActive && (!card.plan || card.plan.state === "loading" || Words.undoable(card.plan))
    readonly property real _sayH: card._says ? Math.ceil(sayText.implicitHeight) + 2 : 0
    readonly property real _listGap: card._notable.length + card._more > 0 || card._isBtrfs ? 8 : 6
    readonly property real bodyH: card._unfinishedH
        + card._notable.length * card.rowH + (card._more > 0 ? card.rowH : 0)
        + card._etcSummaryH + card._etcBlockH
        + card._listGap + 30 + 6 + card._planH + card._sayH + 4
    readonly property real listH: Math.min(card._rest.length, card.listCap) * 16 + (card._rest.length > card.listCap ? 16 : 0) + 4
    readonly property real targetHeight: card.headH + (card.open ? card.bodyH + (card.listOpen ? card.listH : 0) : 0)

    property real openF: card.open ? 1 : 0
    Behavior on openF { NumberAnimation { duration: card.openMs; easing.type: Easing.OutCubic } }
    property real listF: card.open && card.listOpen ? 1 : 0
    Behavior on listF { NumberAnimation { duration: card.openMs; easing.type: Easing.OutCubic } }

    height: Math.round(card.headH + card.openF * card.bodyH + card.openF * card.listF * card.listH)
    onTargetHeightChanged: card.targetChanged(card.targetHeight)
    Component.onCompleted: {
        card.targetChanged(card.targetHeight);
        if (card.open) {
            card.wantsPlan();
            if (card._isBtrfs)
                card.wantsFiles();
        }
    }
    Component.onDestruction: card.targetChanged(0)
    onOpenChanged: {
        if (card.open) {
            card.wantsPlan();
            if (card._isBtrfs)
                card.wantsFiles();
        } else {
            card.listOpen = false;
            card.etcOpen = false;
            card.openDiffPath = "";
        }
    }
    onPlanChanged: {
        if (card.open && !card.plan)
            Qt.callLater(() => { if (card.open && !card.plan) card.wantsPlan(); });
    }
    onFilesPlanChanged: {
        if (card.open && card._isBtrfs && !card.filesPlan)
            Qt.callLater(() => { if (card.open && card._isBtrfs && !card.filesPlan) card.wantsFiles(); });
    }

    readonly property var _when: card._has ? Words.whenText(card.row.timeMs, card.nowMs) : ({ text: "", nextMs: -1 })
    signal wakeAt(real ms)
    on_WhenChanged: card.wakeAt(card._when.nextMs)

    readonly property var _marks: {
        if (!card._has)
            return [];
        if (card._isBtrfs) {
            return [
                card.pendingTarget !== "" && card.pendingTarget === card.row.short ? "next boot" : "",
                card.row.unfinished ? "interrupted" : "",
                card.row.keep ? "kept" : "",
                card.row.important ? "important" : ""
            ].filter(s => s !== "");
        }
        return [
            card.row.unfinished ? "interrupted" : "",
            card.row.keep ? "kept" : "",
            card.row.offsite ? "Proton" : ""
        ].filter(s => s !== "");
    }

    ShadowBox {
        anchors.fill: parent
        baseRadius: card.cardRadius
        surfaceColor: Theme.surface
        backgroundColor: Theme.listBox
        bevelColor: Theme.bevel
        shadowColor: Theme.border
        bevelWidth: 1
        shadowWidth: 3
    }

    Item {
        id: clipBox
        anchors.fill: parent
        anchors.margins: 2
        clip: true

        // ---- head: the whole head toggles ---------------------------------------------------------------------
        Item {
            id: head
            x: card.pad - 2
            y: card.pad - 2
            width: card._inner
            height: 18 + 3 + 15

            Text {
                id: titleText
                anchors.left: parent.left
                anchors.right: marks.left
                anchors.rightMargin: 8
                height: 18
                verticalAlignment: Text.AlignVCenter
                text: card._has ? card.row.title : ""
                elide: Text.ElideRight
                color: Theme.textPrimary
                font.family: card.fontFamily
                font.pixelSize: 12
                font.bold: true
            }
            Row {
                id: marks
                anchors.right: parent.right
                height: 18
                spacing: 4
                Repeater {
                    model: card._marks
                    delegate: Rectangle {
                        id: mark
                        required property string modelData
                        readonly property bool isPendingMark: mark.modelData === "next boot"
                        readonly property bool isErrorMark: mark.modelData === "interrupted"
                        objectName: "markPill_" + mark.modelData
                        height: 14
                        y: 2
                        width: Math.ceil(markText.implicitWidth) + 10
                        radius: 7
                        color: mark.isPendingMark ? Theme.accent : Theme.headerBox
                        Text {
                            id: markText
                            anchors.centerIn: parent
                            text: mark.modelData
                            color: mark.isPendingMark ? Theme.surface : (mark.isErrorMark ? Theme.error : Theme.textMuted)
                            font.family: card.fontFamily
                            font.pixelSize: 10
                            font.bold: mark.isErrorMark
                        }
                    }
                }
            }
            Text {
                id: whenText
                y: 21
                height: 15
                text: card._when.text
                color: Theme.textMuted
                font.family: card.fontFamily
                font.pixelSize: 11
            }
            Text {
                y: 21
                height: 15
                anchors.right: parent.right
                visible: !card._isBtrfs
                text: card._has && !card._isBtrfs ? Words.sizeText(card.row.addedBytes) : ""
                color: Theme.textFaint
                font.family: card.fontFamily
                font.pixelSize: 11
            }
            MouseArea {
                anchors.fill: parent
                onClicked: card.toggled()
            }
        }

        // ---- body ------------------------------------------------------------------------------------------------
        Item {
            id: body
            x: card.pad - 2
            y: card.headH - card.pad + 4 - 2
            width: card._inner
            height: card.bodyH
            opacity: card.openF
            visible: card.openF > 0.001

            Text {
                id: unfinishedText
                visible: card._hasUnfinished
                height: card._unfinishedH
                width: parent.width
                text: "Update did not finish"
                color: Theme.error
                font.family: card.fontFamily
                font.pixelSize: 11
                font.bold: true
            }
            Column {
                id: notableCol
                y: unfinishedText.height
                width: parent.width
                Repeater {
                    model: card._notable
                    delegate: Item {
                        id: nrow
                        required property var modelData
                        width: notableCol.width
                        height: card.rowH
                        Text {
                            anchors.left: parent.left
                            anchors.right: ver.left
                            anchors.rightMargin: 8
                            height: parent.height
                            verticalAlignment: Text.AlignVCenter
                            text: nrow.modelData.name
                            elide: Text.ElideRight
                            color: Theme.textPrimary
                            font.family: card.fontFamily
                            font.pixelSize: 11
                        }
                        Text {
                            id: ver
                            anchors.right: parent.right
                            height: parent.height
                            verticalAlignment: Text.AlignVCenter
                            width: Math.min(Math.ceil(implicitWidth), parent.width * 0.6)
                            horizontalAlignment: Text.AlignRight
                            elide: Text.ElideLeft
                            text: nrow.modelData.from && nrow.modelData.to ? nrow.modelData.from + " → " + nrow.modelData.to
                                : (nrow.modelData.to ? "new " + nrow.modelData.to : (nrow.modelData.from ? "removed" : ""))
                            color: Theme.textMuted
                            font.family: card.fontFamily
                            font.pixelSize: 11
                        }
                    }
                }
                Item {
                    visible: card._more > 0
                    width: notableCol.width
                    height: card._more > 0 ? card.rowH : 0
                    Text {
                        height: parent.height
                        verticalAlignment: Text.AlignVCenter
                        text: card.listOpen ? "fewer" : (card._notable.length === 0 ? card._more + (card._more === 1 ? " package changed" : " packages changed") : "and " + card._more + " more")
                        color: Theme.accent
                        font.family: card.fontFamily
                        font.pixelSize: 11
                    }
                }
            }
            MouseArea {
                x: 0
                y: unfinishedText.height
                width: parent.width
                height: notableCol.height
                enabled: card._more > 0
                onClicked: card.listOpen = !card.listOpen
            }

            // ---- the unfolded list: every changed package, under a fraction ---------------------------------------
            Item {
                id: listBox
                y: unfinishedText.height + notableCol.height
                width: parent.width
                height: card.listH * card.listF
                clip: true
                opacity: card.listF
                visible: card.listF > 0.001
                Loader {
                    active: card.listF > 0.001 || card.listOpen
                    sourceComponent: Column {
                        width: listBox.width
                        Repeater {
                            model: Math.min(card._rest.length, card.listCap)
                            delegate: Item {
                                id: crow
                                required property int index
                                readonly property var c: card._rest[crow.index]
                                width: listBox.width
                                height: 16
                                Text {
                                    anchors.left: parent.left
                                    anchors.right: cv.left
                                    anchors.rightMargin: 8
                                    height: parent.height
                                    verticalAlignment: Text.AlignVCenter
                                    text: crow.c.name
                                    elide: Text.ElideRight
                                    color: Theme.textMuted
                                    font.family: card.fontFamily
                                    font.pixelSize: 11
                                }
                                Text {
                                    id: cv
                                    anchors.right: parent.right
                                    height: parent.height
                                    verticalAlignment: Text.AlignVCenter
                                    width: Math.min(Math.ceil(implicitWidth), parent.width * 0.55)
                                    horizontalAlignment: Text.AlignRight
                                    elide: Text.ElideLeft
                                    text: crow.c.from && crow.c.to ? crow.c.from + " → " + crow.c.to : (crow.c.to ? "new " + crow.c.to : "removed")
                                    color: Theme.textFaint
                                    font.family: card.fontFamily
                                    font.pixelSize: 11
                                }
                            }
                        }
                        Text {
                            visible: card._rest.length > card.listCap
                            height: card._rest.length > card.listCap ? 16 : 0
                            text: "and " + (card._rest.length - card.listCap) + " more"
                            color: Theme.textFaint
                            font.family: card.fontFamily
                            font.pixelSize: 11
                        }
                    }
                }
            }

            // ---- /etc config changes & safe world-readable diff (btrfs) -------------------------------------------
            Item {
                id: etcSummaryRow
                objectName: "etcSummaryButton"
                visible: card._isBtrfs
                y: listBox.y + listBox.height
                width: parent.width
                height: card._etcSummaryH
                signal clicked()
                onClicked: {
                    if (card._etcList.length === 0)
                        return;
                    card.etcOpen = !card.etcOpen;
                    if (!card.etcOpen)
                        card.openDiffPath = "";
                }
                Text {
                    width: parent.width
                    height: parent.height
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    text: Words.etcSummaryText(card.filesPlan)
                        + (card._etcList.length > 0 ? (card.etcOpen ? "  (hide)" : "  (inspect)") : "")
                    color: card._etcList.length > 0 ? Theme.accent : Theme.textFaint
                    font.family: card.fontFamily
                    font.pixelSize: 11
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: card._isBtrfs && card._etcList.length > 0
                    cursorShape: Qt.PointingHandCursor
                    onClicked: etcSummaryRow.clicked()
                }
            }

            Item {
                id: etcBox
                objectName: "etcChangesBox"
                visible: card._etcActive
                y: etcSummaryRow.y + card._etcSummaryH
                width: parent.width
                height: card._etcBlockH

                Column {
                    id: etcCol
                    y: 2
                    width: etcBox.width
                    spacing: 2

                    Repeater {
                        model: card._etcActive ? Math.min(card._etcList.length, 40) : 0
                        delegate: Column {
                            id: eitem
                            required property int index
                            readonly property var entry: card._etcList[eitem.index] ?? ({})
                            readonly property string path: String(eitem.entry.path || "")
                            readonly property string status: String(eitem.entry.status || "modified")
                            readonly property bool diffable: eitem.entry.diffable === true
                            readonly property bool diffOpen: eitem.diffable && card.openDiffPath === eitem.path
                            width: etcCol.width
                            spacing: 2

                            Item {
                                id: erowHit
                                objectName: "etcRow_" + eitem.path
                                width: parent.width
                                height: 17
                                signal clicked()
                                onClicked: {
                                    if (!eitem.diffable)
                                        return;
                                    if (card.openDiffPath === eitem.path) {
                                        card.openDiffPath = "";
                                    } else {
                                        card.openDiffPath = eitem.path;
                                        card.wantsEtcDiff(eitem.path);
                                    }
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: eact.left
                                    anchors.rightMargin: 8
                                    height: parent.height
                                    verticalAlignment: Text.AlignVCenter
                                    text: (eitem.status === "added" ? "+ " : (eitem.status === "removed" ? "− " : "M ")) + eitem.path
                                    elide: Text.ElideMiddle
                                    color: eitem.diffable ? Theme.textPrimary : Theme.textMuted
                                    font.family: card.fontFamily
                                    font.pixelSize: 11
                                }
                                Text {
                                    id: eact
                                    anchors.right: parent.right
                                    height: parent.height
                                    verticalAlignment: Text.AlignVCenter
                                    text: eitem.diffable ? (eitem.diffOpen ? "hide" : "diff") : "root-only"
                                    color: eitem.diffable ? Theme.accent : Theme.textFaint
                                    font.family: card.fontFamily
                                    font.pixelSize: 10
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    enabled: eitem.diffable
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: erowHit.clicked()
                                }
                            }

                            Rectangle {
                                objectName: eitem.diffOpen ? "etcDiffBox" : ""
                                visible: eitem.diffOpen
                                width: parent.width
                                height: eitem.diffOpen ? Math.ceil(diffText.implicitHeight) + 12 : 0
                                radius: 6
                                color: Theme.panelSunk
                                border.width: 1
                                border.color: Theme.border
                                Text {
                                    id: diffText
                                    objectName: eitem.diffOpen ? "etcDiffText" : ""
                                    x: 6
                                    y: 6
                                    width: parent.width - 12
                                    wrapMode: Text.WrapAnywhere
                                    text: String(card._etcDiffs[eitem.path] || "Loading diff...")
                                    color: Theme.textPrimary
                                    font.family: "Consolas"
                                    font.pixelSize: 10
                                }
                            }
                        }
                    }
                }
            }

            // ---- the buttons and the plan, hung under the list ----------------------------------------------------
            Item {
                id: foot
                y: etcBox.y + card._etcBlockH + card._listGap
                width: parent.width
                height: 30 + 6 + card._planH + card._sayH
                Row {
                    id: buttons
                    spacing: 8
                    height: 30
                    RaisedButton {
                        id: undoBtn
                        objectName: "undoButton"
                        text: card._isBtrfs ? "Roll back" : "Undo"
                        height: 30
                        width: Math.ceil(implicitWidth)
                        fontFamily: card.fontFamily
                        surfaceColor: Theme.listBox
                        enabled: !card.runActive && !card.busy && Words.undoable(card.plan)
                        onClicked: card.undoRequested()
                    }
                    RaisedButton {
                        objectName: "keepButton"
                        text: card._has && card.row.keep ? "Don't keep" : "Keep"
                        height: 30
                        width: Math.ceil(implicitWidth)
                        fontFamily: card.fontFamily
                        surfaceColor: Theme.listBox
                        enabled: !card.busy
                        onClicked: card.keepRequested(!(card._has && card.row.keep))
                    }
                }
                RaisedButton {
                    objectName: "deleteButton"
                    anchors.right: parent.right
                    visible: card._has && !card.row.keep
                    text: "Delete"
                    height: 30
                    width: Math.ceil(implicitWidth)
                    fontFamily: card.fontFamily
                    surfaceColor: Theme.listBox
                    enabled: !card.busy && !card.runActive && !(card.pendingTarget !== "" && card._has && card.pendingTarget === card.row.short)
                    onClicked: card.deleteRequested()
                }
                Text {
                    id: planText
                    objectName: "planLine"
                    y: 36
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: card.runActive ? "An update is running." : Words.planLine(card.plan)
                    color: Theme.textMuted
                    font.family: card.fontFamily
                    font.pixelSize: 11
                }
                Text {
                    id: sayText
                    visible: card._says
                    y: 36 + card._planH + 2
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: card._isBtrfs ? Words.ROLLBACK_SENTENCE : Words.UNDO_SENTENCE
                    color: Theme.textFaint
                    font.family: card.fontFamily
                    font.pixelSize: 11
                }
            }
        }
    }
}
