pragma ComponentBehavior: Bound

import QtQuick

import "../../../common/theme"
import "../../../common/components"
import "../../../common/popup"
import "SnapshotWords.js" as Words

// =============================================================================
// HomeHistoryView.qml -- the `/home` file-history sub-view inside SnapshotsPage (`snapper -c home`, contract section 12).
//
// Lets the user walk folders under `~`, spot deleted files from recent hourly snapshots, inspect distinct historical versions of a
// file or folder, and either restore a safe side-by-side copy (`Restore copy`, passwordless) or replace in place (`Replace...`,
// two-step inline confirmation -> safety `/home` snapshot + polkit `home-replace`).
// =============================================================================
Item {
    id: view

    property var service: null
    property string fontFamily: "Inter"
    property real cardRadius: 10
    property real maxListHeight: 340
    property real nowMs: Date.now()
    property bool busy: false
    property string confirmReplaceSnap: ""

    readonly property string _path: view.service ? String(view.service.homePath || "") : ""
    readonly property string _selected: view.service ? String(view.service.homeSelected || "") : ""
    readonly property var _entries: view.service && view.service.homeEntries instanceof Array ? view.service.homeEntries : []
    readonly property var _verData: view.service ? view.service.homeVersionsData : null
    readonly property var _versions: view._verData && view._verData.versions instanceof Array ? view._verData.versions : []
    readonly property string _notice: view.service ? String(view.service.homeNotice || "") : ""
    readonly property bool _inVersions: view._selected.length > 0
    readonly property bool _showUp: view._inVersions || view._path.length > 0
    readonly property bool _showFolderBtn: !view._inVersions && view._path.length > 0
    readonly property bool _hasNotice: view._notice.length > 0

    on_SelectedChanged: view.confirmReplaceSnap = ""

    EscapeLayers {
        id: escapes
        EscapeLayer { active: view.confirmReplaceSnap !== ""; onBack: view.confirmReplaceSnap = "" }
        EscapeLayer { active: view._inVersions && !!view.service; onBack: view.service.clearHomeSelection() }
        EscapeLayer { active: view._path !== "" && !!view.service; onBack: view.service.browseHome(view._path.slice(0, Math.max(0, view._path.lastIndexOf("/")))) }
    }
    function stepBack(): bool {
        return escapes.handleEscape();
    }

    readonly property real _listContentH: view._inVersions ? verCol.implicitHeight : entriesCol.implicitHeight
    readonly property real _boxH: Math.min(view.maxListHeight, Math.max(54, Math.ceil(view._listContentH) + 16))
    readonly property real _noticeBlockH: view._hasNotice ? noticeBox.height + 8 : 0
    implicitHeight: Math.ceil(crumbBar.height + 8 + view._noticeBlockH + view._boxH)

    // ---- breadcrumb + Up button ----------------------------------------------------------------------------------
    Item {
        id: crumbBar
        width: parent.width
        height: 28

        RaisedButton {
            id: upBtn
            objectName: "homeUpButton"
            visible: view._showUp
            height: 26
            y: 1
            width: view._showUp ? Math.ceil(implicitWidth) : 0
            text: view._inVersions ? "Back" : "Up"
            fontFamily: view.fontFamily
            surfaceColor: Theme.surface
            enabled: !view.busy
            onClicked: view.stepBack()
        }
        Text {
            id: crumbText
            objectName: "homeBreadcrumb"
            x: view._showUp ? upBtn.width + 8 : 0
            width: Math.max(0, parent.width - x - (view._showFolderBtn ? folderRestoreBtn.width + 8 : 0))
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            text: view._inVersions ? ("~/" + view._selected) : (view._path.length > 0 ? ("~/" + view._path + "/") : "~/")
            elide: Text.ElideMiddle
            color: Theme.textPrimary
            font.family: view.fontFamily
            font.pixelSize: 11
            font.bold: true
        }
        RaisedButton {
            id: folderRestoreBtn
            objectName: "homeFolderVersionsButton"
            visible: view._showFolderBtn
            anchors.right: parent.right
            y: 1
            height: 26
            width: view._showFolderBtn ? Math.ceil(implicitWidth) : 0
            text: "Folder history"
            fontFamily: view.fontFamily
            surfaceColor: Theme.surface
            enabled: !view.busy
            onClicked: if (view.service) view.service.inspectHomeFile(view._path)
        }
    }

    // ---- restore confirmation notice -----------------------------------------------------------------------------
    Rectangle {
        id: noticeBox
        objectName: "homeRestoreNotice"
        visible: view._hasNotice
        y: crumbBar.height + 8
        width: parent.width
        height: view._hasNotice ? Math.ceil(noticeText.implicitHeight) + 12 : 0
        radius: 8
        color: Theme.headerBox
        border.width: 1
        border.color: Theme.border
        Text {
            id: noticeText
            x: 8
            y: 6
            width: parent.width - 16
            wrapMode: Text.WordWrap
            text: view._notice
            color: Theme.textPrimary
            font.family: view.fontFamily
            font.pixelSize: 11
        }
    }

    // ---- carved container: folder browser OR version list --------------------------------------------------------
    Item {
        id: listFrame
        y: crumbBar.height + 8 + view._noticeBlockH
        width: parent.width
        height: view._boxH

        ShadowBox {
            anchors.fill: parent
            baseRadius: view.cardRadius
            surfaceColor: Theme.surface
            backgroundColor: Theme.listBox
            bevelColor: Theme.bevel
            shadowColor: Theme.border
            bevelWidth: 1
            shadowWidth: 3
        }

        Flickable {
            id: homeFlick
            anchors.fill: parent
            anchors.margins: 8
            clip: true
            interactive: false
            contentWidth: width
            contentHeight: view._inVersions ? verCol.implicitHeight : entriesCol.implicitHeight

            // 1. Folder entries
            Column {
                id: entriesCol
                visible: !view._inVersions
                width: homeFlick.width
                spacing: 2

                readonly property bool _empty: !view._inVersions && view._entries.length === 0

                Text {
                    visible: entriesCol._empty
                    width: parent.width
                    height: entriesCol._empty ? 34 : 0
                    verticalAlignment: Text.AlignVCenter
                    text: "No files found in this folder."
                    color: Theme.textMuted
                    font.family: view.fontFamily
                    font.pixelSize: 11
                }

                Repeater {
                    model: view._inVersions ? 0 : view._entries.length
                    delegate: Item {
                        id: erow
                        required property int index
                        readonly property var entry: view._entries[erow.index] ?? ({})
                        readonly property bool isDir: erow.entry.kind === "dir"
                        readonly property bool deleted: erow.entry.existsNow === false
                        signal clicked()
                        objectName: "homeEntry_" + String(erow.entry.name || erow.index)
                        width: entriesCol.width
                        height: 28
                        onClicked: {
                            if (!view.service)
                                return;
                            if (erow.isDir && !erow.deleted)
                                view.service.browseHome(String(erow.entry.relPath));
                            else
                                view.service.inspectHomeFile(String(erow.entry.relPath));
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: 6
                            color: rowArea.containsMouse ? Theme.panelSunk : "transparent"
                        }
                        Text {
                            id: ename
                            anchors.left: parent.left
                            anchors.leftMargin: 6
                            anchors.right: emeta.left
                            anchors.rightMargin: 8
                            height: parent.height
                            verticalAlignment: Text.AlignVCenter
                            text: String(erow.entry.name || "") + (erow.isDir ? "/" : "")
                            elide: Text.ElideRight
                            color: erow.deleted ? Theme.textMuted : (erow.isDir ? Theme.accent : Theme.textPrimary)
                            font.family: view.fontFamily
                            font.pixelSize: 11
                            font.bold: erow.isDir
                        }
                        Row {
                            id: emeta
                            anchors.right: parent.right
                            anchors.rightMargin: 6
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 6

                            Rectangle {
                                visible: erow.deleted
                                height: 15
                                width: erow.deleted ? Math.ceil(delPillText.implicitWidth) + 10 : 0
                                radius: 7
                                color: Theme.headerBox
                                Text {
                                    id: delPillText
                                    anchors.centerIn: parent
                                    text: "deleted"
                                    color: Theme.error
                                    font.family: view.fontFamily
                                    font.pixelSize: 10
                                    font.bold: true
                                }
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: erow.isDir ? "open" : Words.sizeText(erow.entry.size || 0)
                                color: Theme.textFaint
                                font.family: view.fontFamily
                                font.pixelSize: 10
                            }
                        }
                        MouseArea {
                            id: rowArea
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: erow.clicked()
                        }
                    }
                }
            }

            // 2. Distinct historical versions of the selected file/folder
            Column {
                id: verCol
                visible: view._inVersions
                width: homeFlick.width
                spacing: 6

                readonly property bool _empty: view._inVersions && view._versions.length === 0

                Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    text: view._verData && view._verData.existsNow === false
                        ? "Deleted from live /home — pick a snapshot below to bring it back."
                        : "Distinct versions in /home snapshots (Restore copy never overwrites):"
                    color: Theme.textMuted
                    font.family: view.fontFamily
                    font.pixelSize: 11
                }

                Text {
                    visible: verCol._empty
                    width: parent.width
                    height: verCol._empty ? 28 : 0
                    verticalAlignment: Text.AlignVCenter
                    text: "No snapshot versions recorded for this path yet."
                    color: Theme.textFaint
                    font.family: view.fontFamily
                    font.pixelSize: 11
                }

                Repeater {
                    model: view._inVersions ? view._versions.length : 0
                    delegate: Rectangle {
                        id: vcard
                        required property int index
                        readonly property var ver: view._versions[vcard.index] ?? ({})
                        readonly property bool isDeletedVer: vcard.ver.kind === "deleted"
                        readonly property string snapNum: String(vcard.ver.snap || "")
                        readonly property bool confirmingThis: view.confirmReplaceSnap !== "" && view.confirmReplaceSnap === vcard.snapNum
                        objectName: "homeVersion_" + vcard.snapNum
                        width: verCol.width
                        height: Math.ceil(vInner.implicitHeight) + 14
                        radius: 8
                        color: Theme.panelSunk
                        border.width: 1
                        border.color: Theme.border

                        Column {
                            id: vInner
                            x: 8
                            y: 7
                            width: vcard.width - 16
                            spacing: 4

                            Item {
                                width: parent.width
                                height: 16
                                Text {
                                    anchors.left: parent.left
                                    anchors.right: vsize.left
                                    anchors.rightMargin: 8
                                    height: parent.height
                                    verticalAlignment: Text.AlignVCenter
                                    text: {
                                        const sp = vcard.ver.firstSnap && vcard.ver.firstSnap !== vcard.snapNum
                                            ? ("#" + vcard.ver.firstSnap + "–#" + vcard.snapNum) : ("#" + vcard.snapNum);
                                        return sp + " · " + Words.whenText((vcard.ver.time || 0) * 1000, view.nowMs).text;
                                    }
                                    elide: Text.ElideRight
                                    color: Theme.textPrimary
                                    font.family: view.fontFamily
                                    font.pixelSize: 11
                                    font.bold: true
                                }
                                Text {
                                    id: vsize
                                    anchors.right: parent.right
                                    height: parent.height
                                    verticalAlignment: Text.AlignVCenter
                                    text: vcard.isDeletedVer ? "absent"
                                        : (vcard.ver.kind === "dir"
                                            ? ((vcard.ver.entryCount || 0) + " items")
                                            : Words.sizeText(vcard.ver.size || 0))
                                    color: vcard.isDeletedVer ? Theme.error : Theme.textMuted
                                    font.family: view.fontFamily
                                    font.pixelSize: 10
                                }
                            }

                            Row {
                                visible: !vcard.isDeletedVer
                                spacing: 6
                                height: !vcard.isDeletedVer ? 26 : 0

                                RaisedButton {
                                    objectName: "homeRestoreCopyButton_" + vcard.snapNum
                                    text: "Restore copy"
                                    height: 26
                                    width: Math.ceil(implicitWidth)
                                    fontFamily: view.fontFamily
                                    surfaceColor: Theme.panelSunk
                                    enabled: !view.busy
                                    onClicked: {
                                        view.confirmReplaceSnap = "";
                                        if (view.service)
                                            view.service.restoreHomeCopy(vcard.snapNum, view._selected);
                                    }
                                }
                                RaisedButton {
                                    objectName: vcard.confirmingThis
                                        ? ("homeConfirmReplaceButton_" + vcard.snapNum)
                                        : ("homeReplaceButton_" + vcard.snapNum)
                                    text: vcard.confirmingThis ? "Confirm replace" : "Replace..."
                                    height: 26
                                    width: Math.ceil(implicitWidth)
                                    fontFamily: view.fontFamily
                                    surfaceColor: Theme.panelSunk
                                    enabled: !view.busy
                                    onClicked: {
                                        if (vcard.confirmingThis) {
                                            view.confirmReplaceSnap = "";
                                            if (view.service)
                                                view.service.replaceHomeFile(vcard.snapNum, view._selected);
                                        } else {
                                            view.confirmReplaceSnap = vcard.snapNum;
                                        }
                                    }
                                }
                                RaisedButton {
                                    visible: vcard.confirmingThis
                                    text: "Cancel"
                                    height: 26
                                    width: vcard.confirmingThis ? Math.ceil(implicitWidth) : 0
                                    fontFamily: view.fontFamily
                                    surfaceColor: Theme.panelSunk
                                    onClicked: view.confirmReplaceSnap = ""
                                }
                            }
                        }
                    }
                }
            }
        }
        ScrollDressing {
            anchors.fill: homeFlick
            flick: homeFlick
            ground: Theme.listBox
            fadeHeight: 12
        }
    }
}
