"""names.py -- a name somebody gave (a phone, a preset), in any script, as two spellings of it meet (modules/common/locale/Names.js is the same rule
and the same table; tools/dev/names_cases.js holds the two together).

    words("Café - Bar 2")   ["café", "bar", "2"]

Never by a-z and 0-9 alone: that leaves nothing of a name in Greek or in Chinese.
"""
import unicodedata

GAPS = [
    [0x0, 0x2f], [0x3a, 0x40], [0x5b, 0x60], [0x7b, 0xa9], [0xab, 0xb4], [0xb6, 0xb9], [0xbb, 0xbf], [0xd7, 0xd7], [0xf7, 0xf7],
    [0x60c, 0x60c], [0x61b, 0x61f], [0x66a, 0x66d], [0x6d4, 0x6d4], [0x964, 0x965], [0x2000, 0x2bff], [0x3000, 0x3004],
    [0x3008, 0x3020], [0x303d, 0x303f], [0x30fb, 0x30fb], [0xd800, 0xf8ff], [0xfe00, 0xfe0f], [0xff00, 0xff0f], [0xff1a, 0xff20],
    [0xff3b, 0xff40], [0xff5b, 0xff65], [0x1f000, 0x1faff]
]


def words(name):
    s = unicodedata.normalize("NFC", str(name or "")).lower().replace("\u03c2", "\u03c3")
    return [w for w in "".join(" " if any(a <= ord(c) <= b for a, b in GAPS) else c for c in s).split(" ") if w]
