pragma ComponentBehavior: Bound

import QtQuick
import "../../common/components" as Common
import "../../common/components/Mix.js" as Mix
import "../../common/theme"
import "../data/pomo_history.js" as PH

// =============================================================================
// PomoCalendarPanel.qml -- simple daily / weekly / monthly Pomodoro body
// placed inside AppointmentList's body rectangle (below the ONE shared panel
// header and hairline) while the P overlay is active, so the panel box,
// weekday, date and top hairline never double-blend or dip during transitions.
// =============================================================================
Item {
    id: panel

    property var history: null
    property int historySerial: 0
    property date day: new Date()
    property int viewYear: (new Date()).getFullYear()
    property int viewMonth: (new Date()).getMonth()
    property int weekStart: 1
    property string fontFamily: "Audiowide"
    property color backgroundColor: Theme.panelSunk

    signal daySelected(var dateObj)
    signal breakExcusedToggled(string dateKey, int index)

    function _tierColor(avg) {
        const tier = PH.accuracyTier(avg);
        if (tier === "ok") return Theme.ok;
        if (tier === "warn") return Theme.warn;
        if (tier === "bad") return Theme.error;
        return Theme.textFaint;
    }

    readonly property var _dayKey: PH.dateKeyOfYMD(panel.day.getFullYear(), panel.day.getMonth(), panel.day.getDate())
    readonly property var _daySum: {
        void panel.historySerial;
        return PH.daySummary(panel.history, panel._dayKey);
    }
    readonly property var _weekSum: {
        void panel.historySerial;
        return PH.weekSummary(panel.history, panel.day, panel.weekStart);
    }
    readonly property var _monthSum: {
        void panel.historySerial;
        return PH.monthSummary(panel.history, panel.viewYear, panel.viewMonth);
    }
    readonly property var _weekdayLetters: {
        const base = ["S", "M", "T", "W", "T", "F", "S"];
        const out = [];
        for (let i = 0; i < 7; i++)
            out.push(base[(panel.weekStart + i) % 7]);
        return out;
    }

    // Selected day metrics: two carved mini-cards side by side
    Row {
        id: dayCards
        x: 0
        y: 4
        width: parent.width
        spacing: 8

        readonly property real cardW: Math.floor((width - spacing) / 2)

        Item {
            width: dayCards.cardW
            height: 62
            Common.ShadowBox {
                anchors.fill: parent
                baseWidth: width
                baseHeight: height
                baseRadius: 10
                backgroundColor: Theme.headerBox
                bevelColor: Theme.headerBoxBevel
                shadowColor: Theme.headerBoxShadow
                bevelWidth: 1
                shadowWidth: 2.5
            }
            Column {
                anchors.centerIn: parent
                spacing: 1
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: String(panel._daySum.sessions)
                    color: panel._daySum.sessions > 0 ? Theme.timerFocus : Theme.textFaint
                    font.pixelSize: 20
                    font.family: panel.fontFamily
                    font.bold: true
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: panel._daySum.sessions > 0 ? PH.fmtFocus(panel._daySum.focusMs) : "sessions"
                    color: Theme.textMuted
                    font.pixelSize: 10
                    font.family: panel.fontFamily
                }
            }
        }

        Item {
            width: dayCards.width - dayCards.cardW - dayCards.spacing
            height: 62
            Common.ShadowBox {
                anchors.fill: parent
                baseWidth: width
                baseHeight: height
                baseRadius: 10
                backgroundColor: Theme.headerBox
                bevelColor: Theme.headerBoxBevel
                shadowColor: Theme.headerBoxShadow
                bevelWidth: 1
                shadowWidth: 2.5
            }
            Column {
                anchors.centerIn: parent
                spacing: 1
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: PH.fmtPct(panel._daySum.breakAvg)
                    color: panel._tierColor(panel._daySum.breakAvg)
                    font.pixelSize: 20
                    font.family: panel.fontFamily
                    font.bold: true
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "breaks"
                    color: Theme.textMuted
                    font.pixelSize: 10
                    font.family: panel.fontFamily
                }
            }
        }
    }

    // Breaks list for the selected day (scrollable between dayCards and weekSection)
    Flickable {
        id: breakFlick
        x: 0
        anchors.top: dayCards.bottom
        anchors.topMargin: 8
        anchors.bottom: weekRule.top
        anchors.bottomMargin: 8
        width: parent.width
        clip: true
        interactive: false
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: breakCol.implicitHeight

        Column {
            id: breakCol
            width: breakFlick.width
            spacing: 4

            Text {
                visible: panel._daySum.breaks.length === 0
                width: parent.width
                topPadding: 14
                horizontalAlignment: Text.AlignHCenter
                text: panel._daySum.sessions > 0 ? "No breaks recorded" : "No sessions"
                color: Theme.textFaint
                font.pixelSize: 11
                font.family: panel.fontFamily
            }

            Repeater {
                model: panel._daySum.breaks.length
                delegate: Item {
                    id: brow
                    objectName: "pomoBreakRow"
                    required property int index
                    readonly property var b: panel._daySum.breaks[brow.index]
                    readonly property bool isExcused: !!(brow.b && brow.b.excused)
                    readonly property color col: brow.isExcused
                        ? Theme.textFaint
                        : panel._tierColor(brow.b ? brow.b.score : null)
                    property real _hoverF: browHit.containsMouse ? 1 : 0
                    Behavior on _hoverF {
                        NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                    }
                    width: breakCol.width
                    height: 22

                    Rectangle {
                        anchors.fill: parent
                        radius: 5
                        color: Theme.textPrimary
                        opacity: brow._hoverF * 0.08
                    }
                    Rectangle {
                        x: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 6
                        height: 6
                        radius: 3
                        color: brow.isExcused ? "transparent" : brow.col
                        border.width: brow.isExcused ? 1.25 : 0
                        border.color: brow.col
                        opacity: brow.isExcused ? 0.65 : 1
                    }
                    Text {
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: PH.fmtBreakLabel(brow.b)
                        color: brow.isExcused ? Theme.textMuted : Theme.textPrimary
                        font.pixelSize: 11
                        font.family: panel.fontFamily
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        text: brow.b
                            ? (brow.isExcused
                                ? PH.fmtBreakReason(brow.b.reason)
                                : PH.fmtBreakDelta(brow.b.plannedMs, brow.b.actualMs, brow.b.score))
                            : ""
                        color: brow.col
                        opacity: brow.isExcused ? 0.85 : 1
                        font.pixelSize: 10
                        font.family: panel.fontFamily
                        font.bold: !brow.isExcused
                    }
                    MouseArea {
                        id: browHit
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.breakExcusedToggled(panel._dayKey, brow.index)
                    }
                }
            }
        }
    }
    Common.ScrollDressing {
        anchors.fill: breakFlick
        flick: breakFlick
        ground: panel.backgroundColor
        fadeHeight: 14
    }

    Rectangle {
        id: weekRule
        x: 0
        width: parent.width
        anchors.bottom: weekSection.top
        anchors.bottomMargin: 8
        height: 1
        color: Mix.c(Theme.textFaint, Theme.surface, 0.5)
        opacity: 0.4
    }

    // Weekly rhythm + totals + monthly footer
    Column {
        id: weekSection
        x: 0
        width: parent.width
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 2
        spacing: 8

        Item {
            width: parent.width
            height: 16
            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "Week"
                color: Theme.textMuted
                font.pixelSize: 11
                font.family: panel.fontFamily
                font.bold: true
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: panel._weekSum.sessions + " \u00B7 " + PH.fmtFocus(panel._weekSum.focusMs)
                    + (panel._weekSum.breakAvg !== null ? " \u00B7 " + PH.fmtPct(panel._weekSum.breakAvg) : "")
                color: Theme.textPrimary
                font.pixelSize: 11
                font.family: panel.fontFamily
            }
        }

        // 7-day mini bar strip (clicking a day selects it on the calendar)
        Row {
            id: weekBars
            readonly property real colW: Math.floor((weekSection.width - 6 * spacing) / 7)
            readonly property int scaleMax: Math.max(4, panel._weekSum.maxSessions)
            width: 7 * colW + 6 * spacing
            anchors.horizontalCenter: parent.horizontalCenter
            height: 54
            spacing: 4

            Repeater {
                model: 7
                delegate: Item {
                    id: wcol
                    required property int index
                    readonly property var dsum: panel._weekSum.days[wcol.index]
                    readonly property bool isSel: wcol.dsum && wcol.dsum.date === panel._dayKey
                    readonly property real barMaxH: 30
                    readonly property real barH: wcol.dsum && wcol.dsum.sessions > 0
                        ? Math.max(4, Math.round(wcol.barMaxH * Math.min(1, wcol.dsum.sessions / weekBars.scaleMax)))
                        : 2
                    width: weekBars.colW
                    height: weekBars.height

                    // Adherence dot above the bar
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 0
                        width: 4
                        height: 4
                        radius: 2
                        visible: wcol.dsum && wcol.dsum.breakAvg !== null
                        color: panel._tierColor(wcol.dsum ? wcol.dsum.breakAvg : null)
                    }
                    // Session count bar
                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 6 + (wcol.barMaxH - height)
                        width: Math.min(14, wcol.width - 4)
                        height: wcol.barH
                        radius: Math.min(4, height / 2)
                        color: wcol.dsum && wcol.dsum.sessions > 0
                            ? (wcol.isSel ? Theme.accent : Theme.timerFocus)
                            : Theme.border
                        opacity: wcol.dsum && wcol.dsum.sessions > 0 ? (wcol.isSel ? 1.0 : 0.72) : 0.45
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: 40
                        text: panel._weekdayLetters[wcol.index]
                        color: wcol.isSel ? Theme.textPrimary : Theme.textFaint
                        font.pixelSize: 10
                        font.family: panel.fontFamily
                        font.bold: wcol.isSel
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (wcol.dsum) {
                                const dt = PH.parseDateKey(wcol.dsum.date);
                                if (dt)
                                    panel.daySelected(dt);
                            }
                        }
                    }
                }
            }
        }

        // Monthly summary line
        Item {
            width: parent.width
            height: 15
            Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                text: "Month"
                color: Theme.textFaint
                font.pixelSize: 10
                font.family: panel.fontFamily
            }
            Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: panel._monthSum.sessions + " sessions"
                    + (panel._monthSum.breakAvg !== null ? " \u00B7 " + PH.fmtPct(panel._monthSum.breakAvg) : "")
                color: Theme.textMuted
                font.pixelSize: 10
                font.family: panel.fontFamily
            }
        }
    }
}
