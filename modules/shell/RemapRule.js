.pragma library

// RemapRule.js -- when ShellScreen's rise watch may remap its window (pure; node-tested: tools/dev/shell_remap_cases.js).
// A remap deletes the layer surface's QQuickWindow and builds a new one, so it is the last resort: a missing frame first gets ONE
// request for a frame, and then the window's earlier remaps count: `remaps`, oldest first, { at: ms, drew: a frame has begun since }.
//   One that brought no frame is not repeated for `cooldownMs`: another would not help either.
//   One that did is over: a window that is stale AGAIN was covered again (a game left and entered, a second popup over it), and to leave it is
//   a popup nobody sees and a game that gets no key. But never more than `atMost` in `cooldownMs`: a storm costs the render thread.

// How long the window must be left alone from `now`, in ms; 0: it may remap.
function pauseMs(remaps, now, cooldownMs, atMost) {
    const last = remaps[remaps.length - 1], first = remaps[remaps.length - atMost];
    return Math.max(0, last && !last.drew ? last.at + cooldownMs - now : 0, first ? first.at + cooldownMs - now : 0);
}

// "ask" the window for a frame | "remap" it | "skip" (a frame was asked for and did not come, but the window must be left alone).
function decide(asked, pause) {
    return !asked ? "ask" : pause > 0 ? "skip" : "remap";
}
