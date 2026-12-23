pragma ComponentBehavior: Bound

import QtQuick

import "../common/popup"
import "bar"
import "popup"

// =============================================================================
// AerialBarOwner.qml -- aerial's owner (docs/contracts/popup_owner.md), and its pill (AerialBarButton), which it is as big as.
//
// ONE POPUP FOR ANY CLICK ON THE PILL: no sections, no halves, no tabs. It hangs from the pill's middle, rounded to a whole pixel (an x.5
// middle lands a content that follows its own shift on a half pixel).
//
// THE PARTS' ANSWERS. The popup emits `partActivated(intent)` for a click on a part; the screw, the two DIP switches, the search
// button, the beacon and the test pads are answered here by the service's intents (`_answer`); the parts that open a detail popup
// (label, globe, jack, memory, usage, rings, ...) belong to the detail panels (stream P), which are the popup's own.
//
// THE POPUP'S FAMILY (Material / Blueprint) is silicon's one setting for both boards: the host hands it in (`family`).
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "aerial"
    anchorItem: pill
    popup.prebuild: true
    sharedFlags: ({
            // the scan, the tests and the stations follow the popup
            popupOpen: owner.popupMine,
            // the 1 s beat of /proc/net/dev: the horizontal bars only, the side bars' pill has no room for the figures
            ratesWatch: owner.trafficEnabled && owner.orientation === "horizontal"
        })

    // ---- the pill ------------------------------------------------------------
    property string orientation: "horizontal"
    property real halfLength: 26
    property real thickness: 26
    // The down / up figures between the glyphs while the link carries a transfer (AerialBarButton). Off, the pill is plain and the
    // service is never asked for the 1 s beat.
    property bool trafficEnabled: true
    property var trafficConfig: ({})
    property string fontFamily: "Inter"
    readonly property alias button: pill

    implicitWidth: pill.implicitWidth
    implicitHeight: pill.implicitHeight

    AerialBarButton {
        id: pill
        anchors.fill: parent
        service: owner.service
        popupOpen: owner.popupMine
        trafficEnabled: owner.trafficEnabled
        trafficConfig: owner.trafficConfig
        fontFamily: owner.fontFamily
        orientation: owner.orientation
        halfLength: owner.halfLength
        thickness: owner.thickness
        onClicked: owner.toggle()
    }

    // ---- the popup -------------------------------------------------------------
    // the board's family (0 Material, 1 Blueprint): silicon's setting
    property int family: 0
    // how large the popup is drawn on top of its popup ratio (`scale.popups.aerial`): 0.5 .. 2, a constant of the module
    property real sizeScale: 1

    popupComponent: Component {
        AerialPopup {
            service: owner.service
            family: owner.family
            sizeScale: owner.sizeScale
            renderScale: owner.renderScale
            open: owner.popupShown
            soundsEnabled: !owner.service || !owner.service.config || owner.service.config.sounds !== false
            onPartActivated: intent => owner._answer(intent)
        }
    }

    // ---- the parts' answers --------------------------------------------------------
    function _answer(intent: string): void {
        const s = owner.service;
        if (!s)
            return;
        if (intent === "screw")
            s.setAirplane(!s.airplane.on);
        else if (intent === "dip.wifi")
            s.setRadio(!s.wifi.radioOn);
        else if (intent === "dip.bt")
            s.setBtPowered(!s.bt.powered);
        // SCAN and BEACON are toggles (round 6): a second press ends what runs
        else if (intent === "bt.scan")
            s.bt.discovering ? s.btStopSearch() : s.btSearch();
        else if (intent === "beacon")
            s.bt.discoverable ? s.btHide() : s.btVisible();
        else if (intent.indexOf("pad.") === 0)
            s.testPad(intent.slice(4));
    }
}
