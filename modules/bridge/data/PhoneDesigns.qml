pragma ComponentBehavior: Bound

import QtQuick

import "../../common/config"
import "../body/PhoneDesign.js" as Design

// =============================================================================
// PhoneDesigns.qml -- the phones somebody drew in mockups/phone.qml (config/phones.json), ready to be worn by the popup's phone.
// One per shell, handed to BridgeService (`designs`).
//
//   keyFor(dev, devices)   which design that device wears ("" : none), PhoneDesign.keyFor
//   looks                  { <design>: { sk, decor } }: its table and where its pictures are, ALWAYS OF ONE DRAWING. A design whose
//                          pictures are not painted yet is not in it (the popup then draws the phone it would without one), and one
//                          that was changed keeps the pair it had until the new pictures are there
//
// The file is read hot. No design, no process: a machine whose owner drew nothing pays for reading a file that does not exist.
// =============================================================================
Item {
    id: root
    visible: false

    property bool live: false
    property string configPath: ""
    readonly property var phones: cfg.settings.phones
    readonly property var looks: root._looks

    function keyFor(dev: var, devices: var): string {
        return Design.keyFor(root.phones, dev, devices);
    }

    property var _looks: ({})
    property var _asked: ({})           // <design> -> { id, text, sk }: the last table asked for

    onPhonesChanged: root._follow()
    Component.onCompleted: root._follow()
    function _follow(): void {
        if (!root.live)
            return;
        const asked = {}, looks = {};
        let gone = false;
        for (const name in root._looks) {
            if (root.phones[name] !== undefined)
                looks[name] = root._looks[name];
            else
                gone = true;
        }
        for (const name in root.phones) {
            const sk = Design.table(root.phones[name]), text = JSON.stringify(sk);
            const was = root._asked[name];
            asked[name] = was && was.text === text ? was : { id: baker.ask(name, sk, false), text: text, sk: sk };
        }
        root._asked = asked;
        if (gone)
            root._looks = looks;
    }

    JsonConfig {
        id: cfg
        live: root.live
        name: "phones"
        spec: ({ phones: ["map", {}, Design.FIELDS] })
        configPath: root.configPath
    }
    DesignBaker {
        id: baker
        onBaked: (name, id, rough, base) => {
            const a = root._asked[name];
            if (!a || a.id !== id)
                return;
            const looks = Object.assign({}, root._looks);
            looks[name] = { sk: a.sk, decor: base };
            root._looks = looks;
        }
    }
}
