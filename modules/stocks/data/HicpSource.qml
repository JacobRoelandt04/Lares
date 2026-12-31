pragma ComponentBehavior: Bound

import QtQuick
import "Markets.js" as Markets

// =============================================================================
// HicpSource.qml -- a country's monthly price index, one lane: Eurostat's HICP
// (prc_hicp_minr, 2015 = 100) in the euro area, the IMF's CPI elsewhere
// (Markets.hicpUrl). cb(error, { "YYYY-MM": value }); no error and nothing in
// it: nobody publishes one for this country.
// =============================================================================
Item {
    id: root

    property string curl: "curl"
    readonly property bool busy: lane.busy

    function hicp(geo, cb) {
        const url = Markets.hicpUrl(geo);
        if (url === "") { cb("", {}); return; }
        lane.get("hicp|" + geo, url, function (e, text) {
            cb(e, e ? {} : Markets.parseHicp(text));
        }, false);
    }
    function cancel() { lane.cancel(); }

    StocksFetch { id: lane; curl: root.curl }
}
