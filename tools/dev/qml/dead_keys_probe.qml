pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "modules/common/components"

// The scene of tools/dev/dead_keys_env_probe.sh: a query typed at an item (the launcher's list, the clipboard ...) with its KeySink, and then a password
// (the auth card, the lock) in a PasswordBuffer, both inside an item that hears what they refuse. It says what each was told: "DK <who> <what>". While the
// password is typed the scene hangs, longer than the typing takes: its keys then come all at once.
ShellRoot {
    FloatingWindow {
        visible: true
        implicitWidth: 400
        implicitHeight: 200
        Item {
            anchors.fill: parent
            Keys.onPressed: e => console.info("DK above " + e.key)
            Item {
                id: query
                property string text: ""
                Keys.onPressed: e => {
                    console.info("DK query " + e.key);
                    if (e.key === Qt.Key_Return) {
                        secret.forceActiveFocus();
                        console.info("DK second");
                        e.accepted = true;
                    } else if (e.key === Qt.Key_Home || e.key === Qt.Key_Backspace) {
                        e.accepted = true;
                    } else if (!(e.modifiers & Qt.AltModifier) && e.text.length > 0 && e.text.charCodeAt(0) >= 32) {
                        query.text += e.text;
                        e.accepted = true;
                    }
                }
                KeySink {
                    id: queryKeys
                    onTyped: text => query.text += text
                }
            }
            Item {
                id: secret
                property bool hung: false
                Keys.onPressed: e => {
                    if (!secret.hung) {
                        secret.hung = true;
                        const until = Date.now() + 2500;
                        while (Date.now() < until)
                            ;
                    }
                    e.accepted = buffer.handleKey(e);
                }
            }
            PasswordBuffer {
                id: buffer
                onEnterPressed: {
                    console.info("DK text " + query.text);
                    console.info("DK secret " + buffer.take());
                    console.info("DK left " + JSON.stringify(queryKeys.text));
                }
            }
        }
        Timer {
            running: true
            interval: 500
            onTriggered: {
                query.forceActiveFocus();
                Qt.callLater(() => console.info("DK ready"));
            }
        }
    }
}
