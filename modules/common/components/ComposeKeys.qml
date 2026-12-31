import QtQuick
import Quickshell
import "Compose.js" as Compose

// =============================================================================
// ComposeKeys.qml -- what a key writes, for an item that hears its keys one by one and needs them in their order: a password, a terminal, a phone.
//
//     ComposeKeys { id: keys }
//     Keys.onPressed: event => { const text = keys.write(event); ... }        // of EVERY key, once, before anything else is done with it
//
// Where ', ", ~, ^ and ` are dead keys (US International, Belgian, French, German, Spanish ...) such a key alone is an event without text, and the letter after it one
// that has no accent. A text field gets both from Qt as one é, but ahead of the letters typed just before it when the shell was busy (Qt hands over
// what it composed at once, and the keys at its next turn), and with the session's input method in between: neither will do for a password.
// A query, where an input method is welcome, has KeySink instead.
// =============================================================================
QtObject {
    id: root

    readonly property string _locale: Quickshell.env("LC_ALL") || Quickshell.env("LC_CTYPE") || Quickshell.env("LANG") || ""
    // plain, never bound: it is a part of what is typed
    readonly property var _state: ({ keys: "" })

    // Its text, what a sequence of keys makes of it, or "" while one goes on: anything but event.text is a key that nobody else may act on.
    function write(event): string {
        return Compose.write(root._state, root._locale, event.key, event.text);
    }
    // What is typed next has nothing to do with the last key.
    function forget(): void {
        root._state.keys = "";
    }
}
