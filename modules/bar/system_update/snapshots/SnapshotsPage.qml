pragma ComponentBehavior: Bound

import QtQuick

import "../../../common/theme"
import "../../../common/components"
import "../../../common/popup"
import "SnapshotWords.js" as Words

// =============================================================================
// SnapshotsPage.qml -- the system update popup's secondary: the snapshots, newest first (docs/contracts/snapshots.md section 11).
//
// Supports both backends under one material:
//   restic:  byte sizes, Proton Drive line, Undo emits `undoRequested(short)` for terminal `pacman -U`
//   btrfs:   free space summary, "Roll back" opens an in-page rollback confirmation sheet -> `service.rollback(short)`,
//            pending rollback banner ("Restart to finish; hibernating keeps the current system"), "Running on a rolled-back system",
//            and foot line for snapper's hourly/other snapshots + untouched sibling subvolumes.
// =============================================================================
Item {
    id: root

    property var service: null
    property string fontFamily: "Inter"
    property bool runActive: false
    property var secondaryKey: null

    // ---- the look (every one on the mockup's panel) ------------------------------------------------------------
    property real pageWidth: 380
    property real maxHeight: 560
    property real padding: 12
    property real cardGap: 8
    property real headGap: 12
    property real peek: 38
    property real cardRadius: 10
    property int openMs: 260
    property real fadeHeight: 16

    readonly property var _rows: root.service && root.service.rows ? root.service.rows : []
    readonly property int _serial: root.service ? root.service.rowsSerial : 0
    readonly property string _phase: root.service ? root.service.phase : "unknown"
    readonly property bool _ready: root._phase === "ready"
    readonly property bool _busy: !!root.service && root.service.busy === true
    readonly property bool _creating: root._busy && root.service.busyKind === "create"
    readonly property bool _isBtrfs: !!root.service && root.service.isBtrfs === true
    readonly property bool _rollbackPending: root._isBtrfs && !!root.service.rollbackPending
    readonly property string _pendingTo: root._rollbackPending && root.service.rollbackState && root.service.rollbackState.to
        ? String(root.service.rollbackState.to) : ""
    readonly property bool _runningOnRollback: root._isBtrfs && !root._rollbackPending && !!root.service.runningOnRollback
    readonly property bool _homeAvailable: root._isBtrfs && !!root.service && root.service.homeAvailable === true

    // Mode switcher ("system" = @ snapshots, "home" = /home file history) and rollback confirmation sheet
    property string viewMode: "system"
    property string confirmShort: ""
    property bool confirmRestart: false
    on_IsBtrfsChanged: if (!root._isBtrfs) { root.confirmShort = ""; root.confirmRestart = false; root.viewMode = "system"; }
    on_HomeAvailableChanged: if (!root._homeAvailable && root.viewMode === "home") root.viewMode = "system"
    on_RollbackPendingChanged: if (!root._rollbackPending) root.confirmRestart = false
    onViewModeChanged: if (root.viewMode === "home" && root.service) root.service.browseHome(root.service.homePath)

    readonly property var _confirmRow: {
        if (!root._isBtrfs || root.confirmShort === "")
            return null;
        for (let i = 0; i < root._rows.length; i++)
            if (root._rows[i].short === root.confirmShort)
                return root._rows[i];
        return null;
    }
    readonly property var _confirmPlanEntry: root.service && root.confirmShort !== ""
        ? (root.service.undoPlans[root.confirmShort] ?? null) : null
    readonly property var _confirmPlan: root._confirmPlanEntry && root._confirmPlanEntry.plan ? root._confirmPlanEntry.plan : null
    readonly property bool _sheetOpen: root._isBtrfs && root.confirmShort !== "" && !!root._confirmRow
    readonly property bool _showModeTabs: root._ready && root._homeAvailable && !root._sheetOpen
    readonly property bool _inHomeMode: root._showModeTabs && root.viewMode === "home"

    readonly property string _pendingLabel: {
        if (root._pendingTo === "")
            return "snapshot";
        for (let i = 0; i < root._rows.length; i++)
            if (root._rows[i].short === root._pendingTo)
                return "#" + root._pendingTo + " (" + root._rows[i].title + ")";
        return "#" + root._pendingTo;
    }

    // which card is open: "" = the newest (the default), "-" = none
    property string pick: ""
    readonly property string openShort: {
        if (root.pick === "-") return "";
        for (let i = 0; i < root._rows.length; i++)
            if (root._rows[i].short === root.pick) return root.pick;
        return root._rows.length > 0 ? root._rows[0].short : "";
    }

    BoundaryClock {
        id: clock
    }
    readonly property real nowMs: clock.now

    signal undoRequested(string short)
    readonly property alias cards: cardsRepeater

    // ---- the words under the title ------------------------------------------------------------------------------
    readonly property string _summary: !root._ready ? ""
        : (root._rows.length === 0 ? "" : Words.summaryLine(root._rows, root.service.repoBytes || 0, {
            backend: root._isBtrfs ? "btrfs" : "restic",
            freeBytes: root.service.freeBytes || 0
        }))
    readonly property var _off: root.service && root._ready
        ? Words.offsiteLine(root.service.offsite, root.service.offsiteEnabled, root.nowMs, root.service.onBattery,
                            root._isBtrfs ? "btrfs" : "restic", { offsiteKeySaved: root.service.offsiteKeySaved })
        : ({ text: "", figure: "", fraction: -1, nextMs: -1, tone: "" })
    on_OffChanged: clock.request(root._off.nextMs)
    readonly property string _error: root.service ? String(root.service.lastError) : ""
    readonly property string _empty: root._phase === "ready"
        ? (root._rows.length === 0
            ? (root._isBtrfs ? "No snapshots yet. One is taken on every package update or removal." : "No snapshots yet. One is taken before a big update.")
            : "")
        : Words.NOT_SET_UP
    readonly property string _footText: root._ready && root._isBtrfs && !root._inHomeMode && root._rows.length > 0 && !root._sheetOpen
        ? Words.snapperFootLine(root.service.snapperInfo, root.service.excludedSubvolumes)
        : ""

    function _joinNames(items: var, cap: int): string {
        if (!items || items.length === 0)
            return "";
        const names = items.map(x => typeof x === "string" ? x : x.name);
        if (names.length <= cap)
            return names.join(", ");
        return names.slice(0, cap).join(", ") + " and " + (names.length - cap) + " more";
    }

    // ---- size ---------------------------------------------------------------------------------------------------
    property var _targets: ({})
    property real _targetSum: 0
    property int _targetSerial: 0
    function noteHeight(short: string, h: real): void {
        const t = root._targets;
        if (h > 0) t[short] = h;
        else delete t[short];
        let sum = 0, n = 0;
        for (let i = 0; i < root._rows.length; i++) {
            const v = t[root._rows[i].short];
            if (v !== undefined) { sum += v; n++; }
        }
        root._targetSum = sum + Math.max(0, n - 1) * root.cardGap;
        root._targetSerial++;
    }
    function _cutAt(room: real, serial: int): real {
        void serial;
        let y = 0, best = -1;
        for (let i = 0; i < root._rows.length; i++) {
            const h = root._targets[root._rows[i].short];
            if (h === undefined) continue;
            const cut = Math.min(room, y + h - 10);
            if (cut >= y + root.peek) best = cut;
            y += h + root.cardGap;
            if (y > room) break;
        }
        return best > 0 ? best : room;
    }
    on_RowsChanged: root.noteHeight("", 0)
    readonly property real _headH: head.height
    readonly property real _bannerBlockH: root._rollbackPending ? pendingBanner.height + root.cardGap : 0
    readonly property real _footBlockH: root._footText.length > 0 ? Math.ceil(footLine.implicitHeight) + 10 : 0
    readonly property real _bodyWant: root._sheetOpen
        ? rollbackSheet.height
        : (root._inHomeMode
            ? homeView.implicitHeight
            : (root._rows.length > 0 ? root._targetSum : (root._empty.length > 0 ? emptyText.implicitHeight : 0)))
    readonly property real _chrome: 2 * root.padding + root._headH + root._bannerBlockH + root._footBlockH
        + ((root._bodyWant > 0 || root._rollbackPending) ? root.headGap : 0)
    readonly property real naturalHeight: Math.ceil(root._chrome + (root._sheetOpen || root._inHomeMode || root._chrome + root._bodyWant <= root.maxHeight
        ? root._bodyWant
        : root._cutAt(root.maxHeight - root._chrome, root._targetSerial)))
    implicitWidth: root.pageWidth
    implicitHeight: root.naturalHeight

    component Groove: Item {
        id: groove
        property real fraction: -1
        property real shown: Math.max(0, Math.min(1, groove.fraction))
        Behavior on shown { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        visible: groove.fraction >= 0
        width: parent ? parent.width : 0
        height: groove.visible ? 10 : 0
        ShadowBox {
            id: track
            y: 2
            width: parent.width
            height: 8
            baseRadius: 4
            surfaceColor: Theme.surface
            backgroundColor: Theme.listBox
            bevelColor: Theme.bevel
            shadowColor: Theme.border
            bevelWidth: 1
            shadowWidth: 2
        }
        Rectangle {
            x: 2
            y: track.y + 2
            width: groove.shown > 0 ? Math.max(height, (parent.width - 4) * groove.shown) : 0
            height: 4
            radius: 2
            color: Theme.accent
        }
    }

    // ---- head -----------------------------------------------------------------------------------------------------
    Column {
        id: head
        x: root.padding
        y: root.padding
        width: root.width - 2 * root.padding
        spacing: 3

        Item {
            width: parent.width
            height: root._ready ? 30 : 20
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "Snapshots"
                color: Theme.textPrimary
                font.family: root.fontFamily
                font.pixelSize: 16
                font.bold: true
            }
            RaisedButton {
                anchors.right: parent.right
                visible: root._ready && !root._inHomeMode
                height: 28
                width: Math.ceil(implicitWidth)
                text: root._creating ? "Taking one..." : "Snapshot now"
                fontFamily: root.fontFamily
                surfaceColor: Theme.surface
                enabled: root._ready && !root._busy && !root.runActive && !root._sheetOpen
                onClicked: root.service.create()
            }
        }
        readonly property string _topLine: root._creating
            ? (root.service.createProgress >= 0 ? "Taking a snapshot, " + Math.round(root.service.createProgress * 100) + " %" : "Taking a snapshot...")
            : root._summary
        Text {
            visible: head._topLine.length > 0
            width: parent.width
            height: head._topLine.length > 0 ? 15 : 0
            text: head._topLine
            elide: Text.ElideRight
            color: Theme.textMuted
            font.family: root.fontFamily
            font.pixelSize: 11
        }
        Groove {
            fraction: root._creating ? root.service.createProgress : -1
        }
        Item {
            visible: root._runningOnRollback
            width: parent.width
            height: root._runningOnRollback ? 16 : 0
            Text {
                id: rolledBackLine
                objectName: "runningOnRollbackLine"
                anchors.left: parent.left
                anchors.right: cleanPrevText.left
                anchors.rightMargin: 8
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                text: Words.RUNNING_ON_ROLLBACK
                elide: Text.ElideRight
                color: Theme.textPrimary
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Text {
                id: cleanPrevText
                objectName: "cleanPreviousButton"
                anchors.right: parent.right
                height: parent.height
                verticalAlignment: Text.AlignVCenter
                text: "Clean up old root"
                color: root._busy || root.runActive ? Theme.textFaint : Theme.accent
                font.family: root.fontFamily
                font.pixelSize: 11
                font.bold: true
                signal clicked()
                onClicked: {
                    if (root.service && root._runningOnRollback && !root._busy && !root.runActive)
                        root.service.cleanPrevious();
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: root._runningOnRollback && !root._busy && !root.runActive
                    cursorShape: Qt.PointingHandCursor
                    onClicked: cleanPrevText.clicked()
                }
            }
        }
        Item {
            visible: root._off.text.length > 0
            width: parent.width
            height: root._off.text.length > 0 ? Math.max(15, Math.ceil(offText.implicitHeight)) : 0
            Text {
                id: offText
                objectName: "offsiteLine"
                width: root.pageWidth - 2 * root.padding - (root._off.figure.length > 0 ? Math.ceil(offFigure.implicitWidth) + 8 : 0)
                text: root._off.text
                wrapMode: Text.WordWrap
                maximumLineCount: 4
                elide: Text.ElideRight
                color: root._off.tone === "bad" ? Theme.error : (root._off.tone === "warn" ? Theme.warn : Theme.textMuted)
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Text {
                id: offFigure
                anchors.right: parent.right
                text: root._off.figure
                color: Theme.textMuted
                font.family: root.fontFamily
                font.pixelSize: 11
            }
        }
        Groove {
            fraction: root._off.fraction
        }
        Item {
            visible: root._error.length > 0
            width: parent.width
            height: root._error.length > 0 ? Math.ceil(errText.implicitHeight) : 0
            Text {
                id: errText
                width: root.pageWidth - 2 * root.padding
                wrapMode: Text.WordWrap
                text: root._error
                color: Theme.error
                font.family: root.fontFamily
                font.pixelSize: 11
            }
        }
        Item {
            visible: root._showModeTabs
            width: parent.width
            height: root._showModeTabs ? 32 : 0
            TabSelector {
                id: modeTabs
                objectName: "snapshotsModeTabs"
                y: 4
                width: parent.width
                height: 28
                fontFamily: root.fontFamily
                fontPixelSize: 11
                iconsVisible: false
                tabs: [
                    { id: "system", label: "System (@)" },
                    { id: "home", label: "Files (/home)" }
                ]
                onTabChanged: tabId => { root.viewMode = tabId; }
                Binding {
                    target: modeTabs
                    property: "currentTab"
                    value: root.viewMode
                }
            }
        }
    }

    // ---- pending rollback banner (btrfs) -------------------------------------------------------------------------
    Item {
        id: pendingBanner
        objectName: "pendingRollbackBanner"
        visible: root._rollbackPending
        x: root.padding
        y: root.padding + head.height + root.headGap
        width: root.width - 2 * root.padding
        height: root._rollbackPending ? Math.ceil(bannerCol.implicitHeight) + 24 : 0

        ShadowBox {
            anchors.fill: parent
            baseRadius: root.cardRadius
            surfaceColor: Theme.surface
            backgroundColor: Theme.listBox
            bevelColor: Theme.bevel
            shadowColor: Theme.accent
            bevelWidth: 1
            shadowWidth: 3
        }
        Column {
            id: bannerCol
            x: 12
            y: 12
            width: root.pageWidth - 2 * root.padding - 24
            spacing: 4

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: root.confirmRestart ? "Restart the machine now?" : ("Rollback to " + root._pendingLabel + " ready")
                color: Theme.textPrimary
                font.family: root.fontFamily
                font.pixelSize: 12
                font.bold: true
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: Words.PENDING_BANNER_SUB
                color: Theme.textMuted
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Item {
                width: 1
                height: 4
            }
            Row {
                spacing: 8
                height: 28
                RaisedButton {
                    objectName: root.confirmRestart ? "confirmRestartNowButton" : "pendingRestartButton"
                    text: root.confirmRestart ? "Restart now" : "Restart..."
                    height: 28
                    width: Math.ceil(implicitWidth)
                    fontFamily: root.fontFamily
                    surfaceColor: Theme.listBox
                    enabled: !root._busy
                    onClicked: {
                        if (root.confirmRestart) {
                            root.confirmRestart = false;
                            root.service.restartSystem();
                        } else {
                            root.confirmRestart = true;
                        }
                    }
                }
                RaisedButton {
                    objectName: root.confirmRestart ? "cancelRestartButton" : "pendingCancelButton"
                    text: root.confirmRestart ? "Not yet" : "Cancel"
                    height: 28
                    width: Math.ceil(implicitWidth)
                    fontFamily: root.fontFamily
                    surfaceColor: Theme.listBox
                    enabled: !root._busy && !root.runActive
                    onClicked: {
                        if (root.confirmRestart)
                            root.confirmRestart = false;
                        else
                            root.service.cancelRollback();
                    }
                }
            }
        }
    }

    readonly property real _contentTop: root.padding + head.height + root.headGap + root._bannerBlockH

    Text {
        id: emptyText
        visible: !root._inHomeMode && root._rows.length === 0 && text.length > 0 && !root._sheetOpen
        x: root.padding
        y: root._contentTop
        width: root.pageWidth - 2 * root.padding
        wrapMode: Text.WordWrap
        text: root._empty
        color: Theme.textMuted
        font.family: root.fontFamily
        font.pixelSize: 12
    }

    // ---- btrfs rollback confirmation sheet -----------------------------------------------------------------------
    Item {
        id: rollbackSheet
        objectName: "rollbackSheet"
        visible: root._sheetOpen
        x: root.padding
        y: root._contentTop
        width: root.width - 2 * root.padding
        height: root._sheetOpen ? Math.ceil(sheetCol.implicitHeight) + 24 : 0

        ShadowBox {
            anchors.fill: parent
            baseRadius: root.cardRadius
            surfaceColor: Theme.surface
            backgroundColor: Theme.listBox
            bevelColor: Theme.bevel
            shadowColor: Theme.border
            bevelWidth: 1
            shadowWidth: 3
        }
        Column {
            id: sheetCol
            x: 12
            y: 12
            width: root.pageWidth - 2 * root.padding - 24
            spacing: 6

            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: root._confirmRow ? ("Roll back to #" + root._confirmRow.short + " — " + root._confirmRow.title) : ""
                color: Theme.textPrimary
                font.family: root.fontFamily
                font.pixelSize: 12
                font.bold: true
            }
            Text {
                width: parent.width
                text: root._confirmRow ? Words.whenText(root._confirmRow.timeMs, root.nowMs).text : ""
                color: Theme.textMuted
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Rectangle {
                width: parent.width
                height: 1
                color: Theme.border
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: {
                    const pl = root._confirmPlan;
                    if (!pl)
                        return "Working out what changes...";
                    const back = pl.packagesBack || [];
                    const rest = pl.removedSince || [];
                    if (back.length + rest.length === 0)
                        return "Packages stay as they are; /etc and /var/lib inside @ revert to the snapshot.";
                    const all = back.concat(rest);
                    return "Puts " + all.length + (all.length === 1 ? " package" : " packages")
                        + " back (" + root._joinNames(all, 4) + ").";
                }
                color: Theme.textPrimary
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Text {
                visible: !!root._confirmPlan && (root._confirmPlan.newSince || []).length > 0
                width: parent.width
                wrapMode: Text.WordWrap
                text: root._confirmPlan && (root._confirmPlan.newSince || []).length > 0
                    ? "Installed since (removed): " + root._joinNames(root._confirmPlan.newSince, 4) + "."
                    : ""
                color: Theme.textMuted
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: root._confirmPlan && root._confirmPlan.kernelCross
                    ? "Restores /boot (ESP) from the snapshot's /.bootbackup."
                    : "Same kernel — /boot (ESP) is untouched."
                color: Theme.textMuted
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "Leaves /home, /var/log and the package cache untouched."
                color: Theme.textMuted
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Rectangle {
                id: qsWarnBox
                objectName: "quickshellWarning"
                readonly property bool _showWarn: !!root._confirmPlan && (root._confirmPlan.quickshell || []).length > 0
                visible: qsWarnBox._showWarn
                width: parent.width
                height: qsWarnBox._showWarn ? Math.ceil(qsWarnText.implicitHeight) + 14 : 0
                radius: 8
                color: Theme.headerBox
                border.width: 1
                border.color: Theme.border
                Text {
                    id: qsWarnText
                    x: 8
                    y: 7
                    width: parent.width - 16
                    wrapMode: Text.WordWrap
                    text: root._confirmPlan && (root._confirmPlan.quickshell || []).length > 0
                        ? "Changes " + root._confirmPlan.quickshell.join(", ") + " under the deployed shell — Super+Shift+F12 stays the rescue."
                        : ""
                    color: Theme.textPrimary
                    font.family: root.fontFamily
                    font.pixelSize: 11
                }
            }
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "Finishes at the next restart (cancellable until then)."
                color: Theme.textFaint
                font.family: root.fontFamily
                font.pixelSize: 11
            }
            Item {
                width: 1
                height: 2
            }
            Row {
                spacing: 8
                height: 30
                RaisedButton {
                    objectName: "sheetConfirmButton"
                    text: "Roll back"
                    height: 30
                    width: Math.ceil(implicitWidth)
                    fontFamily: root.fontFamily
                    surfaceColor: Theme.listBox
                    enabled: !root._busy && !root.runActive && !!root._confirmPlan && root._confirmPlan.ok !== false
                    onClicked: {
                        const s = root.confirmShort;
                        root.confirmShort = "";
                        root.service.rollback(s);
                    }
                }
                RaisedButton {
                    objectName: "sheetCancelButton"
                    text: "Keep current"
                    height: 30
                    width: Math.ceil(implicitWidth)
                    fontFamily: root.fontFamily
                    surfaceColor: Theme.listBox
                    onClicked: root.confirmShort = ""
                }
            }
        }
    }

    // ---- /home file history sub-view (btrfs snapper -c home) -----------------------------------------------------
    HomeHistoryView {
        id: homeView
        objectName: "homeHistoryView"
        visible: root._inHomeMode
        x: root.padding
        y: root._contentTop
        width: root.width - 2 * root.padding
        maxListHeight: Math.max(160, root.maxHeight - root._chrome - 44)
        service: root.service
        fontFamily: root.fontFamily
        cardRadius: root.cardRadius
        nowMs: root.nowMs
        busy: root._busy
    }

    // ---- the cards ----------------------------------------------------------------------------------------------
    Flickable {
        id: cardFlick
        x: root.padding - 3
        y: root._contentTop - 3
        width: root.width - 2 * root.padding + 6
        height: Math.max(0, root.height - y - root.padding - root._footBlockH + 3)
        visible: !root._inHomeMode && root._rows.length > 0 && !root._sheetOpen
        clip: true
        interactive: false
        contentWidth: width
        contentHeight: cards.height + 6

        Column {
            id: cards
            x: 3
            y: 3
            width: cardFlick.width - 6
            spacing: root.cardGap
            Repeater {
                id: cardsRepeater
                model: root.service ? root.service.model : null
                delegate: SnapshotRow {
                    id: card
                    required property string short
                    width: cards.width
                    row: root.service.rowOf(card.short, root._serial)
                    plan: root.service.undoPlans[card.short] ?? null
                    filesPlan: root.service.filesPlans[card.short] ?? null
                    backend: root._isBtrfs ? "btrfs" : "restic"
                    pendingTarget: root._pendingTo
                    open: root.openShort === card.short
                    runActive: root.runActive
                    busy: root._busy
                    nowMs: root.nowMs
                    fontFamily: root.fontFamily
                    cardRadius: root.cardRadius
                    openMs: root.openMs
                    onToggled: root.pick = card.open ? "-" : card.short
                    onWantsPlan: root.service.planUndo(card.short)
                    onWantsFiles: root.service.requestFiles(card.short)
                    onWantsEtcDiff: etcPath => root.service.requestEtcDiff(card.short, etcPath)
                    onTargetChanged: h => root.noteHeight(card.short, h)
                    onWakeAt: ms => clock.request(ms)
                    onUndoRequested: {
                        if (root._isBtrfs) {
                            root.service.planUndo(card.short);
                            root.confirmShort = card.short;
                        } else {
                            root.undoRequested(card.short);
                        }
                    }
                    onKeepRequested: on => root.service.keep(card.short, on)
                    onDeleteRequested: root.service.remove(card.short)
                }
            }
        }
    }
    ScrollDressing {
        anchors.fill: cardFlick
        visible: cardFlick.visible
        flick: cardFlick
        ground: Theme.surface
        fadeHeight: root.fadeHeight
    }

    // ---- btrfs foot line (D7: snapper's hourly/other snapshots + untouched sibling subvolumes) -------------------
    Text {
        id: footLine
        objectName: "snapperFootLine"
        visible: root._footText.length > 0
        x: root.padding
        y: root.height - root.padding - Math.ceil(footLine.implicitHeight)
        width: root.pageWidth - 2 * root.padding
        wrapMode: Text.WordWrap
        text: root._footText
        color: Theme.textFaint
        font.family: root.fontFamily
        font.pixelSize: 11
    }

    // What Escape takes back inside the page, before the popup puts the page away.
    EscapeLayers {
        id: escapes
        EscapeLayer { active: root.confirmShort !== ""; onBack: root.confirmShort = "" }
        EscapeLayer { active: root.confirmRestart; onBack: root.confirmRestart = false }
        EscapeLayer { active: root._inHomeMode; tries: () => homeView.stepBack() }
        EscapeLayer { active: root._inHomeMode; onBack: root.viewMode = "system" }
    }
    function stepBack(): bool {
        return escapes.handleEscape();
    }

    Component.onCompleted: if (root.service) {
        if (typeof root.service.refresh === "function")
            root.service.refresh();
        if (typeof root.service.look === "function")
            root.service.look();
    }
}
