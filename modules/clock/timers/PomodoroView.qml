pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components" as Common
import "../../common/theme"
import "../data/pomo_history.js" as PH

// The pomodoro view: how a phase hands over to the next (top-right), the
// focus duration in the lower-left corner and the two breaks stacked in the
// lower-right (set by the wheel, a right-click for the default). Start /
// Pause and Skip and Reset under it (two clicks each) are the card's shared
// actions.
TimerView {
    id: view

    // Touchpad travel per minute on a duration, and the pause after a minute.
    property real fieldPixelUnits: 1000
    property int fieldCooldownMs: 200
    // The three durations share one width, the widest of them: the stacked
    // pair then has exactly the focus field's footprint.
    readonly property real fieldW: Math.max(focusF.implicitWidth, shortF.implicitWidth, longF.implicitWidth)
    readonly property var modes: [
        { id: "wait", label: "Wait for me" },
        { id: "auto", label: "Auto" },
        { id: "breaksAuto", label: "Auto breaks" }
    ]

    function fieldAt(px, py) {
        const fields = [focusF, shortF, longF];
        for (const f of fields) {
            const q = f.mapFromItem(view, px, py);
            if (q.x >= 0 && q.y >= 0 && q.x < f.width && q.y < f.height)
                return f;
        }
        return null;
    }

    readonly property var _todaySummary: {
        if (!view.timers)
            return { sessions: 0, breakAvg: null };
        void view.timers.pomoHistorySerial;
        return view.timers.todayPomoSummary();
    }
    readonly property color _todayAccColor: {
        const t = PH.accuracyTier(view._todaySummary.breakAvg);
        return t === "ok" ? Theme.ok : t === "warn" ? Theme.warn : t === "bad" ? Theme.error : Theme.textFaint;
    }

    // Concise, airy daily readout tucked quietly under the "Pomodoro" title;
    // hidden when 0 sessions so a fresh day stays clean.
    Row {
        objectName: "pomoTodaySummary"
        visible: view._todaySummary.sessions > 0
        x: Math.round(view.padding + 2)
        y: Math.round(view.padding + 24)
        spacing: 5
        Text {
            text: view._todaySummary.sessions + " today"
            color: Theme.textFaint
            font.family: view.fontFamily
            font.pixelSize: 11
        }
        Text {
            visible: view._todaySummary.breakAvg !== null
            text: "\u00B7"
            color: Theme.textFaint
            font.family: view.fontFamily
            font.pixelSize: 11
        }
        Text {
            visible: view._todaySummary.breakAvg !== null
            text: PH.fmtPct(view._todaySummary.breakAvg)
            color: view._todayAccColor
            opacity: 0.85
            font.family: view.fontFamily
            font.pixelSize: 11
            font.bold: true
        }
    }

    Row {
        spacing: 8
        x: Math.round(view.side - view.padding - width)
        y: Math.round(view.padding)
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "next phase"
            color: Theme.textFaint
            font.family: view.fontFamily
            font.pixelSize: 11
        }
        TimerButton {
            text: {
                const m = view.modes.find(x => x.id === (view.timers ? view.timers.advanceMode : "wait"));
                return m ? m.label : "Wait for me";
            }
            onClicked: {
                const i = view.modes.findIndex(x => x.id === view.timers.advanceMode);
                view.timers.advanceMode = view.modes[(i + 1) % view.modes.length].id;
            }
        }
    }

    readonly property var _p: view.timers ? view.timers.pomodoro : null
    readonly property bool _isLongBreak: !!view._p
        && (view._p.state === "running" || view._p.state === "paused")
        && view._p.phase === "long"
    readonly property bool _canStopBlock: !!view._p && !view._isLongBreak && (
        view._p.state === "waiting"
        || ((view._p.state === "running" || view._p.state === "paused") && view._p.phase === "short")
        || (view._p.state === "paused" && view._p.phase === "focus"))
    readonly property string _slotMode: view._isLongBreak ? "cycle" : view._canStopBlock ? "stop" : "none"

    property bool _latchedCycle: false
    property bool _animateMode: false
    on_SlotModeChanged: {
        if (view._slotMode === "none")
            return;
        const nextCycle = view._slotMode === "cycle";
        // Only run the two-half handoff when swapping directly between the two
        // visible controls; entering from idle/focus snaps mode first so the
        // other control never flashes through on the way in.
        view._animateMode = view._slotF > 0.05 && nextCycle !== view._latchedCycle;
        view._latchedCycle = nextCycle;
    }
    property real _slotF: view._slotMode !== "none" ? 1 : 0
    Behavior on _slotF {
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }
    property real _modeF: view._latchedCycle ? 1 : 0
    Behavior on _modeF {
        enabled: view._animateMode
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }
    readonly property real _stopPresence: view._slotF * Math.max(0, 1 - 2 * view._modeF)
    readonly property real _cyclePresence: view._slotF * Math.max(0, 2 * view._modeF - 1)

    // Bottom-center escape mid-cycle or while waiting between phases: cleanly
    // ends the current block (preserving completed sessions, excusing any
    // active/completed break with no penalty).
    TimerButton {
        id: stopBlockBtn
        objectName: "pomoStopBlock"
        text: "Stop here"
        height: 28
        x: Math.round(view.cx - width / 2)
        y: Math.round(view.side - view.padding - height)
        opacity: view._stopPresence
        visible: view._stopPresence > 0.001
        enabled: view.current && view._canStopBlock
        onClicked: if (view.timers) view.timers.pomoStopBlock()
    }

    // During the long break at cycle end: choose whether to stop here (default,
    // so walking away never penalizes) or chain into another cycle.
    Item {
        id: cycleIntent
        objectName: "pomoCycleIntent"
        readonly property real _maxW: Math.max(180, Math.floor((view.side - 2 * view.padding - 2 * view.fieldW - 20) / 2) * 2)
        width: Math.min(218, cycleIntent._maxW)
        height: 28 + 5 + Math.ceil(afterLbl.implicitHeight)
        x: Math.round(view.cx - width / 2)
        y: Math.round(view.side - view.padding - height)
        opacity: view._cyclePresence
        visible: view._cyclePresence > 0.001
        enabled: view.current && view._isLongBreak

        Text {
            id: afterLbl
            x: Math.round((parent.width - implicitWidth) / 2)
            y: 0
            text: "after break"
            color: Theme.textFaint
            font.family: view.fontFamily
            font.pixelSize: 10
        }
        Common.TabSelector {
            id: cycleTabs
            objectName: "pomoCycleTabs"
            x: 0
            y: parent.height - height
            width: parent.width
            height: 28
            fontFamily: view.fontFamily
            fontPixelSize: 10
            swipeEnabled: false
            tabs: [
                { id: "stop", label: "Stop here" },
                { id: "continue", label: "Another cycle" }
            ]
            onTabChanged: id => {
                if (view.timers)
                    view.timers.setPomoContinueCycle(id === "continue");
            }
        }
        Binding {
            target: cycleTabs
            property: "currentTab"
            value: view._p && view._p.continueCycle ? "continue" : "stop"
        }
    }

    // The durations: focus alone in the lower-left corner, the two breaks
    // stacked in the lower-right in the same footprint -- the two corners
    // balance each other. A right-click puts one back to its default.
    MinuteField {
        id: focusF
        width: view.fieldW
        x: Math.round(view.padding)
        y: Math.round(view.side - view.padding - height)
        label: "focus"
        fontFamily: view.fontFamily
        pixelUnits: view.fieldPixelUnits
        cooldownMs: view.fieldCooldownMs
        valueMs: view.timers ? view.timers.focusMs : 0
        defaultMs: view.timers ? view.timers.defaultFocusMs : 0
        onChanged: ms => view.timers.focusMs = ms
    }
    Column {
        spacing: 6
        x: Math.round(view.side - view.padding - width)
        y: Math.round(view.side - view.padding - height)
        MinuteField {
            id: shortF
            width: view.fieldW
            compact: true
            label: "break"
            fontFamily: view.fontFamily
            pixelUnits: view.fieldPixelUnits
        cooldownMs: view.fieldCooldownMs
            valueMs: view.timers ? view.timers.shortMs : 0
            defaultMs: view.timers ? view.timers.defaultShortMs : 0
            onChanged: ms => view.timers.shortMs = ms
        }
        MinuteField {
            id: longF
            width: view.fieldW
            compact: true
            label: "long"
            fontFamily: view.fontFamily
            pixelUnits: view.fieldPixelUnits
        cooldownMs: view.fieldCooldownMs
            valueMs: view.timers ? view.timers.longMs : 0
            defaultMs: view.timers ? view.timers.defaultLongMs : 0
            onChanged: ms => view.timers.longMs = ms
        }
    }
}
