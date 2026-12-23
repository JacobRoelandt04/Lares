import QtQuick

// ltop_font_dump.qml -- Qt's own advances of ltop's faces (Inter 11 tnum, Inter 11 bold tnum, Audiowide 11), for
// tools/dev/fixtures/ltop_font_advances.json: the layout cases (tools/dev/ltop_layout_cases.js) measure text with them.
// Prints one JSON line and quits:   QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qml tools/dev/qml/ltop_font_dump.qml
Item {
    readonly property string chars: "0123456789 !\"#$%&'()*+,-./:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~\u25b2\u25bc\u2039\u203a\u2014\u00b0\u2502\u251c\u2514\u2193\u2191\u21b5\u00b7\u00d7\u25be\u25b8\u23ce"
    FontMetrics { id: inter; font.family: "Inter"; font.pixelSize: 11; font.features: { "tnum": 1 } }
    FontMetrics { id: bold; font.family: "Inter"; font.pixelSize: 11; font.bold: true; font.features: { "tnum": 1 } }
    FontMetrics { id: title; font.family: "Audiowide"; font.pixelSize: 11 }
    Timer {
        interval: 0
        running: true
        onTriggered: {
            const o = { inter: {}, interBold: {}, title: {}, lh: 16, cw: inter.advanceWidth("0") };
            for (const ch of parent.chars) {
                o.inter[ch] = inter.advanceWidth(ch);
                o.interBold[ch] = bold.advanceWidth(ch);
                o.title[ch] = title.advanceWidth(ch);
            }
            console.log("FONTS " + JSON.stringify(o));
            Qt.quit();
        }
    }
}
