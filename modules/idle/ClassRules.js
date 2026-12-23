.pragma library

// =============================================================================
// ClassRules.js -- per-class auto-idle rules (ClassHold), with no Qt in it.
//
// `autoClasses` in idle.jsonc maps exact window classes (trimmed, case-insensitive,
// never a substring) to either a mode ("off" | "soft" | "normal" | "hard") or
// { mode, when: "open" | "focused" }. A client matches by `class` or `initialClass`;
// when several rules match at once, the highest mode rank wins (and a focused window
// breaks ties at equal rank).
// =============================================================================

var RANK = { off: 0, soft: 1, normal: 2, hard: 3 };

function normClass(s) {
    return String(s === undefined || s === null ? "" : s).trim().toLowerCase();
}

function normAddr(s) {
    if (s === undefined || s === null)
        return "";
    var t = String(s).trim().toLowerCase();
    if (t === "" || t === "0x0" || t === "0x")
        return "";
    return t.indexOf("0x") === 0 ? t : "0x" + t;
}

// Normalize idle.jsonc `autoClasses` into { normKey: { key, mode, when, rank } }.
// Entries set to "off" or with empty keys are omitted.
function parseRules(raw) {
    var out = {};
    if (raw === null || typeof raw !== "object" || raw instanceof Array)
        return out;
    for (var k in raw) {
        var key = normClass(k);
        if (key === "")
            continue;
        var v = raw[k];
        var mode = "";
        var when = "open";
        if (typeof v === "string") {
            mode = v;
        } else if (v !== null && typeof v === "object" && !(v instanceof Array)) {
            mode = typeof v.mode === "string" ? v.mode : "normal";
            when = v.when === "focused" ? "focused" : "open";
        } else {
            continue;
        }
        var r = RANK[mode];
        if (r === undefined || r <= 0)
            continue;
        out[key] = { key: key, mode: mode, when: when, rank: r };
    }
    return out;
}

function hasRules(rules) {
    if (!rules || typeof rules !== "object")
        return false;
    for (var k in rules)
        if (Object.prototype.hasOwnProperty.call(rules, k))
            return true;
    return false;
}

// Parse `hyprctl -j clients` output. Returns null on invalid JSON, else normalized mapped windows.
function parseClients(text) {
    var list;
    try {
        list = JSON.parse(String(text));
    } catch (e) {
        return null;
    }
    if (!(list instanceof Array))
        return null;
    var out = [];
    for (var i = 0; i < list.length; i++) {
        var c = list[i];
        if (!c || c.mapped === false)
            continue;
        var addr = normAddr(c.address);
        if (addr === "")
            continue;
        out.push({
            address: addr,
            cls: String(c["class"] || ""),
            initialClass: String(c.initialClass || ""),
            focusHistoryId: typeof c.focusHistoryID === "number" ? c.focusHistoryID : -1
        });
    }
    return out;
}

// Parse `hyprctl -j activewindow` output into a normalized address or "".
function parseActive(text) {
    var obj;
    try {
        obj = JSON.parse(String(text));
    } catch (e) {
        return "";
    }
    return obj && typeof obj === "object" && obj.address ? normAddr(obj.address) : "";
}

function _ruleFor(rules, cls, initialClass) {
    var a = normClass(cls);
    var b = normClass(initialClass);
    var rCls = a !== "" && Object.prototype.hasOwnProperty.call(rules, a) ? rules[a] : null;
    var rInit = b !== "" && Object.prototype.hasOwnProperty.call(rules, b) ? rules[b] : null;
    return { rCls: rCls, rInit: rInit };
}

// Match normalized rules against a list of clients and the active window's address.
// Returns { active, mode, rank, cls, ruleKey }.
function match(rules, clients, activeAddress) {
    var none = { active: false, mode: "", rank: 0, cls: "", ruleKey: "" };
    if (!hasRules(rules) || !clients || typeof clients.length !== "number")
        return none;
    var active = normAddr(activeAddress);
    var best = null;
    for (var i = 0; i < clients.length; i++) {
        var c = clients[i];
        if (!c || c.mapped === false)
            continue;
        var addr = normAddr(c.address);
        var isFocused = active !== "" && addr !== "" && addr === active;
        var cls = String(c.cls !== undefined ? c.cls : (c["class"] || ""));
        var init = String(c.initialClass || "");
        var found = _ruleFor(rules, cls, init);
        var cands = [
            found.rCls ? { rule: found.rCls, label: cls } : null,
            found.rInit && found.rInit !== found.rCls ? { rule: found.rInit, label: init } : null
        ];
        for (var j = 0; j < cands.length; j++) {
            var cand = cands[j];
            if (!cand)
                continue;
            if (cand.rule.when === "focused" && !isFocused)
                continue;
            var hist = typeof c.focusHistoryId === "number" && c.focusHistoryId >= 0
                ? c.focusHistoryId
                : (typeof c.focusHistoryID === "number" && c.focusHistoryID >= 0 ? c.focusHistoryID : Infinity);
            if (!best
                || cand.rule.rank > best.rank
                || (cand.rule.rank === best.rank && isFocused && !best.focused)
                || (cand.rule.rank === best.rank && isFocused === best.focused && hist < best.hist)) {
                best = {
                    active: true,
                    mode: cand.rule.mode,
                    rank: cand.rule.rank,
                    cls: cand.label || cls || init,
                    ruleKey: cand.rule.key,
                    focused: isFocused,
                    hist: hist
                };
            }
        }
    }
    return best ? { active: true, mode: best.mode, rank: best.rank, cls: best.cls, ruleKey: best.ruleKey } : none;
}
