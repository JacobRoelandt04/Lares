#!/usr/bin/env node
"use strict";
// load_geometry.js -- a board's geometry module (a QML `.pragma library` with a json()) under node, its `.import`s followed.
//   const G = require("./load_geometry.js").geometry("<file.js>");
//   node tools/dev/board_gen/lib/load_geometry.js <file.js>            its JSON on stdout (the silkscreen's and the glyphs' makers)
const fs = require("fs");
const path = require("path");
const vm = require("vm");

// the module's top-level names, as QML's `.import "x.js" as Y` hands them out
function library(file) {
    const names = {};
    const src = fs.readFileSync(file, "utf8").replace(/^\.pragma.*$/m, "").replace(/^\.import\s+"([^"]+)"\s+as\s+(\w+).*$/gm, (m, rel, name) => {
        names[name] = library(path.join(path.dirname(file), rel));
        return "";
    });
    const ctx = vm.createContext(names);
    vm.runInContext(src, ctx, { filename: file });
    return ctx;
}

function geometry(file) {
    return JSON.parse(library(file).json());
}

if (require.main === module)
    process.stdout.write(library(process.argv[2]).json());
module.exports = { library, geometry };
