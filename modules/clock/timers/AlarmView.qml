pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls

import "../../common/components"
import "../../common/components/Mix.js" as Mix
import "../../common/theme"
import "../../common/locale"
import ".."

// The alarm view: + (top-right) adds one, the alarms in the band under the
// ring -- a time, its days, its toggle. A click on a row selects it (the dial
// then winds ITS time) and opens its label and Delete; a click on it again
// lets go. The days are clickable on every row. While an alarm rings, Stop
// and Snooze sit inside the ring.
TimerView {
    id: view

    // The alarm being edited (its id), or "". The card reads it.
    property string selected: ""
    property bool labelFocused: false
    property int _unfocusSerial: 0
    function unfocusLabel() {
        view._unfocusSerial += 1;
        view.labelFocused = false;
    }
    function deselect() {
        view.unfocusLabel();
        view.selected = "";
    }
    // Keep the newly added or selected alarm scrolled inside the viewport even
    // while its row is mid-expand (30 -> 62 px), so Label and Delete never stay
    // clipped below the fold.
    property bool _followSelected: false
    function _ensureSelectedVisible(animate) {
        if (view.selected === "" || !view.timers)
            return;
        const idx = view.timers._alarmIndex(view.selected);
        if (idx < 0)
            return;
        const rowY = view.listSlack + idx * (30 + alarmCol.spacing);
        const rowBottom = rowY + 62 + view.listSlack;
        const maxScroll = Math.max(0, alarmFlick.contentHeight - alarmFlick.height);
        let target = alarmFlick.contentY;
        if (rowBottom > target + alarmFlick.height)
            target = rowBottom - alarmFlick.height;
        if (rowY < target)
            target = Math.max(0, rowY - view.listSlack);
        target = Math.max(0, Math.min(maxScroll, target));
        if (Math.abs(target - alarmFlick.contentY) > 0.5) {
            if (animate) {
                scrollAnim.stop();
                scrollAnim.to = target;
                scrollAnim.start();
            } else {
                scrollAnim.stop();
                alarmFlick.contentY = target;
            }
        }
    }
    onSelectedChanged: {
        if (view.selected === "") {
            view.labelFocused = false;
            view._followSelected = false;
            followTimer.stop();
        } else {
            view._followSelected = true;
            followTimer.restart();
            Qt.callLater(() => view._ensureSelectedVisible(true));
        }
    }
    Timer {
        id: followTimer
        interval: 240
        onTriggered: {
            view._ensureSelectedVisible(true);
            view._followSelected = false;
        }
    }
    NumberAnimation {
        id: scrollAnim
        target: alarmFlick
        property: "contentY"
        duration: 200
        easing.type: Easing.OutCubic
    }
    // The day a week starts on, 0 = Sunday: the calendar's.
    property int weekStart: Notation.firstDay
    readonly property var dayLetters: ["S", "M", "T", "W", "T", "F", "S"]
    readonly property var ringing: view.timers ? view.timers.ringing.alarm : null
    // Room round the rows inside the list's clip. A row keeps its raised
    // parts (toggle, Delete, their shadows) 8 px inside its own rect, so the
    // only ink past it is a selected row's bevel, 1 px. Two pixels keep that,
    // and keep the fades' opaque ends out of the card's rounded corners --
    // the full shadow reach (6) puts the foot band's square end over them.
    readonly property real listSlack: 2
    // Where a row's days begin: after its time, which am / pm makes longer.
    readonly property real timeColumn: Notation.style.h12 ? 116 : 84
    listViewport: alarmFlick

    PlusButton {
        x: Math.round(view.side - view.padding - width - 4)
        y: Math.round(view.padding + 4)
        onClicked: {
            const d = new Date(view.timers.now() + 3600000);
            view.selected = view.timers.addAlarm(d.getHours(), 0, "", 0);
        }
    }

    Row {
        visible: !!view.ringing
        spacing: 8
        x: Math.round(view.cx - width / 2)
        y: view.innerY
        TimerButton {
            accent: true
            text: "Stop"
            onClicked: view.timers.dismiss("alarm")
        }
        TimerButton {
            text: "Snooze"
            visible: !!view.ringing && !view.ringing.missed
            onClicked: view.timers.snooze()
        }
    }

    // Empty state when no alarms exist yet (matches Calendar's "No appointments").
    Text {
        visible: !view.timers || view.timers.alarms.count === 0
        x: Math.round(view.padding)
        y: Math.round(view.bandTop + Math.max(0, (view.bandBottom - view.bandTop - implicitHeight) / 2))
        width: Math.round(view.side - 2 * view.padding)
        horizontalAlignment: Text.AlignHCenter
        text: "No alarms"
        color: Theme.textFaint
        font.family: view.fontFamily
        font.pixelSize: 12
    }

    // The list's clip is grown by `listSlack` on every side and the rows are
    // inset by it.
    Flickable {
        id: alarmFlick
        x: Math.round(view.padding - view.listSlack)
        y: Math.round(view.bandTop - view.listSlack)
        width: Math.round(view.side - 2 * view.padding + 2 * view.listSlack)
        height: Math.max(0, view.bandBottom - view.bandTop + 2 * view.listSlack)
        clip: true
        interactive: false
        contentWidth: width
        contentHeight: alarmCol.implicitHeight + 2 * view.listSlack

        Column {
            id: alarmCol
            x: view.listSlack
            y: view.listSlack
            width: alarmFlick.width - 2 * view.listSlack
            spacing: 4
            onImplicitHeightChanged: {
                if (view._followSelected)
                    view._ensureSelectedVisible(false);
            }
            Repeater {
                model: view.timers ? view.timers.alarms : null
                delegate: Item {
                    id: row
                    // The roles through `model`: a role named `enabled` as a
                    // required property would BE Item.enabled, and a disabled
                    // alarm would disable its own row -- toggle included.
                    required property var model
                    readonly property string aid: row.model.aid
                    readonly property int hour: row.model.hour
                    readonly property int minute: row.model.minute
                    readonly property string label: row.model.label
                    readonly property int days: row.model.days
                    readonly property bool on: row.model.enabled
                    readonly property bool snoozed: row.model.snoozeUntil > 0
                    readonly property bool isSel: view.selected === row.aid
                    property real _selF: row.isSel ? 1 : 0
                    Behavior on _selF {
                        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                    }
                    width: alarmCol.width
                    height: Math.round(30 + 32 * row._selF)

                    ShadowBox {
                        anchors.fill: parent
                        baseWidth: width
                        baseHeight: height
                        baseRadius: 10
                        visible: row._selF > 0.001
                        opacity: row._selF
                        backgroundColor: Theme.headerBox
                        bevelColor: Theme.headerBoxBevel
                        shadowColor: Theme.headerBoxShadow
                        bevelWidth: 1
                        shadowWidth: 3
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: view.selected = row.isSel ? "" : row.aid
                    }
                    // The time's ink follows the toggle, on its clock.
                    DigitCells {
                        x: 8
                        y: 5
                        text: Notation.clock(row.hour, row.minute)
                        fontFamily: view.fontFamily
                        pixelSize: 17
                        color: Mix.c(Theme.textFaint, Theme.textPrimary, toggle.position)
                    }
                    Row {
                        x: view.timeColumn
                        y: 7
                        spacing: 2
                        Repeater {
                            model: 7
                            delegate: Item {
                                id: day
                                required property int index
                                readonly property int weekday: (view.weekStart + day.index) % 7     // Date.getDay()'s
                                readonly property int bit: 1 << day.weekday
                                readonly property bool lit: (row.days & day.bit) !== 0
                                property real hoverF: dayHit.containsMouse ? 1 : 0
                                Behavior on hoverF {
                                    NumberAnimation {
                                        duration: 160
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                width: 16
                                height: 16
                                Rectangle {
                                    anchors.fill: parent
                                    radius: 5
                                    color: Theme.headerBox
                                    opacity: day.hoverF
                                }
                                Text {
                                    anchors.centerIn: parent
                                    text: view.dayLetters[day.weekday]
                                    color: day.lit ? Mix.c(Theme.accent, Theme.accentHover, day.hoverF)
                                                   : Mix.c(Theme.textFaint, Theme.textMuted, day.hoverF)
                                    font.family: view.fontFamily
                                    font.pixelSize: 11
                                    font.bold: day.lit
                                }
                                MouseArea {
                                    id: dayHit
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: view.timers.updateAlarm(row.aid, { days: row.days ^ day.bit })
                                }
                            }
                        }
                    }
                    Text {
                        visible: !row.isSel && (row.snoozed || row.label.length > 0)
                        x: view.timeColumn + 7 * 18 + 8
                        y: 8
                        width: Math.max(0, toggle.x - x - 8)
                        elide: Text.ElideRight
                        text: row.snoozed ? (row.label.length > 0 ? "snoozed \u00B7 " + row.label : "snoozed") : row.label
                        color: row.snoozed ? Theme.warn : Theme.textMuted
                        font.family: view.fontFamily
                        font.pixelSize: 11
                    }
                    // No day lit and no label: the alarm rings once.
                    Text {
                        visible: !row.isSel && !row.snoozed && row.label.length === 0 && row.days === 0
                        x: view.timeColumn + 7 * 18 + 8
                        y: 8
                        text: "once"
                        color: Theme.textFaint
                        font.family: view.fontFamily
                        font.pixelSize: 11
                    }
                    GrooveToggle {
                        id: toggle
                        x: Math.round(row.width - width - 8)
                        y: 6
                        checked: row.on
                        onToggled: on => view.timers.setAlarmEnabled(row.aid, on)
                    }
                    // Selected: the label to edit, and removal (smooth reveal).
                    Item {
                        id: editRow
                        x: 0
                        y: 30
                        width: row.width
                        height: Math.max(0, row.height - 30)
                        clip: true
                        visible: row._selF > 0.001
                        opacity: Math.max(0, (row._selF - 0.25) / 0.75)

                        Timer {
                            id: labelSaveTimer
                            interval: 250
                            onTriggered: {
                                if (labelField.text !== row.label)
                                    view.timers.updateAlarm(row.aid, { label: labelField.text });
                            }
                        }
                        Connections {
                            target: view
                            function on_UnfocusSerialChanged() {
                                if (labelField.activeFocus)
                                    labelField.focus = false;
                            }
                        }
                        TextField {
                            id: labelField
                            Keys.forwardTo: [labelKeys]
                            EditKeys {
                                id: labelKeys
                                target: labelField
                                selectAll: true          // a name field: Ctrl+A selects all, as the shell's other name fields
                            }
                            x: 8
                            y: 2
                            width: row.width - 16 - delBtn.width - 8
                            height: 24
                            leftPadding: 8
                            placeholderText: "Label"
                            font.family: view.fontFamily
                            font.pixelSize: 12
                            color: Theme.textPrimary
                            placeholderTextColor: Theme.textFaint
                            background: ShadowBox {
                                baseWidth: parent.width
                                baseHeight: parent.height
                                baseRadius: 7
                                backgroundColor: Theme.panelSunk
                                bevelColor: Theme.bevel
                                shadowColor: Theme.border
                                bevelWidth: 1
                                shadowWidth: 2.5
                            }
                            Binding {
                                target: labelField
                                property: "text"
                                value: row.label
                                when: !labelField.activeFocus
                            }
                            onActiveFocusChanged: {
                                if (activeFocus) {
                                    view.labelFocused = true;
                                } else {
                                    if (row.isSel)
                                        view.labelFocused = false;
                                    labelSaveTimer.stop();
                                    if (labelField.text !== row.label)
                                        view.timers.updateAlarm(row.aid, { label: labelField.text });
                                }
                            }
                            onTextEdited: labelSaveTimer.restart()
                            onAccepted: {
                                labelSaveTimer.stop();
                                if (labelField.text !== row.label)
                                    view.timers.updateAlarm(row.aid, { label: labelField.text });
                                labelField.focus = false;
                            }
                            Component.onDestruction: {
                                if (labelSaveTimer.running && view.timers && labelField.text !== row.label)
                                    view.timers.updateAlarm(row.aid, { label: labelField.text });
                            }
                        }
                        TimerButton {
                            id: delBtn
                            x: Math.round(row.width - width - 8)
                            y: 1
                            height: 26
                            text: "Delete"
                            onClicked: {
                                view.selected = "";
                                view.timers.removeAlarm(row.aid);
                            }
                        }
                    }
                }
            }
        }
    }
    ScrollDressing {
        anchors.fill: alarmFlick
        flick: alarmFlick
        wheelEnabled: view.listWheelEnabled
        ground: Theme.listBox
        fadeHeight: 18
        // The content ends in `listSlack` of empty room: a band is fully on
        // by the time a row reaches the clip, so none is cut under part cover.
        rampLength: view.listSlack
    }
}
