"use strict";
// scenes/silicon_solo.js -- silicon's other board, the one of a machine whose graphics are in the processor: silicon's own description and templates with
// SoloGeometry.js. Three of the shaders look at the board and are made again (silicon_solo_*); the board's vertex stage, the holograms and the sparks'
// fragment stage hold nothing of it and are the same files for both.
const path = require("path");
const base = require("./silicon.js");
const { geometry } = require("../lib/load_geometry.js");
const { v3 } = require("../lib/fmt.js");

const LABEL = "modules/silicon/scene/SoloGeometry.js";
const GEOM_JS = path.resolve(__dirname, "..", "..", "..", "..", LABEL);

module.exports = Object.assign({}, base, {
    name: "silicon_solo",
    resultName: "SILICON_SOLO_SHADER_GEN",
    geometryLabel: LABEL,
    geometrySourceLabel: LABEL,
    templates: ["silicon_board.frag", "silicon_glow.frag", "silicon_particles.vert"],
    outName: (n) => n.replace("silicon_", "silicon_solo_"),
    loadGeometry: () => geometry(GEOM_JS),
    // The templates' branches for the card stand in both boards' shaders. Here no part is one of the card's (an id no part has) and its numbers are the
    // other board's, read by nobody.
    preludeLines: (G) => {
        const card = base.loadGeometry();
        const have = G.PARTS.map((p) => p.name);
        const gone = card.PARTS.filter((p) => p.group === "card" && have.indexOf(p.name) < 0);
        return [...gone.map((p) => `#define PART_${p.name.toUpperCase()} -2`),
                ...base.preludeLines(Object.assign({}, G, { CARD: card.CARD, BRACKET: card.BRACKET, HDMI: card.HDMI })),
                `const vec3 ANCHOR_GPU_HOLO = ${v3(card.ANCHORS.gpuHolo)};`];
    },
    extentGrow: (p, G) => base.extentGrow(p, Object.assign({}, G, { HDMI: { travel: 0 } }))
});
