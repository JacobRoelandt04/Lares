.pragma library

// Names.js -- a name somebody gave (a phone, a preset, a place), in any script, as two spellings of it meet. Pure: loadable under node.
//
//   words("Café - Bar 2")   ["café", "bar", "2"]: lower case, and what is no letter and no digit is a gap; [] when nothing else is in it
//   isWord(cp)              the code point is a letter or a digit
//
// Never by a-z and 0-9 alone: that leaves nothing of a name in Greek or in Chinese. Nor by \p{L}: Qt's JavaScript takes the pattern, and it
// never matches. So GAPS says what is none: punctuation, symbols, emoji, half a surrogate pair, the icon fonts' private range.
// tools/lib/names.py is the same rule with the same table (tools/dev/names_cases.js holds the two together).

var GAPS = [
    [0x0, 0x2f], [0x3a, 0x40], [0x5b, 0x60], [0x7b, 0xa9], [0xab, 0xb4], [0xb6, 0xb9], [0xbb, 0xbf], [0xd7, 0xd7], [0xf7, 0xf7],
    [0x60c, 0x60c], [0x61b, 0x61f], [0x66a, 0x66d], [0x6d4, 0x6d4], [0x964, 0x965], [0x2000, 0x2bff], [0x3000, 0x3004],
    [0x3008, 0x3020], [0x303d, 0x303f], [0x30fb, 0x30fb], [0xd800, 0xf8ff], [0xfe00, 0xfe0f], [0xff00, 0xff0f], [0xff1a, 0xff20],
    [0xff3b, 0xff40], [0xff5b, 0xff65], [0x1f000, 0x1faff]
];

function isWord(cp) {
    return !GAPS.some(function (g) { return cp >= g[0] && cp <= g[1]; });
}

function words(name) {
    // (a final sigma is lowered to another letter by Python and node than by Qt)
    var s = String(name === undefined || name === null ? "" : name).normalize("NFC").toLowerCase().replace(/\u03c2/g, "\u03c3");
    var out = "";
    for (const c of s)
        out += isWord(c.codePointAt(0)) ? c : " ";
    return out.split(" ").filter(function (w) { return w !== ""; });
}
