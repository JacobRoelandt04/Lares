import QtQml

// One thing Escape can undo (EscapeLayers).
QtObject {
    // it is up now
    property bool active: true
    // the popup's side popup: put away only under lares.jsonc `"escape": "detail"`, else Escape closes both
    property bool detail: false
    // undo it
    signal back
    // instead of `back`, a layer that finds out at the press: a function that returns true when it took the key
    property var tries: null
}
