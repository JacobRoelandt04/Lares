#!/usr/bin/env node
// silicon_shader_gen.js -- the shaders of silicon's two boards, by the board toolkit's generator on their scene descriptions:
//   node tools/dev/silicon_shader_gen.js [--check] [names]   =   node tools/dev/board_gen/gen.js silicon [--check] [names], and the same for silicon_solo
// `silicon` is the board with the graphics card (SceneGeometry.js), `silicon_solo` the one of a machine whose graphics are in the processor (SoloGeometry.js).
// Kept under this name because the gates (shell_gates.sh), tools/silicon/calibrate_overhead.sh, the docs and the generated headers name it.
// The machinery is tools/dev/board_gen/ (lib/), silicon's own tables are tools/dev/board_gen/scenes/silicon.js.
"use strict";
const { run } = require("./board_gen/gen.js");
const scene = require("./board_gen/scenes/silicon.js");
const solo = require("./board_gen/scenes/silicon_solo.js");
if (require.main === module)
    [scene, solo].forEach((s) => run(s, process.argv.slice(2)));
module.exports = { scene, solo };
