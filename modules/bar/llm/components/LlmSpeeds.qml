import QtQuick
import "../../../common/components"

// =============================================================================
// LlmSpeeds.qml -- how fast each model answers on this machine: a sibling of the conversation file (LlmStore), `<name>.speed.json`.
//
// One record per model, written by its last answer: { digest, tps, share, loadMs }.
//   tps      the server's own tokens per second of an answer of `minTokens` or more (a shorter one says little)
//   share    the part of the model that sat on the graphics card, 0 to 1; -1 = not known (LlmService reads it right after the answer)
//   loadMs   its last real load; an answer from a model that was loaded already leaves the figure standing
// `digest` is the model's blob: pulled again under the same name, it is another model and starts without figures.
// =============================================================================
StateFile {
    id: root

    property int minTokens: 32
    // Under this a load is the server finding the running model, not the weights (LlmTurn.loadFloorMs has the measurements).
    property real loadFloorMs: 250
    property var byModel: ({})

    function recordOf(model: string, digest: string): var {
        const r = root.byModel[model];
        return r && r.digest === digest ? r : null;
    }

    function noteAnswer(model: string, digest: string, stats: var, share: real): void {
        if (!model || !stats)
            return;
        const old = root.recordOf(model, digest);
        const timed = stats.tokensPerSecond > 0 && stats.evalTokens >= root.minTokens;
        const loaded = stats.loadMs > root.loadFloorMs;
        if (!timed && !loaded)
            return;
        root._put(model, {
            digest: digest,
            tps: timed ? Math.round(stats.tokensPerSecond * 10) / 10 : (old ? old.tps : 0),
            share: share,
            loadMs: loaded ? Math.round(stats.loadMs) : (old ? old.loadMs : 0)
        });
    }

    function noteShare(model: string, digest: string, share: real): void {
        const old = root.recordOf(model, digest);
        if (old && old.share !== share)
            root._put(model, Object.assign({}, old, { share: share }));
    }

    function _put(model: string, rec: var): void {
        const next = Object.assign({}, root.byModel);
        next[model] = rec;
        root.byModel = next;
        root.save();
    }

    function toState(): var {
        return { version: 1, models: root.byModel };
    }
    function fromState(o: var): var {
        const src = o.models;
        if (!src || typeof src !== "object")
            return false;
        const next = {};
        for (const k in src) {
            const r = src[k] || {};
            const share = Number(r.share);
            next[k] = { digest: String(r.digest || ""), tps: Number(r.tps) || 0, share: share >= 0 && share <= 1 ? share : -1, loadMs: Number(r.loadMs) || 0 };
        }
        root.byModel = next;
        return true;
    }
}
