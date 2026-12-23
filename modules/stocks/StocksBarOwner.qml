pragma ComponentBehavior: Bound

import QtQuick

import "../common/popup"

// =============================================================================
// StocksBarOwner.qml -- the stocks popup's owner (docs/contracts/popup_owner.md). The quotes, the portfolio and the watchlist are the
// StocksService's; here are the tunables the popup is built with, and the detail it had out (SecondaryMemory: each screen its own, for the
// session). `openSymbol(sym)` opens the popup with that stock's detail out: an alert notification's "Open", routed by the host.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "stocks"

    // ---- What the popup is built with (the mockup's panel writes these) --------
    property string fontFamily: "Inter"
    property real popupWidth: 504
    property int listRows: 6
    property real rowHeight: 44
    property real logoSize: 30
    property real summaryChartHeight: 96
    // Where the detail opens (StocksPopup's header): side "far" | "start" |
    // "end", anchor "row" | "start" | "centre" | "end", width in popup widths.
    property string detailSide: "end"
    property string detailAnchor: "row"
    property real detailWidthScale: 1
    property bool detailOverhang: false
    property real detailInset: 0
    // The detail comes back with the popup, for the shell's session and while it
    // was on screen less than `detailMemoryMin` minutes ago (stocks.jsonc; the
    // user: 10): the engine's persistent secondary, remembered here because the
    // popup is rebuilt on every open (SecondaryMemory). 0: it never comes back
    // (SecondaryMemory's own 0 is "for ever", so 0 here is no persistence).
    property real detailMemoryMin: 10
    readonly property bool detailPersistent: owner.detailMemoryMin > 0
    readonly property real detailDecayMs: owner.detailMemoryMin * 60000
    readonly property var detailMemory: memory
    property real detailMaxHeight: 960
    property real detailChartHeight: 180
    property real detailLogoSize: 56
    property int stripCycleMs: 4000
    property int stripRollMs: 420
    property int stripStaggerMs: 90
    property int stripHoverDwellMs: 400
    property int stripReleaseGraceMs: 250
    property real flashPeak: 0.22
    property real flashPad: 3
    property real cardBevelWidth: 1
    property real cardShadowWidth: 3
    property real cardShadowFalloff: 1

    // The detail the next popup opens with (a notification's Open, a probe),
    // taken once by the content that is built.
    property var pendingDetail: null

    SecondaryMemory {
        id: memory
        decayMs: owner.detailDecayMs
    }

    popupComponent: Component {
        StocksPopup {
            id: pop
            service: owner.service
            fontFamily: owner.fontFamily
            popupWidth: owner.popupWidth
            listRows: owner.listRows
            rowHeight: owner.rowHeight
            logoSize: owner.logoSize
            summaryChartHeight: owner.summaryChartHeight
            detailSide: owner.detailSide
            detailAnchor: owner.detailAnchor
            detailWidthScale: owner.detailWidthScale
            detailOverhang: owner.detailOverhang
            detailInset: owner.detailInset
            detailPersistent: owner.detailPersistent
            detailMemory: owner.detailMemory
            detailMaxHeight: owner.detailMaxHeight
            detailChartHeight: owner.detailChartHeight
            detailLogoSize: owner.detailLogoSize
            stripCycleMs: owner.stripCycleMs
            stripRollMs: owner.stripRollMs
            stripStaggerMs: owner.stripStaggerMs
            stripHoverDwellMs: owner.stripHoverDwellMs
            stripReleaseGraceMs: owner.stripReleaseGraceMs
            flashPeak: owner.flashPeak
            flashPad: owner.flashPad
            cardBevelWidth: owner.cardBevelWidth
            cardShadowWidth: owner.cardShadowWidth
            cardShadowFalloff: owner.cardShadowFalloff
            // A detail asked for (a notification's Open) wins over the one
            // remembered; either is set once the rows are placed, and the
            // engine opens a persistent one when the popup is nearly out.
            Component.onCompleted: {
                if (owner.pendingDetail) {
                    const k = owner.pendingDetail;
                    owner.pendingDetail = null;
                    Qt.callLater(() => pop.openDetail(k, pop.anchorFor(k)));
                } else if (owner.detailPersistent && memory.restorable()) {
                    const k = memory.key;
                    Qt.callLater(() => pop.restoreDetail(k));
                }
            }
        }
    }

    function openSymbol(sym) {
        if (!sym)
            return;
        const key = {
            symbol: sym,
            from: owner.service && owner.service.position && owner.service.position(sym) ? "holding" : "watch"
        };
        const content = owner.popupMine && owner.engine.thePopup ? owner.engine.thePopup.contentItem : null;
        if (content && content.openDetail) {
            content.openDetail(key, content.anchorFor(key));
            return;
        }
        owner.pendingDetail = key;
        owner.open();
    }
}
