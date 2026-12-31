pragma ComponentBehavior: Bound

import QtQuick

import "PanelWords.js" as Words

// =============================================================================
// VpnSavedPage.qml -- the VPN panel's page for the VPNs NetworkManager holds itself (the fact `vpn`): a switch each, and what it is. While one of them asks for a
// password on its way up (`vm.vpn.prompt`) a card heads the page with a field for each secret; Enter goes to the next field, from the last one it answers.
// What is typed lives in the fields only.
//
//   vm     an AerialService or an AerialMock (intents vpnRaise, vpnDrop, vpnAnswer, setAutoTunnel)
//   asked  a question stands: the panel asks for the keys and shows this page
// =============================================================================
PanelPage {
    id: page

    property var vm: null
    readonly property var vpn: page.vm ? page.vm.vpn : null
    readonly property var saved: page.vpn ? page.vpn.saved : []
    readonly property var prompt: page.vpn ? page.vpn.prompt : null
    readonly property bool asked: !!page.prompt
    readonly property string autoTo: page.vm && page.vm.config ? page.vm.config.autoTunnelTo : ""

    signal dismissed()

    pageId: "saved"

    readonly property int _rid: page.prompt ? page.prompt.rid : 0
    on_RidChanged: focusTimer.restart()
    onShownChanged: focusTimer.restart()
    Timer {
        id: focusTimer
        interval: 0
        running: true
        onTriggered: page._focus(0)
    }
    function _focus(i: int): void {
        const b = page.shown && page.asked ? fields.itemAt(i) as FieldBlock : null;
        if (b)
            b.field.forceFocus();
    }
    function _next(i: int): void {
        if (i + 1 < fields.count)
            page._focus(i + 1);
        else
            page.answer();
    }
    function answer(): void {
        const out = {};
        for (let i = 0; i < fields.count; i++) {
            const b = fields.itemAt(i) as FieldBlock;
            if (b.text === "") {
                page._focus(i);
                return;
            }
            out[page.prompt.keys[i]] = b.text;
        }
        page.vm.vpnAnswer(page.prompt.rid, out);
    }

    PanelCard {
        look: page.look
        visible: page.asked
        PText {
            look: page.look
            strong: true
            width: parent.width
            wrapMode: Text.WordWrap
            text: page.prompt ? page.prompt.name + " needs a password" : ""
        }
        PText {
            look: page.look
            tone: 1
            small: true
            width: parent.width
            wrapMode: Text.WordWrap
            shown: text !== ""
            text: page.prompt ? page.prompt.message : ""
        }
        Repeater {
            id: fields
            // (a new question gets new fields: nothing typed for the last one is left in them)
            model: page.prompt ? page.prompt.keys.map(k => page._rid + ":" + k) : []
            delegate: FieldBlock {
                id: block
                required property string modelData
                required property int index
                look: page.look
                label: Words.vpnSecret(block.modelData.slice(block.modelData.indexOf(":") + 1))
                secret: true
                fieldObjectName: "vpnSecret_" + block.index
                onAccepted: page._next(block.index)
                Connections {
                    target: block.field
                    function onEscaped(): void {
                        page.dismissed();
                    }
                }
            }
        }
        ButtonRow {
            PanelButton {
                objectName: "vpnAnswer"
                look: page.look
                accent: true
                text: "Connect"
                onClicked: page.answer()
            }
            PanelButton {
                objectName: "vpnDecline"
                look: page.look
                text: "Cancel"
                onClicked: page.vm.vpnAnswer(page.prompt.rid, null)
            }
        }
    }

    PanelCard {
        look: page.look
        visible: page.saved.length > 0
        Repeater {
            model: page.saved.length
            delegate: SwitchRow {
                id: row
                required property int index
                readonly property var v: page.saved[row.index] || ({ uuid: "", name: "", kind: "", full: true, state: "down" })
                objectName: "vpnSaved_" + row.v.uuid
                look: page.look
                title: row.v.name
                hint: Words.vpnLine(row.v)
                checked: row.v.state === "up" || row.v.state === "connecting"
                onToggled: c => {
                    if (c)
                        page.vm.vpnRaise(row.v.uuid);
                    else
                        page.vm.vpnDrop(row.v.uuid);
                }
            }
        }
    }

    PanelCard {
        look: page.look
        visible: page.autoTo.startsWith("vpn:")
        SwitchRow {
            objectName: "vpnSavedAuto"
            look: page.look
            title: "Tunnel on Public networks"
            hint: page.saved.some(v => "vpn:" + v.name === page.autoTo) ? "Joining a network that is not Trusted raises " + page.autoTo.slice(4) + " by itself."
                : "aerial.jsonc names " + page.autoTo.slice(4) + ", and there is no saved VPN of that name."
            checked: !!page.vm && page.vm.config.autoTunnel === true
            onToggled: c => page.vm.setAutoTunnel(c)
        }
    }
}
