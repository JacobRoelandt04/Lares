.pragma library
.import "ComposeTable.js" as Table
// Compose.js -- what the keys of a sequence write: a dead key and its letter (' and e: é), the Compose key and what follows it. ComposeKeys.qml is how an
// item uses it. The sequences are X's own (ComposeTable.js), so a password reads as it did where it was set. A person's own ~/.XCompose is not read: the
// login screen knows nothing of it either.

// A dead key or the Compose key: Qt has them in X's order, Key_Multi_key at 0x01001120 and the dead ones from 0x01001250.
function starts(key) {
    return key === 0x01001120 || (key >= 0x01001250 && key <= 0x01001293);
}
// ... and as one character of a sequence, a sign from Unicode's private part.
function sign(key) {
    return String.fromCharCode(0xE000 + (key & 0xFFF));
}

var _tables = {};
// { ends: what a whole sequence writes, open: the beginnings of one }, of a locale: built when the first dead key is pressed.
function _of(locale) {
    const name = String(locale || "").split(/[.@]/)[0];
    const own = Table.OF[name] !== undefined ? name : "";
    if (_tables[own])
        return _tables[own];
    const ends = new Map(), open = new Set();
    for (const row of (Table.ALL + (own ? Table.OF[own] : "")).split("\n")) {
        const at = row.indexOf("\t");
        if (at <= 0)
            continue;
        const keys = row.slice(0, at);
        ends.set(keys, row.slice(at + 1));
        // (a locale's own, over the longer one that every other has)
        open.delete(keys);
        for (let n = 1; n < keys.length; n++)
            open.add(keys.slice(0, n));
    }
    return _tables[own] = { ends: ends, open: open };
}

// One key of a person's typing; `state` is { keys: "" }, theirs. Returns what the key writes: "" while a sequence goes on, what the sequence makes when
// it ends one, else its own text. A key that writes nothing (Shift, AltGr) adds nothing to it; one that does not fit ends it and stands for itself.
function write(state, locale, key, text) {
    const first = starts(key);
    if (!first && state.keys === "")
        return Table.ALONE[text] || text;
    const t = _of(locale);
    const keys = state.keys + (first ? sign(key) : text);
    // (open before ended: a locale's own longer sequence takes the place of a shorter one)
    state.keys = t.open.has(keys) ? keys : "";
    return state.keys !== "" ? "" : t.ends.has(keys) ? t.ends.get(keys) : text;
}
