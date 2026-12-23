pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"

// =============================================================================
// SiliconState.qml -- what silicon remembers between runs (never silicon.jsonc).
//
// $XDG_STATE_HOME/lares/silicon/state.json (overridable: `statePath`):
//   { version: 1, lastFullMs, ignoredApps: [app], muxOutcomeSeenAt, afterMuxMode }
//
//   lastFullMs        the last moment THIS SERVICE saw the pack full: it reaching its charge target and it leaving it, whichever
//                     is later (unix ms; 0 = never seen). UPower's history is not kept here: it is asked again every time
//   ignoredApps       Smart-mode apps the user chose "Ignore" for: never asked about again
//   muxOutcomeSeenAt  the request time (ms) of the last MUX record whose outcome the user saw,
//                     so a "reverted" notice is shown once
//   afterMuxMode      the GPU step (0 Integrated, 1 Smart, 2 Hybrid; null = none) wanted once the way back
//                     from dGPU-only has been restarted: the helper's request only says "hybrid", and the
//                     restart ends the shell, so the rest of what the user asked for is kept here, applied
//                     through cardwire once (SiliconService) and cleared
//
// How it is read and written (ensureLoaded, flush, persist): StateFile.
// =============================================================================
StateFile {
    id: root

    statePath: root.stateHome + "/silicon/state.json"

    property real lastFullMs: 0
    property var ignoredApps: []
    property real muxOutcomeSeenAt: 0
    property var afterMuxMode: null

    onLastFullMsChanged: root.save()
    onIgnoredAppsChanged: root.save()
    onMuxOutcomeSeenAtChanged: root.save()
    onAfterMuxModeChanged: root.save()

    function ignore(app) {
        if (typeof app !== "string" || app === "" || root.ignoredApps.indexOf(app) >= 0)
            return;
        root.ignoredApps = root.ignoredApps.concat([app]);
    }

    // ---- Private -------------------------------------------------------------
    function toState(): var {
        return {
            version: 1,
            lastFullMs: root.lastFullMs,
            ignoredApps: root.ignoredApps,
            muxOutcomeSeenAt: root.muxOutcomeSeenAt,
            afterMuxMode: root.afterMuxMode
        };
    }

    function fromState(o: var): var {
        if (typeof o.lastFullMs === "number" && isFinite(o.lastFullMs) && o.lastFullMs >= 0)
            root.lastFullMs = o.lastFullMs;
        if (Array.isArray(o.ignoredApps))
            root.ignoredApps = o.ignoredApps.filter(function (s) { return typeof s === "string" && s.length > 0; });
        if (typeof o.muxOutcomeSeenAt === "number" && isFinite(o.muxOutcomeSeenAt) && o.muxOutcomeSeenAt >= 0)
            root.muxOutcomeSeenAt = o.muxOutcomeSeenAt;
        if (o.afterMuxMode === 0 || o.afterMuxMode === 1 || o.afterMuxMode === 2)
            root.afterMuxMode = o.afterMuxMode;
        return true;
    }
}
