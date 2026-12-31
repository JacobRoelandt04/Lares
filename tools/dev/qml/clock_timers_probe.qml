pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import Quickshell

import "modules/common/components"
import "modules/common/scroll"
import "modules/common/theme"
import "modules/clock"
import "modules/clock/data"
import "modules/screentime/data"

// =============================================================================
// tools/dev/qml/clock_timers_probe.qml
// End-to-end probe for the clock feedback round:
//   - DigitCells rolling (countdown downward carry, stopwatch hundredths keep
//     prefix roll alive)
//   - Calendar hybrid S (screentime) & P (pomodoro) overlays + touchpad month
//     swipe + range refetch + EscapeLayers
//   - Alarm 17:60 immunity, ringing/disabled/repeating captions, direct segment
//     scroll, inline time edit + Shake refusal, Timers keyboard shortcuts
//   - TimerService pomodoro history tracking with break tolerance
//
// Runner: tools/dev/clock_timers_probe.sh (supports ARM=all).
// Bare smoke (no CLOCK_PROBE=1) quits cleanly at once.
// =============================================================================
Scope {
    id: root
    readonly property bool runProbe: (Quickshell.env("CLOCK_PROBE") ?? "") === "1"
    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("CT " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }

    // Pin the probe clock to 09:00 local so multi-cycle jumps never cross midnight regardless of wall time.
    TimerClock {
        id: clk
        offsetMs: new Date(2026, 5, 15, 9, 0, 0).getTime() - Date.now()
    }
    TimerService {
        id: svc
        clock: clk
        persist: false
    }
    MockCalendarData { id: mockCal }
    ScreentimeMock { id: stMock; latencyMs: 0; weeks: 12 }

    Window {
        id: win
        visible: root.runProbe
        width: 780
        height: 560
        color: Theme.surface

        ClockPopupContent {
            id: pop
            anchors.centerIn: parent
            eagerTimers: true
            calendarData: mockCal
            timers: svc
            screentime: stMock
            overlayTapMs: 220
            usageTintFadeMs: 10
        }

        // Dedicated DigitCells pair for precise roll mechanics verification.
        DigitCells {
            id: swCells
            visible: false
            text: "00:59.98"
            pixelSize: 36
            rolling: true
            rollMs: 320
            staggerMs: 50
            rollLength: swCells.text.indexOf(".")
            rollDirection: 1
        }
        DigitCells {
            id: cdCells
            visible: false
            text: "01:00"
            pixelSize: 36
            rolling: true
            rollMs: 320
            staggerMs: 50
            rollDirection: -1
        }
    }

    TestCase { id: tc; name: "ct"; when: false }

    property int stage: 0
    property var _swPlanBefore: null
    property real _swRollTBefore: 0
    property bool _captureWords: false
    property var _capturedFigs: []

    Connections {
        target: pop.timersCard
        ignoreUnknownSignals: true
        function on_WordsChanged() {
            if (root._captureWords && pop.timersCard)
                root._capturedFigs.push(pop.timersCard._words.figure);
        }
    }

    Timer {
        id: driver
        interval: 80
        running: true
        onTriggered: {
            if (!root.runProbe) {
                Qt.quit();
                return;
            }
            root.step();
        }
    }

    function _find(item, pred) {
        if (!item)
            return null;
        if (pred(item))
            return item;
        const ch = item.children || [];
        for (let i = 0; i < ch.length; i++) {
            const r = root._find(ch[i], pred);
            if (r)
                return r;
        }
        return null;
    }

    function step(): void {
        const card = pop.timersCard;
        if (root.stage === 0) {
            // --- 1. DigitCells rolling ---
            swCells.text = "01:00.00";
            cdCells.text = "00:59";
            root.check("roll: countdown carries downward",
                       cdCells._rollT === 0 && cdCells._plan[4].roll && cdCells._plan[3].roll && cdCells._plan[1].roll && cdCells.rollDirection === -1,
                       "rollT=" + cdCells._rollT);
            root.check("roll: stopwatch rolls mm:ss only",
                       swCells._rollT === 0 && swCells._plan[4].roll && !swCells._plan[6].roll && !swCells._plan[7].roll,
                       "p4=" + swCells._plan[4].roll + " p6=" + swCells._plan[6].roll);
            root._swPlanBefore = swCells._plan;
            root._swRollTBefore = swCells._rollT;
            root.stage = 1;
            driver.interval = 35;
            driver.restart();
        } else if (root.stage === 1) {
            swCells.text = "01:00.04";
            root.check("sw: hundredths keep prefix roll alive",
                       swCells._plan === root._swPlanBefore && swCells._rollT >= root._swRollTBefore && swCells._shown === "01:00.04",
                       "samePlan=" + (swCells._plan === root._swPlanBefore) + " t=" + swCells._rollT);

            // --- 2. Hybrid S key + touchpad swipe month change ---
            pop.currentTab = "calendar";
            pop.forceActiveFocus();
            tc.keyPress(Qt.Key_S);
            tc.keyRelease(Qt.Key_S);
            root.stage = 2;
            driver.interval = 100;
            driver.restart();
        } else if (root.stage === 2) {
            root.check("tap S: latched on", pop._tintLatched && pop._tintHeld, "latched=" + pop._tintLatched);
            root.check("tap S: tintMap populated", pop._tintMap !== null && Object.keys(pop._tintMap).length > 0, "");
            const beforeM = pop.calendar.viewMonth;
            const beforeAsk = stMock.counters.asked;
            const p = pop.calendar.mapToItem(win.contentItem, 200, 180);
            const chain = WheelHub.chainAt(win.contentItem, p.x, p.y);
            WheelHub.deliver(chain, win.contentItem, p.x, p.y, WheelHub.fingers(0, 0, Qt.ScrollBegin));
            for (let i = 0; i < 6; i++)
                WheelHub.deliver(chain, win.contentItem, p.x, p.y, WheelHub.fingers(20, 2, Qt.ScrollUpdate));
            WheelHub.deliver(chain, win.contentItem, p.x, p.y, WheelHub.fingers(0, 0, Qt.ScrollEnd));
            root.check("swipe while latched: month stepped", pop.calendar.viewMonth !== beforeM, "m=" + pop.calendar.viewMonth);
            root.check("swipe while latched: new range requested", stMock.counters.asked > beforeAsk, "before=" + beforeAsk + " after=" + stMock.counters.asked);
            const escS = pop.handleEscape();
            root.check("Escape: clears latched S", escS && !pop._tintLatched && !pop._tintHeld, "esc=" + escS);
            tc.keyPress(Qt.Key_S);
            pop.stepMonth(1);
            tc.keyRelease(Qt.Key_S);
            root.check("hold S + step: releases without latching", !pop._tintLatched && !pop._tintHeld, "");

            // --- 3. Pomodoro history, cycle-end intent, lock-away, Stop here, and Calendar P excuse toggle ---
            svc.focusMs = 25 * 60000;
            svc.shortMs = 5 * 60000;
            svc.longMs = 30 * 60000;
            svc.advanceMode = "wait";
            svc.pomoStart();
            clk.jump(25 * 60000 + 100);
            svc.pomoStart(); // start short break 1
            clk.jump(5 * 60000 + 45000); // 45 s overshoot -> within 1 min grace -> 100%
            svc.pomoStart(); // start focus 2
            const sum = svc.todayPomoSummary();
            root.check("pomo history: completed session + within-grace 100% break",
                       sum.sessions === 1 && sum.breakCount === 1 && sum.breakAvg === 1,
                       JSON.stringify(sum));

            // 3b. Lock past short break 2 end -> excused "away" (does not drag accuracy below 100%)
            clk.jump(25 * 60000 + 100); // focus 2 done
            svc.pomoStart(); // start short break 2
            clk.jump(60000); // +1 min into break
            svc.locked = true;
            clk.jump(15 * 60000); // locked through break end until +16 min
            svc.locked = false;
            clk.jump(20000);
            svc.pomoStart(); // start focus 3 after unlocking
            const sumAway = svc.todayPomoSummary();
            root.check("pomo lock away: locked past break end excused as 'away'",
                       sumAway.breakCount === 1 && sumAway.totalBreaks === 2 && sumAway.breakAvg === 1
                       && sumAway.breaks[1].excused && sumAway.breaks[1].reason === "away",
                       JSON.stringify(sumAway));

            // 3c. Mid-cycle Stop here cleanly ends block to idle with muted "paused" break
            clk.jump(25 * 60000 + 100); // focus 3 done
            svc.pomoStart(); // start short break 3
            clk.jump(2 * 60000);
            svc.pomoStopBlock();
            const sumStop = svc.todayPomoSummary();
            root.check("pomo Stop here: returns idle and excuses active break as 'paused'",
                       svc.pomodoro.state === "idle" && sumStop.sessions === 3
                       && sumStop.breakCount === 1 && sumStop.totalBreaks === 3
                       && sumStop.breaks[2].excused && sumStop.breaks[2].reason === "paused",
                       JSON.stringify(sumStop));

            // 3d. Long break default stop: never penalizes returning 50 min later
            svc.advanceMode = "breaksAuto";
            svc.pomoStart(); // fresh cycle focus 1
            for (let k = 0; k < 3; k++) {
                clk.jump(25 * 60000 + 100); // focus done -> short auto-starts
                clk.jump(5 * 60000 + 100);  // short done -> waiting
                svc.pomoStart();            // next focus
            }
            clk.jump(25 * 60000 + 100); // focus 4 done -> long break auto-starts (continueCycle === false)
            root.check("pomo long break: defaults to continueCycle=false",
                       svc.pomodoro.phase === "long" && svc.pomodoro.continueCycle === false,
                       JSON.stringify(svc.pomodoro));
            clk.jump(30 * 60000 + 100); // long break ends -> idle!
            const afterLongState = svc.pomodoro.state;
            clk.jump(18 * 60000); // 18m past long break end (48m total, inside 60m cap) -> must NOT penalize!
            svc.pomoStart();
            const sumLong = svc.todayPomoSummary();
            const lastLong = sumLong.breaks[sumLong.breaks.length - 1];
            root.check("pomo long break default stop: finishes idle & 50m later return never penalizes",
                       afterLongState === "idle" && lastLong.kind === "long"
                       && lastLong.excused === true && lastLong.reason === "ended" && sumLong.breakAvg === 1,
                       "state=" + afterLongState + " last=" + JSON.stringify(lastLong) + " avg=" + sumLong.breakAvg);

            // 3e. Long break with Another cycle (continueCycle=true): 45m overshoot IS graded, then 1-click Calendar P excuse restores 100%
            svc.pomoReset();
            svc.pomoStart();
            for (let k = 0; k < 3; k++) {
                clk.jump(25 * 60000 + 100);
                clk.jump(5 * 60000 + 100);
                svc.pomoStart();
            }
            clk.jump(25 * 60000 + 100); // focus 4 done -> long break running
            svc.setPomoContinueCycle(true);
            clk.jump(30 * 60000 + 100); // long break ends -> waiting for Focus 1 of cycle 2!
            root.check("pomo Another cycle: long break chains into waiting for Focus 1",
                       svc.pomodoro.state === "waiting" && svc.pomodoro.next && svc.pomodoro.next.phase === "focus" && svc.pomodoro.next.session === 0,
                       JSON.stringify(svc.pomodoro));
            clk.jump(15 * 60000); // procrastinate 15m at unlocked PC (total 45m -> 70%)
            svc.pomoStart();
            const sumPen = svc.todayPomoSummary();
            const penIdx = sumPen.breaks.length - 1;
            const penAvgBefore = sumPen.breakAvg;
            root.check("pomo Another cycle: unlocked 45m overshoot is graded (<100%)",
                       !sumPen.breaks[penIdx].excused && Math.abs(sumPen.breaks[penIdx].score - 0.7) < 0.02 && penAvgBefore < 1,
                       "score=" + sumPen.breaks[penIdx].score + " avg=" + penAvgBefore);
            svc.toggleBreakExcused(sumPen.date, penIdx);
            const sumExc = svc.todayPomoSummary();
            root.check("pomo manual excuse: one-click toggle excuses break & restores 100%",
                       sumExc.breaks[penIdx].excused && sumExc.breaks[penIdx].reason === "manual" && sumExc.breakAvg === 1,
                       "avg=" + sumExc.breakAvg + " brk=" + JSON.stringify(sumExc.breaks[penIdx]));
            svc.toggleBreakExcused(sumPen.date, penIdx);
            root.check("pomo manual excuse: second click restores exact penalized avg",
                       !svc.todayPomoSummary().breaks[penIdx].excused && Math.abs(svc.todayPomoSummary().breakAvg - penAvgBefore) < 1e-6,
                       "avg=" + svc.todayPomoSummary().breakAvg);
            svc.advanceMode = "wait";
            svc.pomoReset();

            tc.keyPress(Qt.Key_P);
            tc.keyRelease(Qt.Key_P);
            root.stage = 3;
            driver.interval = 80;
            driver.restart();
        } else if (root.stage === 3) {
            root.check("tap P: latched on", pop._pomoLatched && pop._pomoActive, "latched=" + pop._pomoLatched);

            // Pomo overlay shares AppointmentList's header: weekday/date never dip while P is active or mid-transition
            const tag = root._find(pop, it => it.objectName === "appointmentOverlayTag");
            const apptList = tag ? tag.parent : null;
            const headerCol = apptList ? root._find(apptList, it => it.children && it.children.length === 2 && it.children[0].text !== undefined && it.children[0].font && it.children[0].font.pixelSize === 22) : null;
            const fullHeaderOk = !!apptList && !!headerCol
                && apptList.opacity === 1 && headerCol.opacity === 1 && headerCol.children[0].opacity === 1;
            if (apptList)
                apptList.overlayExtent = 0.5;
            const midOk = fullHeaderOk && !!apptList
                && apptList.opacity === 1 && headerCol.opacity === 1 && headerCol.children[0].opacity === 1
                && apptList._bodyPresence === 0 && apptList._overlayPresence === 0;
            root.check("pomo overlay: weekday header never fades mid-transition", midOk,
                       "listOp=" + (apptList ? apptList.opacity : -1) + " headOp=" + (headerCol ? headerCol.opacity : -1)
                       + " bodyP=" + (apptList ? apptList._bodyPresence : -1) + " ovP=" + (apptList ? apptList._overlayPresence : -1));
            if (apptList)
                apptList.overlayExtent = Qt.binding(() => pop._pomoF);
            root.check("pomo overlay: Pomo tag visible on shared header at full extent",
                       !!tag && tag.visible && tag.text === "Pomo" && apptList._overlayPresence === 1 && apptList._bodyPresence === 0,
                       "tag=" + (tag ? tag.text + "/" + tag.visible : "null"));

            root.check("Escape: clears latched P", pop.handleEscape() && !pop._pomoLatched, "");

            // --- 4. Uniform centered dial across all 4 timer views ---
            pop.currentTab = "timers";
            const dial = root._find(card, it => it.radius !== undefined && it.figure !== undefined && it.figureEditable !== undefined);
            const dialRadii = [];
            const dialYs = [];
            for (let v = 0; v < 4; v++) {
                card.showView(v);
                card.pin(1);
                dialRadii.push(dial ? dial.radius : -1);
                dialYs.push(dial ? dial.y : -1);
            }
            root.check("dial: uniform centered radius and y across all 4 views",
                       !!dial && dialRadii.every(r => r === dialRadii[0]) && dialYs.every(y => y === dialYs[0]),
                       "r=" + JSON.stringify(dialRadii) + " y=" + JSON.stringify(dialYs));

            // --- 5. Rescaling button text has zero horizontal jitter (Start <-> Start focus) ---
            svc.pomodoro = { state: "waiting", phase: "short", session: 0, phaseMs: 0, startedAt: 0, endsAt: 0, remainMs: 0,
                             pieces: [{ focus: 1, brk: 1 }, { focus: 0, brk: 0 }, { focus: 0, brk: 0 }, { focus: 0, brk: 0 }],
                             next: { phase: "focus", session: 1 } };
            const primBtn = root._find(card, it => it.objectName === "timersPrimary");
            const primLbl = primBtn ? root._find(primBtn, it => it.text !== undefined && it.font !== undefined) : null;
            const growXs = [];
            let oddGrow = 0;
            card.showView(0);
            card.pin(1);
            card.showView(1);
            for (let i = 0; i <= 40; i++) {
                card.pin(i / 40);
                if (primBtn) {
                    if (primBtn.width % 2 !== 0)
                        oddGrow++;
                    if (primLbl)
                        growXs.push(primLbl.mapToItem(card, 0, 0).x);
                }
            }
            const shrinkXs = [];
            card.showView(0);
            for (let i = 0; i <= 40; i++) {
                card.pin(i / 40);
                if (primLbl)
                    shrinkXs.push(primLbl.mapToItem(card, 0, 0).x);
            }
            const gSpan = growXs.length ? Math.max(...growXs) - Math.min(...growXs) : 99;
            const sSpan = shrinkXs.length ? Math.max(...shrinkXs) - Math.min(...shrinkXs) : 99;
            root.check("button rescale: Start->Start focus zero screenX jitter",
                       gSpan === 0 && sSpan === 0 && oddGrow === 0,
                       "growSpan=" + gSpan + " shrinkSpan=" + sSpan + " oddW=" + oddGrow);
            svc.pomoReset();

            // --- 5b. Start & Resume never flash >remaining figure (e.g. 25:01 / 24:35 / 05:03) ---
            card.showView(1);
            card.pin(1);
            clk.jump(3000); // sit idle 3 s so card.now lags real clock
            root._capturedFigs = [];
            root._captureWords = true;
            svc.pomoStart();
            const pomoStartFigs = root._capturedFigs.slice();
            clk.jump(30000); // 30 s elapsed -> 24:30 left
            svc.pomoPause();
            clk.jump(5000); // paused 5 s -> card.now frozen
            root._capturedFigs = [];
            svc.pomoStart(); // resume
            const pomoResumeFigs = root._capturedFigs.slice();
            svc.pomoReset();
            card.showView(0);
            card.pin(1);
            svc.setCountdown(5 * 60000);
            clk.jump(3000); // sit idle 3 s on Countdown
            root._capturedFigs = [];
            svc.start();
            const cdStartFigs = root._capturedFigs.slice();
            root._captureWords = false;
            svc.reset();
            const noPomoSpike = pomoStartFigs.length > 0 && pomoStartFigs.every(f => f === "25:00");
            const noResumeSpike = pomoResumeFigs.length > 0 && pomoResumeFigs.every(f => f <= "24:30");
            const noCdSpike = cdStartFigs.length > 0 && cdStartFigs.every(f => f === "05:00");
            root.check("start/resume: never flashes stale >remaining figure",
                       noPomoSpike && noResumeSpike && noCdSpike,
                       "pomo=" + JSON.stringify(pomoStartFigs) + " resume=" + JSON.stringify(pomoResumeFigs) + " cd=" + JSON.stringify(cdStartFigs));

            // --- 6. Alarms: 17:60 immunity, disabled, repeating, ringing, segment scroll, touchpad sensitivity, inline edit ---
            card.showView(3);
            card.pin(1);
            const aid = svc.addAlarm(17, 55, "Train", 0);
            card.panels[3].selected = aid;
            // Simulate dragging into 17:59.7 (1079.7 min) where old Math.floor/Math.round yielded "17:60"
            card._windView = 3;
            card._windPreview = 1079.7;
            card._setAlarmMinutes(Math.round(1079.7 / 5) * 5);
            const figNearHour = card._words.figure;
            root.check("alarm: never displays 17:60",
                       figNearHour.indexOf(":60") < 0 && figNearHour === "18:00",
                       "got=" + figNearHour);
            card._windPreview = -1;
            card._windView = -1;

            // Its days begin where the calendar's week does, and each keeps its own day (Date.getDay()'s bit)
            const weeks = [];
            for (const first of [0, 1, 6]) {
                pop.weekStart = first;
                const row = [];
                root._find(card, it => {
                    if (it.weekday !== undefined && it.bit !== undefined)
                        row.push(it.children.filter(c => c.text !== undefined)[0].text + it.weekday + (it.bit === 1 << it.weekday ? "" : "!"));
                    return false;
                });
                weeks.push(row.join(""));
            }
            root.check("alarm: its days begin where the week does", weeks.join(" ") === "S0M1T2W3T4F5S6 M1T2W3T4F5S6S0 S6S0M1T2W3T4F5", weeks.join(" "));
            // Disabled selected alarm says "off"
            svc.setAlarmEnabled(aid, false);
            root.check("alarm: disabled caption is 'off'", card._words.caption === "off", "cap=" + card._words.caption);
            svc.setAlarmEnabled(aid, true);

            // Direct segment scroll (mouse notches): seg 0 = +1h, seg 1 = +1m
            card.stepFigure(0, 120, false, Qt.NoModifier);
            card.stepFigure(1, 120, false, Qt.NoModifier);
            root.check("alarm: segment scroll adjusts HH and MM",
                       card._words.figure === "19:01", "got=" + card._words.figure);

            // Touchpad burst over alarm minutes (including a zero-pixelDelta touch frame) steps at most 1 min
            const figPt = dial.mapToItem(win.contentItem, dial.cx + 26, dial.cy + dial.figureOffsetY);
            const figChain = WheelHub.chainAt(win.contentItem, figPt.x, figPt.y);
            WheelHub.deliver(figChain, win.contentItem, figPt.x, figPt.y, WheelHub.fingers(0, 0, Qt.ScrollBegin));
            for (let i = 0; i < 12; i++) {
                const ev = i === 5
                    ? { x: 0, y: 0, angleDelta: Qt.point(0, 240), pixelDelta: Qt.point(0, 0), phase: Qt.ScrollUpdate,
                        modifiers: Qt.NoModifier, buttons: Qt.NoButton, inverted: false, device: "touch",
                        notches: Qt.point(0, 0), steps: 0, click: false, accepted: true }
                    : WheelHub.fingers(0, 20, Qt.ScrollUpdate);
                WheelHub.deliver(figChain, win.contentItem, figPt.x, figPt.y, ev);
            }
            WheelHub.deliver(figChain, win.contentItem, figPt.x, figPt.y, WheelHub.fingers(0, 0, Qt.ScrollEnd));
            root.check("touchpad burst: alarm steps at most 1 min",
                       card._words.figure === "19:02", "got=" + card._words.figure);

            // Mouse wheel notch over alarm minutes steps exact 1 min
            WheelHub.deliver(figChain, win.contentItem, figPt.x, figPt.y,
                             { x: 0, y: 0, angleDelta: Qt.point(0, 120), pixelDelta: Qt.point(0, 0), phase: Qt.NoScrollPhase,
                               modifiers: Qt.NoModifier, buttons: Qt.NoButton, inverted: false, device: "wheel",
                               notches: Qt.point(0, 1), steps: -1, click: false, accepted: true });
            pop._endGesture();
            root.check("mouse wheel: alarm steps exact 1 min per notch",
                       card._words.figure === "19:03", "got=" + card._words.figure);

            // Inline edit commit valid & refuse invalid "17:60"
            card._openFigureEdit();
            card._commitFigureEdit("730");
            root.check("alarm: inline edit '730' -> 07:30",
                       card._words.figure === "07:30" && !card.editingFigure, "got=" + card._words.figure);
            card._openFigureEdit();
            card._commitFigureEdit("17:60");
            root.check("alarm: inline edit refuses '17:60'",
                       card._words.figure === "07:30" && card.editingFigure, "got=" + card._words.figure + " ed=" + card.editingFigure);
            root.check("Escape: cancels inline edit", pop.handleEscape() && !card.editingFigure, "");

            // Ringing one-shot alarm displays its own time & label even when auto-disabled & deselected
            card.panels[3].selected = "";
            svc.setAlarmEnabled(aid, false);
            svc.ringing = ({ alarm: { id: aid, at: clk.now(), missed: false } });
            root.check("ringing alarm: shows its own time & label",
                       card._words.figure === "07:30" && card._words.caption === "Train",
                       "fig=" + card._words.figure + " cap=" + card._words.caption);
            svc.dismiss("alarm");

            // Sub-minute countdown duration text never says "0 min"
            root.check("countdown: 30s _dur says '30 s'", svc._dur(30000) === "30 s", svc._dur(30000));

            // Timers keyboard shortcuts
            pop.forceActiveFocus();
            tc.keyPress(Qt.Key_1); tc.keyRelease(Qt.Key_1);
            root.check("key 1: jumps to Timer view", card.viewIndex === 0, "v=" + card.viewIndex);
            tc.keyPress(Qt.Key_3); tc.keyRelease(Qt.Key_3);
            root.check("key 3: jumps to Stopwatch view", card.viewIndex === 2, "v=" + card.viewIndex);
            tc.keyPress(Qt.Key_Space); tc.keyRelease(Qt.Key_Space);
            root.check("Space: starts stopwatch", svc.stopwatch.state === "running", svc.stopwatch.state);
            tc.keyPress(Qt.Key_L); tc.keyRelease(Qt.Key_L);
            root.check("L: records lap", svc.laps.count === 1, "laps=" + svc.laps.count);
            tc.keyPress(Qt.Key_R); tc.keyRelease(Qt.Key_R);
            root.check("R: resets stopwatch", svc.stopwatch.state === "idle" && svc.laps.count === 0, svc.stopwatch.state);

            console.log("CT RESULT " + (root.fails === 0 && root.checks > 0 ? "PASS" : "FAIL")
                        + " (" + (root.checks - root.fails) + "/" + root.checks + " checks)");
            Qt.quit();
        }
    }
}
