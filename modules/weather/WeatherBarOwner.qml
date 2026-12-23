pragma ComponentBehavior: Bound

import QtQuick
import "../common/popup"

// =============================================================================
// WeatherBarOwner.qml -- the weather popup's owner (docs/contracts/popup_owner.md). The place, the forecast and the caches are the
// WeatherService's; here are the things a popup forgets on its own: the view last chosen, and the views of the hourly strip (0..8) and of
// the daily list (0..6). They last for the session: a new shell opens on `viewStart`.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "weather"
    popup.prebuild: true
    onOpening: {
        if (!owner.viewRemember)
            owner.viewMode = owner.viewStart;
    }

    // The view a session's first open is on ("mini" | "normal" | "detailed"), and whether the popup comes back as it was left
    // (weather.jsonc view): with `viewRemember` false the content goes back to `viewStart` when it is parked after a close, and every
    // open is on it.
    property string viewStart: "mini"
    property bool viewRemember: true
    property string viewMode: owner.viewStart
    property int stripView: 0
    property int listView: 0
    property string detailSide: "end"         // where the detail grows from ("far": away from the bar)
    property string fontFamily: "Audiowide"

    // Its view and its cards' views are written back on every change, so the next open starts where this one ended.
    popupComponent: Component {
        WeatherPopup {
            id: content
            service: owner.service
            fontFamily: owner.fontFamily
            detailSide: owner.detailSide
            renderScale: owner.renderScale
            backdropRunning: owner.motionRunning
            viewMode: owner.viewMode
            resetView: owner.viewRemember ? "" : owner.viewStart
            stripViewStart: owner.stripView
            listViewStart: owner.listView
            onViewModeChanged: owner.viewMode = content.viewMode
            onStripViewIndexChanged: owner.stripView = content.stripViewIndex
            onListViewIndexChanged: owner.listView = content.listViewIndex
        }
    }
}
