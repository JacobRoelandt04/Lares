pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"

// =============================================================================
// StocksState.qml -- what the shell remembers between runs (never stocks.jsonc).
//
// $XDG_STATE_HOME/lares/stocks/state.json (overridable: `statePath`):
//   { version: 1, watchlist: [sym], sort, sortAscending, tab, summaryRange,
//     detailRange, closedExpanded, alertLatches: { key: latch } }
//
// A file without `sortAscending` takes the key's own direction (name A-Z,
// the figures largest first).
//
// How it is read and written (flush, persist): StateFile.
// =============================================================================
StateFile {
    id: root

    statePath: root.stateHome + "/stocks/state.json"

    readonly property var sortKeys: ["value", "day", "total", "name"]
    readonly property var tabs: ["holdings", "watchlist"]
    readonly property var summaryRanges: ["1D", "5D", "1M", "6M", "YTD", "1Y", "5Y", "ALL"]
    readonly property var detailRanges: ["1D", "5D", "1M", "6M", "YTD", "1Y", "5Y", "MAX"]

    property var watchlist: []
    property string sortKey: "value"
    property bool sortAscending: false
    property string tab: "holdings"
    property string summaryRange: "1M"
    property string detailRange: "1D"
    property bool closedExpanded: false
    property var alertLatches: ({})

    onWatchlistChanged: root.save()
    onSortKeyChanged: root.save()
    onSortAscendingChanged: root.save()
    onTabChanged: root.save()
    onSummaryRangeChanged: root.save()
    onDetailRangeChanged: root.save()
    onClosedExpandedChanged: root.save()
    onAlertLatchesChanged: root.save()

    // ---- Private -------------------------------------------------------------
    function toState(): var {
        return {
            version: 1,
            watchlist: root.watchlist,
            sort: root.sortKey,
            sortAscending: root.sortAscending,
            tab: root.tab,
            summaryRange: root.summaryRange,
            detailRange: root.detailRange,
            closedExpanded: root.closedExpanded,
            alertLatches: root.alertLatches
        };
    }

    function fromState(o: var): var {
        if (Array.isArray(o.watchlist))
            root.watchlist = o.watchlist.filter(function (s) { return typeof s === "string" && s.length > 0; });
        if (root.sortKeys.indexOf(o.sort) >= 0) root.sortKey = o.sort;
        root.sortAscending = typeof o.sortAscending === "boolean" ? o.sortAscending : root.sortKey === "name";
        if (root.tabs.indexOf(o.tab) >= 0) root.tab = o.tab;
        if (root.summaryRanges.indexOf(o.summaryRange) >= 0) root.summaryRange = o.summaryRange;
        if (root.detailRanges.indexOf(o.detailRange) >= 0) root.detailRange = o.detailRange;
        if (typeof o.closedExpanded === "boolean") root.closedExpanded = o.closedExpanded;
        if (o.alertLatches && typeof o.alertLatches === "object" && !Array.isArray(o.alertLatches))
            root.alertLatches = o.alertLatches;
        return true;
    }
}
