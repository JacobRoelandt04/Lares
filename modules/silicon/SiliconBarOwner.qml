pragma ComponentBehavior: Bound

import QtQuick

import "../common/popup"

// =============================================================================
// SiliconBarOwner.qml -- silicon's owner (docs/contracts/popup_owner.md; silicon's own contract, section 9): the wiring between the
// service (the facts, the targets, the intents), the bar's button and the popup.
//
//   THE HOST places a SiliconBarButton in its bar, sets the two facts only the bar knows (`vertical`, `barRotation`) and hands it here as
//   `anchorItem`. It does NOT wire the button further: this owner binds every fact the button draws, its `active` flag, its `clicked` and
//   its event pulse, so a host that also wired `onClicked` would toggle the popup twice.
//
//   the button's facts   the machine as it IS (the service's facts, never its targets): a write that is refused animates the popup's scene
//                        back and the bar never changed. `gpuMode` is the scene's STEP order (0 Integrated, 1 Smart, 2 Hybrid, 3 dGPU-only),
//                        mapped by the service from cardwire's own numbers and the MUX wiring. `gpuKnown` is false until cardwire and the
//                        helper have both answered: until then the GPU's glyph is not drawn, and the first mode snaps in.
//   the event pulse      the service's `batteryEvent(kind)` -> `button.pulse(kind)`
//   silicon switched off no service comes: the button is `plain` and the charge is the shell's battery reader's (`batteryReader`)
//
// THE REAL SERVICE CALLS pkexec AND THE REAL HELPER: a test, a render or a mockup hands in a SiliconMock.
//
// THE LOOK. `family` is silicon.jsonc's `look.family` ("material" 0, "blueprint" 1) and `secondarySide` its `look.secondarySide` (the
// engine's side for every secondary the popup opens: "far" | "start" | "end"), unless the mockup's panel overrides them; read live.
//
// HOW LARGE. The user's size is lares.jsonc's `scale.popups.silicon`, the engine's ratio for this popup; `sizeScale` is the module's own
// constant ON TOP of it, tuned in the silicon mockup: the popup draws itself that much larger or smaller (PopupStage), asks the engine for
// that much more room, and makes its layers at the scale it is drawn at.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "silicon"
    popup.prebuild: true

    property var batteryReader: null

    // How far the popup has come out, 0..1, for the entrance: its body's clock while it opens,
    // then its content's presence while it is open or moving.
    readonly property real openProgress: {
        const b = owner.popupMine ? owner.engine.thePopup : null;
        if (!b)
            return 0;
        if (b.phase === "opening")
            return Math.max(0, Math.min(1, b.t));
        return b.phase === "open" || b.phase === "moving" ? Math.max(0, Math.min(1, b.contentOpacity)) : 0;
    }

    // Which ends of the popup (where it will REST: its target box) lie against a perpendicular bar's face -- { start, end }, the left and
    // right ends of a popup hanging from a top or bottom bar. The dialogs use it to open out of that corner (SiliconPopup.flushEnds).
    readonly property var popupFlushEnds: {
        const r = { start: false, end: false };
        const eng = owner.engine;
        const P = owner.popupMine && eng ? eng.thePopup : null;
        const tb = P ? P.toBox : null;
        if (!tb || (P.edge !== "top" && P.edge !== "bottom"))
            return r;
        const tol = 1.5;
        // the bar must stand beside the popup's FOOT, where the dialog opens (the edge away from its own bar)
        const footY = P.edge === "top" ? tb.y1 : tb.y0;
        for (const b of eng.barsList) {
            if (!b || footY < b.absY || footY > b.absY + b.absH)
                continue;
            if (b.edge === "right" && Math.abs(tb.x1 - b.absX) <= tol)
                r.end = true;
            else if (b.edge === "left" && Math.abs(tb.x0 - (b.absX + b.absW)) <= tol)
                r.start = true;
        }
        return r;
    }

    // The face the popup's text is set in: Inter, the module default (a mockup dresses it in Audiowide).
    property string fontFamily: "Inter"

    // Where the popup's secondaries open: "" follows silicon.jsonc's look.secondarySide, "far" | "start" | "end" wins over it.
    property string secondarySideOverride: ""
    readonly property string _configSide: {
        const c = owner.service ? owner.service.config : null;
        const v = c && c.look ? c.look.secondarySide : "";
        return v === "start" || v === "end" ? v : "far";
    }
    readonly property string secondarySide: owner.secondarySideOverride === "far" || owner.secondarySideOverride === "start" || owner.secondarySideOverride === "end"
        ? owner.secondarySideOverride : owner._configSide

    // How large the popup is drawn on top of its popup ratio (lares.jsonc `scale.popups.silicon`, the size the user picks): a constant of
    // the module, 0.5 .. 2, tuned in the silicon mockup; 1 draws it at that ratio.
    property real sizeScale: 1

    // The board's family: -1 follows silicon.jsonc, 0 / 1 (Material, Blueprint) wins over it.
    property int familyOverride: -1
    readonly property int _configFamily: {
        const c = owner.service ? owner.service.config : null;
        return c && c.look && c.look.family === "blueprint" ? 1 : 0;
    }
    readonly property int family: owner.familyOverride >= 0 ? Math.min(1, owner.familyOverride) : owner._configFamily

    popupComponent: Component {
        SiliconPopup {
            vm: owner.service
            family: owner.family
            secondarySide: owner.secondarySide
            sizeScale: owner.sizeScale
            renderScale: owner.renderScale
            flushEnds: owner.popupFlushEnds
            defaultWidthFrom: owner.engine ? owner.engine.childWidthFrom : 0.5
            shown: owner.popupShown
            fontFamily: owner.fontFamily
            openProgress: owner.openProgress
            entranceEnabled: true
        }
    }

    // ---- the button's facts ---------------------------------------------------
    // One record, built from the service's facts; each Binding below reads one field of it.
    readonly property var button: owner.anchorItem
    readonly property var _facts: {
        const r = owner.batteryReader;
        if (!owner.service && r)
            return { percent: r.percent, charging: r.isCharging, plugged: r.plugged, limitOn: r.limitOn, limitPercent: r.targetPercent, lowAt: r.lowAt,
                     profile: 1, tweaked: false, cpuLoad: 0, gpuMode: 2, gpuInUse: false, gpuKnown: false, muxPending: false, lacks: ({}) };
        const s = owner.service;
        const b = s ? s.battery : null;
        const g = s ? s.gpu : null;
        const c = s ? s.cpu : null;
        return {
            percent: b ? b.pct : 0,
            charging: !!b && b.status === "Charging",
            plugged: !!b && b.ac === true,
            limitOn: !!b && b.limitOn === true,
            // the track is scaled to this while the limit is on (and to 100 with it off)
            limitPercent: b && b.limitOn === true ? b.limitPct : 80,
            lowAt: s && s.config ? s.config.battery.lowAt : 15,
            profile: s ? s.profileIndex : 1,
            tweaked: !!c && c.tweaked === true,
            cpuLoad: c && typeof c.loadPct === "number" ? Math.max(0, Math.min(1, c.loadPct / 100)) : 0,
            gpuMode: s ? s.gpuMode : 2,
            gpuInUse: !!g && g.inUse === true,
            // the mode is a fact once cardwire and the helper have answered (Model: gpu.known); a service that says nothing is known
            gpuKnown: !g || g.known !== false,
            muxPending: !!g && !!g.mux && g.mux.pending === true,
            lacks: s && s.lacks ? s.lacks : ({})
        };
    }
    readonly property bool _wired: !!owner.button && (!!owner.service || !!owner.batteryReader)

    Binding {
        target: owner.button
        property: "percent"
        value: owner._facts.percent
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "charging"
        value: owner._facts.charging
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "plugged"
        value: owner._facts.plugged
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "limitOn"
        value: owner._facts.limitOn
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "limitPercent"
        value: owner._facts.limitPercent
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "lowAt"
        value: owner._facts.lowAt
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "profile"
        value: owner._facts.profile
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "cpuLoad"
        value: owner._facts.cpuLoad
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "tweaked"
        value: owner._facts.tweaked
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "gpuMode"
        value: owner._facts.gpuMode
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "gpuInUse"
        value: owner._facts.gpuInUse
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "muxPending"
        value: owner._facts.muxPending
        when: owner._wired
    }
    // AFTER gpuMode / gpuInUse / muxPending (declaration order): the GPU's glyph is told the mode is known only once it holds it
    Binding {
        target: owner.button
        property: "gpuKnown"
        value: owner._facts.gpuKnown
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "lacks"
        value: owner._facts.lacks
        when: owner._wired
    }
    Binding {
        target: owner.button
        property: "active"
        value: owner.popupMine
        when: !!owner.button
    }

    Connections {
        target: owner.button
        ignoreUnknownSignals: true
        function onClicked() {
            owner.toggle();
        }
    }

    // A battery event plays one simple coloured pulse on the button.
    Connections {
        target: owner.service || owner.batteryReader
        ignoreUnknownSignals: true
        function onBatteryEvent(kind: string) {
            if (owner.button)
                owner.button.pulse(kind);
        }
    }
}
