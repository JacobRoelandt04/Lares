.pragma library

// =============================================================================
// HardwareNames.js -- what this machine's parts are CALLED, as the short names a scene prints, from the raw words in the machine file
// (Machine.qml hands them in). Pure: no Qt, loadable under node (tools/dev/machine_names_cases.js).
//
//   cpuName(raw)       "Intel(R) Core(TM) Ultra 9 185H" -> "Ultra 9 185H"
//   gpuName(raw)       "AD107M [GeForce RTX 4060 Max-Q / Mobile]", "NVIDIA GeForce RTX 4060 Laptop GPU" -> "RTX 4060"
//   wifiCard(wifi)     -> { name, model, fcc, print: [line] }   what the card's label says; name "Wi-Fi card" when the lists have none
//
// A number printed on a card (its model, its FCC ID) is in no list: CARDS has the ones read off a real label, and a card that is not in it
// goes without.
// =============================================================================

function _tidy(s) {
    return s.replace(/\s+/g, " ").replace(/^[\s,\-\/]+|[\s,\-\/]+$/g, "");
}

function cpuName(raw) {
    var s = _tidy(String(raw || "").replace(/\((R|TM|C)\)|[®™©]/gi, " ").replace(/\s@.*$/, "").replace(/\s(w\/|with)\s.*$/i, ""));
    s = _tidy(s.replace(/^\d+(st|nd|rd|th) Gen /i, "").replace(/^(Genuine )?(Intel|AMD)\b/i, "").replace(/\b(CPU|Processor|APU)\b/gi, "").replace(/\b\S+-Core\b/gi, ""));
    return _tidy(s.replace(/^Core (?=Ultra|i\d)/i, "").replace(/^Ryzen Threadripper/i, "Threadripper"));
}

function gpuName(raw) {
    var s = String(raw || ""), m = /\[(.*)\]/.exec(s);
    if (m)
        s = m[1];
    // one device number can stand for several cards ("Radeon RX 7700S/7600/7600S/7600M XT/PRO W7600"): the first is said
    s = s.split(/\s*\/\s*/)[0].replace(/^(NVIDIA|AMD\/ATI|AMD|Intel)\b/i, "").replace(/\((R|TM)\)|[®™]/gi, " ");
    s = s.replace(/\b(GeForce|Laptop GPU|Laptop|Mobile|Max-Q|Graphics|Notebook|Edition|Generation)\b/gi, " ");
    return _tidy(s);
}

// What is printed on a card beside its name, by its number in the list: read off a real label.
var CARDS = {
    "pci:8086:2725": { model: "AX210NGW", fcc: "PD9AX210NG", print: ["T P/N: G86C00080410", "SPS: M27269-005 0A", "FRU P/N: 5W10V25784"] }
};
var MAKERS = { "8086": "Intel®", "8087": "Intel®", "168c": "Qualcomm", "17cb": "Qualcomm", "0cf3": "Qualcomm", "14c3": "MediaTek", "0e8d": "MediaTek", "10ec": "Realtek", "0bda": "Realtek",
               "14e4": "Broadcom", "1814": "Ralink", "148f": "Ralink" };
var GENERATIONS = { be: "Wi-Fi 7", ax: "Wi-Fi 6", ac: "Wi-Fi 5" };

function _generation(s) {
    var gen = /Wi-?Fi (\dE?)/i.exec(s), std = /802\.11(?:[a-z]+\/)*(be|ax|ac)\b/i.exec(s);
    return gen ? "Wi-Fi " + gen[1].toUpperCase() : (std ? GENERATIONS[std[1].toLowerCase()] : "Wi-Fi");
}

// The chip's own number: the first word with a digit in it that says no speed, band or standard.
function _chip(s) {
    var words = String(s || "").replace(/\[[^\]]*\]|\([^)]*\)/g, " ").replace(/802\.11\S*|Wi-?Fi( \dE?)?\b|\b\d+ ?[MG]Hz\b/gi, " ").split(/[\s\/]+/);
    return (words.find(function (x) { return /\d.*\d/.test(x) && !/^\d+(x|T)\d+R?$/i.test(x); }) || "").replace(/\*$/, "");
}

function wifiCard(w) {
    var card = (w && CARDS[w.id]) || { model: "", fcc: "", print: [] };
    var out = { name: "Wi-Fi card", model: card.model, fcc: card.fcc, print: card.print };
    if (!w || w.name === "")
        return out;
    var maker = MAKERS[String(w.id).split(":")[1]] || "";
    // One number stands for several of Intel's cards, and a chip that is half in the processor (CNVi) is listed by its processor: the card's own
    // line has the name then.
    var chip = maker === "Intel®" ? _chip(w.sub) : "";
    if (chip === "" && !/CNVi/i.test(w.name))
        chip = _chip(w.name);
    var gen = _generation(/CNVi/i.test(w.name) ? w.sub : w.name);
    if (maker !== "" || chip !== "")
        out.name = _tidy(maker + " " + (maker === "Intel®" || gen === "Wi-Fi" ? gen + " " + chip : chip + " " + gen));
    return out;
}
