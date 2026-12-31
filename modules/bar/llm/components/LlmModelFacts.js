.pragma library
.import "../../../common/components/Bytes.js" as Bytes

// What the model picker's tip says about a model. Two sources and no opinion: what was measured on this machine (LlmSpeeds) and what
// the server says about the model (LlmBackend.models, from /api/show).

// "43 tokens a second here, all on the card, loads in 8 s"; null = nothing measured yet.
function measured(rec) {
    if (!rec || !(rec.tps > 0))
        return "Not measured here yet: its first answer does that";
    const parts = [(rec.tps < 9.95 ? rec.tps.toFixed(1) : String(Math.round(rec.tps))) + " tokens a second here"];
    if (rec.share >= 0.995)
        parts.push("all on the card");
    else if (rec.share > 0)
        parts.push(Math.max(1, Math.round(rec.share * 100)) + " % on the card");
    else if (rec.share === 0)
        parts.push("on the processor");
    if (rec.loadMs > 0)
        parts.push("loads in " + _seconds(rec.loadMs));
    return parts.join(", ");
}

function _seconds(ms) {
    const s = Math.max(1, Math.round(ms / 1000));
    return s < 60 ? s + " s" : Math.floor(s / 60) + " min" + (s % 60 > 0 ? " " + (s % 60) + " s" : "");
}

// The server's own words, one fact a line. What the row shows already (parameters, context, quantisation, abilities) is left out.
function described(m) {
    if (!m)
        return [];
    const out = [];
    if (m.base)
        out.push("Built on " + m.base + (m.maker && m.base.toLowerCase().indexOf(m.maker.toLowerCase()) < 0 ? " by " + m.maker : ""));
    if (m.expertCount > 0)
        out.push(m.expertUsed > 0 ? m.expertUsed + " of its " + m.expertCount + " experts work on each token" : m.expertCount + " experts");
    if (m.languages && m.languages.length > 0)
        out.push("Languages: " + m.languages.join(", "));
    const last = [];
    if (m.sizeBytes > 0)
        last.push(Bytes.formatBytes(m.sizeBytes, 1) + " on disk");
    if (m.license)
        last.push("licence " + m.license);
    if (last.length > 0)
        out.push(last.join(", "));
    return out;
}
