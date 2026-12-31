.pragma library

// =============================================================================
// DrmRules.js -- what the shell reads out of /sys/class/drm (and the DisplayLink dock's two other
// traces) as PLAIN VALUES. Pure: nothing here opens a file or starts a process; DrmWatch runs the
// scan script and hands the text in. No Qt, loadable under node.
//
//   SCAN_SCRIPT                 one short `sh` (args: drm root, usb root, evdi module path)
//   parseScan(text)             -> { connectors, displayLinkUsb, evdiLoaded }
//   nvidiaHdmi(connectors)      silicon's fact: an HDMI-A connector of an NVIDIA card reads connected
//   cardHdmi(connectors)        the same of a machine whose one graphics chip is a card: an HDMI-A connector of any card on the bus
//   hdmiAsleep(connectors, cards) is the laptop's HDMI port on the NVIDIA card, so gone when Integrated mode switches that off: no when another
//                               card has one, no when the NVIDIA card (of `cards`, the machine file's: `ports` as last seen, null for never) has none
//   connectedSince(prev, connectors, now)   the map name -> ms a connector became connected
//   isPanel(name, prefix)       is this output the machine's own panel: an output whose name starts with `prefix`, or, with "", one on a connector only
//                               a panel has
//
// A connector: { name "DP-1", dir "card1-DP-1", card "card1", type "DP", index 1, driver "i915" |
// "xe" | "nvidia" | "evdi" | "", vendor "0x8086" (the card's PCI vendor; "" for a platform device
// such as evdi), status "connected" | "disconnected" | "unknown", enabled (the kernel's `enabled`
// file: "enabled" / "disabled"), nvidia (the card's PCI vendor is 0x10de) }.
//
// THE RULE OF THE NVIDIA HDMI FACT (it moved here from silicon's SysfsParse, unchanged). Only an
// HDMI-A connector of a card whose PCI vendor is 0x10de counts. The laptop's other outputs are not
// the card's: the iGPU's eDP / DP-1..4 (USB-C), and a DisplayLink dock, which appears as a DRM card
// of its own (evdi, a virtual platform device with DVI-I connectors) with no PCI vendor at all.
//
// /sys/class/drm has one directory per card (`card1`, with `device` -> its PCI device) and one per
// connector (`card1-HDMI-A-1/status`). A connector's `status` is the kernel's CACHED answer (drm's
// status_show does not probe) and the card's `device/vendor` and `device/driver` are cached
// attributes: reading them never wakes a sleeping card. The NVIDIA card's connectors exist only
// while nvidia_drm has the card, so "no such connector" is "no cable".
// =============================================================================

var NVIDIA_PCI_VENDOR = "0x10de";
var DISPLAYLINK_USB_VENDOR = "17e9";

// Lines: `c TAB dir TAB vendor TAB status TAB enabled TAB driver`, `u TAB usb device`, `m TAB evdi`.
var SCAN_SCRIPT = [
    'if cd "$1" 2>/dev/null; then',
    '  for c in card[0-9]*-*; do',
    '    [ -f "$c/status" ] || continue',
    '    card=${c%%-*}',
    '    drv=$(readlink "$card/device/driver" 2>/dev/null); drv=${drv##*/}',
    '    printf "c\\t%s\\t%s\\t%s\\t%s\\t%s\\n" "$c" "$(cat "$card/device/vendor" 2>/dev/null)" "$(cat "$c/status" 2>/dev/null)" "$(cat "$c/enabled" 2>/dev/null)" "$drv"',
    '  done',
    'fi',
    'for d in "$2"/*/; do',
    '  [ -f "${d}idVendor" ] && [ "$(cat "${d}idVendor" 2>/dev/null)" = ' + DISPLAYLINK_USB_VENDOR + ' ] && printf "u\\t%s\\n" "${d%/}"',
    'done',
    '[ -e "$3" ] && printf "m\\tevdi\\n"',
    'exit 0'
].join("\n");

function parseScan(text) {
    var out = { connectors: [], displayLinkUsb: false, evdiLoaded: false };
    String(text === undefined || text === null ? "" : text).split("\n").forEach(function (line) {
        var f = line.split("\t");
        if (f[0] === "u") {
            out.displayLinkUsb = true;
            return;
        }
        if (f[0] === "m") {
            out.evdiLoaded = true;
            return;
        }
        if (f[0] !== "c" || f.length < 4)
            return;
        var dir = f[1].trim();
        var m = /^(card\d+)-(.+)-(\d+)$/.exec(dir);
        if (!m)
            return;
        var vendor = f[2].trim().toLowerCase();
        out.connectors.push({
            name: m[2] + "-" + m[3], dir: dir, card: m[1], type: m[2], index: parseInt(m[3], 10),
            driver: f.length > 5 ? f[5].trim() : "", vendor: vendor, status: f[3].trim(),
            enabled: f.length > 4 ? f[4].trim() : "", nvidia: vendor === NVIDIA_PCI_VENDOR
        });
    });
    return out;
}

function nvidiaHdmi(connectors) {
    var list = connectors || [];
    for (var i = 0; i < list.length; i++) {
        var c = list[i];
        if (c.nvidia && c.type === "HDMI-A" && c.status === "connected")
            return true;
    }
    return false;
}

function cardHdmi(connectors) {
    return (connectors || []).some(function (c) { return c.vendor !== "" && c.type === "HDMI-A" && c.status === "connected"; });
}

function hdmiAsleep(connectors, cards) {
    var nvidia = (cards || []).filter(function (c) { return c.driver === "nvidia" || String(c.id).indexOf("10de:") === 0; });
    var portless = nvidia.length > 0 && nvidia.every(function (c) { return !!c.ports && !c.ports.some(function (p) { return p.indexOf("HDMI-A-") === 0; }); });
    return !portless && !(connectors || []).some(function (c) { return c.type === "HDMI-A" && c.vendor !== "" && !c.nvidia; });
}

function isPanel(name, prefix) {
    var n = String(name || "").toLowerCase(), p = String(prefix || "").toLowerCase();
    return p !== "" ? n.indexOf(p) === 0 : /^(edp|lvds|dsi)-/.test(n);
}

// Keyed by the connector name ("DP-1": the Hyprland output's name, which is unique). A connector keeps the instant it first read connected, until it reads anything else.
function connectedSince(prev, connectors, now) {
    var next = {};
    (connectors || []).forEach(function (c) {
        if (c.status === "connected")
            next[c.name] = prev && prev[c.name] !== undefined ? prev[c.name] : now;
    });
    return next;
}
