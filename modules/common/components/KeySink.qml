import QtQuick

// =============================================================================
// KeySink.qml -- for an item that takes a query without a text field: letters typed straight at a list.
//
// Qt gives what a DEAD KEY (´ and e: é), the Compose key or an input method writes to a TEXT FIELD alone. An Item that has the focus hears an event
// without text, and where ', ", ~ and ^ are dead keys it never hears those: 2^8 is 28. So this is a text field inside that item, which nobody sees:
//
//     Item {                                  // the host: its Keys, its focus calls, all as they were
//         Keys.onPressed: e => ...
//         KeySink { onTyped: text => ... }    // what was composed; the keys it was made with are not heard by the host
//     }
//
// It takes the focus whenever the host itself gets it, and hands every key to the host and up from there, as if the host had it. A host asks
// `activeFocus` of this field, not of itself. `enabled` false where letters are commands: an input method would write with them.
//
// NEVER FOR A PASSWORD, nor for a terminal: an input method stands in between, and while the shell is busy what was composed overtakes the letters
// typed before it. ComposeKeys has them in order.
// =============================================================================
TextInput {
    id: root

    // the item whose Keys hears the keys
    property Item host: root.parent
    signal typed(text: string)

    // (a turn later: inside the window's own signal Qt goes on to tell its input method that the host has the focus)
    readonly property bool _asked: root.enabled && root.host !== null && root.Window.activeFocusItem === root.host
    on_AskedChanged: Qt.callLater(root._take)
    function _take(): void {
        if (root._asked)
            root.forceActiveFocus();
    }

    width: 0
    height: 0
    opacity: 0
    // no caret: a blinking one draws a frame twice a second
    onCursorVisibleChanged: if (root.cursorVisible) root.cursorVisible = false

    Keys.forwardTo: {
        const line = [];
        for (let i = root.host; i; i = i.parent)
            line.push(i);
        return line;
    }
    Keys.onPressed: event => event.accepted = true
    Keys.onReleased: event => event.accepted = true
    onTextChanged: {
        const made = root.text;
        if (made === "")
            return;
        root.clear();
        root.typed(made);
    }
}
