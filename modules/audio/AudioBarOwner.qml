pragma ComponentBehavior: Bound

import QtQuick
import "../common/popup"

// =============================================================================
// AudioBarOwner.qml -- the audio popup's owner (docs/contracts/popup_owner.md). A left click on the volume pill opens it on that half's
// tab (VolumeParity's `mixerRequested` -> showHalf): the speaker is Outputs, the microphone is Inputs (`halfOpens`, audio.jsonc pill).
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "audio"
    zone: "volume"

    property var parity: null                 // VolumeParity: the shell's one volume step
    // the tab: the content is destroyed on close, the next open starts where this one ended
    property string section: "playback"
    property var halfOpens: ["sinks", "sources"]
    // The half last clicked: when both halves open one tab, the one that opened it is the one showing.
    property int _half: 0
    readonly property int activeHalf: !owner.popupMine ? -1
        : owner.section === owner.halfOpens[owner._half] ? owner._half
        : owner.section === owner.halfOpens[1 - owner._half] ? 1 - owner._half : -1
    property string fontFamily: "Audiowide"

    popupComponent: Component {
        AudioPopup {
            id: content
            service: owner.service
            parity: owner.parity
            fontFamily: owner.fontFamily
            renderScale: owner.renderScale
            section: owner.section
            onSectionChanged: owner.section = content.section
            // By hand after that: the popup writes its own `section` from a tab click, which ends a plain binding for good.
            Connections {
                target: owner
                function onSectionChanged() {
                    content.section = owner.section;
                }
            }
        }
    }

    // The half whose tab is showing (-1 while shut): a click on it closes, on the other switches the tab. The pill draws none of it: only
    // the pointer is announced on a bar pill (AudioBarButton, aerial's rule).
    function showHalf(half: int): void {
        if (owner.popupMine && owner.activeHalf === half) {
            owner.close();
            return;
        }
        owner._half = half;
        // The section first: a popup about to open loads on the right tab.
        owner.section = String(owner.halfOpens[half]);
        owner.open();
    }
}
