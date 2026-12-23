.pragma library

// =============================================================================
// ical.js — Minimal RFC 5545 tokenizer
//
// parseIcs(text) -> {
//   calendar: { prodId, version, calName, calDesc, timezone, refreshInterval },
//   events:   [ {
//       uid, summary, description, location,
//       dtstart: { value: Date, tzid, isDate, raw },   // isDate = all-day
//       dtend:   { value: Date, tzid, isDate, raw },   // may be null
//       rrule:   { freq, interval, count, until, byday, bymonth, bymonthday }
//                | null,
//       exdates: [ Date, ... ],
//       sequence, status, rawBlock
//   }, ... ],
//   timezones: { [tzid]: { tzid, standardOffset, daylightOffset, ... } }
// }
//
// ZONES. A time with a TZID is read in that zone's clock, from the feed's own VTIMEZONE block (its STANDARD and
// DAYLIGHT observances: an offset, the instant it starts, the yearly rule it repeats by). Every publisher sends the
// block (Google, iCloud, Proton, Outlook -- Outlook names its zones the Windows way, "Romance Standard Time", which no
// zone database would know), so no database is needed. Such an event carries `zone` (wall ms -> offset ms, the wall
// read as UTC fields) and `wallMs` on its dtstart / dtend: rrule.js recurs it in ITS clock and converts each
// occurrence. A TZID with no block is read as the machine's local time, as before.
//
// fetchUrl(url): the address curl is given. A `webcal://` / `webcals://` link (iCloud's "public calendar" link, many
// apps' subscribe buttons) is plain HTTPS; curl knows no `webcal` scheme.
//
// Known limitations (intentional):
//   - BYSETPOS / BYYEARDAY / BYWEEKNO recurrence rules are parsed into the
//     rrule object but rrule.js ignores them.
// =============================================================================

function fetchUrl(url) {
    const u = String(url || "").trim();
    const m = /^webcals?:\/\//i.exec(u);
    return m ? "https://" + u.slice(m[0].length) : u;
}

// ---------- Zones (VTIMEZONE) ----------

// "+0100", "-0500", "+053000" -> ms east of UTC
function _offsetMs(v) {
    const m = /^([+-])(\d{2})(\d{2})(\d{2})?$/.exec(String(v || "").trim());
    if (!m) return null;
    const ms = ((+m[2]) * 3600 + (+m[3]) * 60 + (m[4] ? +m[4] : 0)) * 1000;
    return m[1] === "-" ? -ms : ms;
}
// The wall clock of a DATE-TIME value as UTC fields (no zone applied): "20261025T030000" -> ms.
function _wallOf(value) {
    const v = String(value || "");
    const y = parseInt(v.slice(0, 4), 10), mo = parseInt(v.slice(4, 6), 10) - 1, d = parseInt(v.slice(6, 8), 10);
    if (v.length < 15 || v[8] !== "T")
        return Date.UTC(y, mo, d);
    return Date.UTC(y, mo, d, parseInt(v.slice(9, 11), 10), parseInt(v.slice(11, 13), 10), parseInt(v.slice(13, 15), 10) || 0);
}
const _DAYS = { SU: 0, MO: 1, TU: 2, WE: 3, TH: 4, FR: 5, SA: 6 };
// The wall instant a yearly observance starts in YEAR: its month (BYMONTH, else DTSTART's), its day (BYDAY "2SU" /
// "-1SU", else BYMONTHDAY, else DTSTART's day), DTSTART's time of day.
function _onsetIn(o, year) {
    const st = new Date(o.startWall);
    const tod = st.getUTCHours() * 3600000 + st.getUTCMinutes() * 60000 + st.getUTCSeconds() * 1000;
    const r = o.rrule;
    const mo = r && r.bymonth ? r.bymonth - 1 : st.getUTCMonth();
    let day = st.getUTCDate();
    if (r && r.byday && r.byday.length > 0) {
        const want = _DAYS[r.byday[0].day];
        const n = r.byday[0].offset || 1;
        if (n > 0) {
            const first = new Date(Date.UTC(year, mo, 1)).getUTCDay();
            day = 1 + ((want - first + 7) % 7) + 7 * (n - 1);
        } else {
            const lastDate = new Date(Date.UTC(year, mo + 1, 0)).getUTCDate();
            const last = new Date(Date.UTC(year, mo, lastDate)).getUTCDay();
            day = lastDate - ((last - want + 7) % 7) + 7 * (n + 1);
        }
    } else if (r && r.bymonthday) {
        day = r.bymonthday;
    }
    return Date.UTC(year, mo, day) + tod;
}
// zone(wallMs) -> ms east of UTC in force at that wall time: the observance whose latest start is not after it.
function _zoneFn(tz) {
    const obs = tz.observances.filter(function (o) { return o.offsetTo !== null && o.startWall !== null; });
    if (obs.length === 0)
        return null;
    return function (wall) {
        const year = new Date(wall).getUTCFullYear();
        let best = null, bestAt = -Infinity, first = null, firstAt = Infinity;
        for (let i = 0; i < obs.length; i++) {
            const o = obs[i];
            const starts = [];
            if (o.rrule) {
                for (let y = year - 1; y <= year; y++) {
                    const at = _onsetIn(o, y);
                    if (at < o.startWall) continue;
                    if (o.untilMs !== null && at - (o.offsetFrom || 0) > o.untilMs) continue;
                    starts.push(at);
                }
            } else {
                starts.push(o.startWall);
            }
            for (let j = 0; j < o.rdates.length; j++)
                starts.push(o.rdates[j]);
            for (let j = 0; j < starts.length; j++) {
                if (starts[j] <= wall && starts[j] > bestAt) { best = o; bestAt = starts[j]; }
                if (starts[j] < firstAt) { first = o; firstAt = starts[j]; }
            }
            if (o.startWall < firstAt) { first = o; firstAt = o.startWall; }
        }
        if (best)
            return best.offsetTo;
        return first.offsetFrom !== null ? first.offsetFrom : first.offsetTo;
    };
}

// ---------- Line unfolding + tokenising ----------

function _unfold(text) {
    // RFC 5545: lines wrapped at 75 octets may continue on next line with a
    // single leading space or tab. Join those back before parsing.
    let lines = text.replace(/\r\n/g, "\n").split("\n");
    let out = [];
    for (let i = 0; i < lines.length; i++) {
        let l = lines[i];
        if (l.length === 0) continue;
        if ((l[0] === " " || l[0] === "\t") && out.length > 0) {
            out[out.length - 1] += l.slice(1);
        } else {
            out.push(l);
        }
    }
    return out;
}

function _parseLine(line) {
    // Split at first unquoted ":" → "NAME;params" vs "value".
    let colonIdx = -1;
    let inQuotes = false;
    for (let i = 0; i < line.length; i++) {
        let c = line[i];
        if (c === '"') inQuotes = !inQuotes;
        else if (c === ':' && !inQuotes) { colonIdx = i; break; }
    }
    if (colonIdx < 0) return { name: line, params: {}, value: "" };

    let left = line.slice(0, colonIdx);
    let value = line.slice(colonIdx + 1);

    // Split left on unquoted ';' → "NAME" ; param1=x ; param2="y;z"
    let parts = [];
    let start = 0;
    inQuotes = false;
    for (let i = 0; i < left.length; i++) {
        let c = left[i];
        if (c === '"') inQuotes = !inQuotes;
        else if (c === ';' && !inQuotes) {
            parts.push(left.slice(start, i));
            start = i + 1;
        }
    }
    parts.push(left.slice(start));

    let name = parts[0].toUpperCase();
    let params = {};
    for (let i = 1; i < parts.length; i++) {
        let p = parts[i];
        let eq = p.indexOf('=');
        if (eq < 0) continue;
        let pname = p.slice(0, eq).toUpperCase();
        let pval = p.slice(eq + 1);
        // Strip surrounding quotes
        if (pval.length >= 2 && pval[0] === '"' && pval[pval.length-1] === '"')
            pval = pval.slice(1, -1);
        params[pname] = pval;
    }
    return { name: name, params: params, value: value };
}

// ---------- Date / datetime parsing ----------

function _parseIcsDate(value, params) {
    // Shapes:
    //   "YYYYMMDD"                 -> all-day (DATE value)
    //   "YYYYMMDDTHHMMSS"          -> floating / TZID-qualified local time
    //   "YYYYMMDDTHHMMSSZ"         -> UTC
    //   Params may include VALUE=DATE or TZID=<zone>.
    let isDate = params.VALUE === "DATE"
              || (value.length === 8 && !value.includes("T"));
    let tzid = params.TZID || null;

    let y = parseInt(value.slice(0, 4), 10);
    let mo = parseInt(value.slice(4, 6), 10) - 1;
    let d = parseInt(value.slice(6, 8), 10);

    if (isDate) {
        return { value: new Date(y, mo, d, 0, 0, 0, 0), tzid, isDate: true, raw: value };
    }

    let h = parseInt(value.slice(9, 11), 10);
    let mi = parseInt(value.slice(11, 13), 10);
    let s = parseInt(value.slice(13, 15), 10) || 0;
    let isUtc = value.endsWith("Z");

    let dt = isUtc
        ? new Date(Date.UTC(y, mo, d, h, mi, s))
        : new Date(y, mo, d, h, mi, s);  // local-time interpretation

    return { value: dt, tzid, isDate: false, raw: value };
}

function _parseRRule(str) {
    // FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE,FR;COUNT=10;UNTIL=20260601T000000Z
    let out = {};
    let parts = str.split(";");
    for (let i = 0; i < parts.length; i++) {
        let kv = parts[i].split("=");
        if (kv.length !== 2) continue;
        let k = kv[0].toUpperCase();
        let v = kv[1];
        if (k === "INTERVAL" || k === "COUNT" || k === "BYSETPOS"
            || k === "BYMONTH" || k === "BYMONTHDAY" || k === "BYYEARDAY"
            || k === "BYWEEKNO") {
            out[k.toLowerCase()] = parseInt(v, 10);
        } else if (k === "BYDAY") {
            // Each token: optional signed prefix + 2-letter day (MO,TU,...)
            out.byday = v.split(",").map(function(t) {
                let m = /^(-?\d+)?([A-Z]{2})$/.exec(t);
                if (!m) return null;
                return { offset: m[1] ? parseInt(m[1], 10) : 0, day: m[2] };
            }).filter(function(x) { return !!x; });
        } else if (k === "UNTIL") {
            out.until = _parseIcsDate(v, {}).value;
        } else {
            out[k.toLowerCase()] = v;
        }
    }
    return out;
}

function _unescape(s) {
    if (!s) return s;
    return s.replace(/\\n/g, "\n")
            .replace(/\\,/g, ",")
            .replace(/\\;/g, ";")
            .replace(/\\\\/g, "\\");
}

// ---------- Top-level parse ----------

function parseIcs(text) {
    let lines = _unfold(text);
    let calendar = {};
    let events = [];
    let timezones = {};

    let stack = [];   // block-name stack: VCALENDAR, VEVENT, VTIMEZONE, ...
    let current = null;
    let rawBlockLines = [];

    for (let i = 0; i < lines.length; i++) {
        let line = lines[i];
        let parsed = _parseLine(line);

        if (parsed.name === "BEGIN") {
            stack.push(parsed.value.toUpperCase());
            let block = parsed.value.toUpperCase();
            if (block === "VEVENT") {
                current = { exdates: [], rawBlockLines: [] };
                rawBlockLines = [];
            } else if (block === "VTIMEZONE") {
                current = { tzid: null, children: [], observances: [] };
            } else if ((block === "STANDARD" || block === "DAYLIGHT") && current && current.observances) {
                current.observances.push({ kind: block, offsetTo: null, offsetFrom: null, startWall: null, rrule: null, untilMs: null, rdates: [] });
            }
            continue;
        }

        if (parsed.name === "END") {
            let block = parsed.value.toUpperCase();
            if (block === "VEVENT" && current) {
                current.rawBlock = rawBlockLines.join("\n");
                events.push(current);
                current = null;
            } else if (block === "VTIMEZONE" && current && current.tzid) {
                timezones[current.tzid] = current;
                current = null;
            }
            stack.pop();
            continue;
        }

        let ctx = stack[stack.length - 1];

        if (ctx === "VCALENDAR" && !current) {
            switch (parsed.name) {
                case "PRODID":  calendar.prodId = parsed.value; break;
                case "VERSION": calendar.version = parsed.value; break;
                case "X-WR-CALNAME":  calendar.calName = parsed.value; break;
                case "X-WR-CALDESC":  calendar.calDesc = parsed.value; break;
                case "X-WR-TIMEZONE": calendar.timezone = parsed.value; break;
                case "REFRESH-INTERVAL":
                case "X-PUBLISHED-TTL":
                    calendar.refreshInterval = parsed.value; break;
            }
            continue;
        }

        if (ctx === "VTIMEZONE" && current) {
            if (parsed.name === "TZID") current.tzid = parsed.value;
            current.children.push(parsed);
            continue;
        }

        if ((ctx === "STANDARD" || ctx === "DAYLIGHT") && current && current.observances && current.observances.length > 0) {
            const o = current.observances[current.observances.length - 1];
            switch (parsed.name) {
                case "TZOFFSETTO":   o.offsetTo = _offsetMs(parsed.value); break;
                case "TZOFFSETFROM": o.offsetFrom = _offsetMs(parsed.value); break;
                case "DTSTART":      o.startWall = _wallOf(parsed.value); break;
                case "RRULE": {
                    o.rrule = _parseRRule(parsed.value);
                    const um = /(?:^|;)UNTIL=([0-9TZ]+)/i.exec(parsed.value);
                    o.untilMs = um ? _wallOf(um[1]) : null;   // UNTIL of an observance is UTC
                    break;
                }
                case "RDATE": {
                    const ts = parsed.value.split(",");
                    for (let j = 0; j < ts.length; j++) o.rdates.push(_wallOf(ts[j]));
                    break;
                }
            }
            continue;
        }

        if (ctx === "VEVENT" && current) {
            rawBlockLines.push(line);
            switch (parsed.name) {
                case "UID":         current.uid         = parsed.value; break;
                case "SUMMARY":     current.summary     = _unescape(parsed.value); break;
                case "DESCRIPTION": current.description = _unescape(parsed.value); break;
                case "LOCATION":    current.location    = _unescape(parsed.value); break;
                case "DTSTART":     current.dtstart     = _parseIcsDate(parsed.value, parsed.params); break;
                case "DTEND":       current.dtend       = _parseIcsDate(parsed.value, parsed.params); break;
                case "RRULE":       current.rrule       = _parseRRule(parsed.value); break;
                case "EXDATE": {
                    // EXDATE may contain comma-separated list.
                    let tokens = parsed.value.split(",");
                    for (let j = 0; j < tokens.length; j++) {
                        let pd = _parseIcsDate(tokens[j], parsed.params);
                        if (pd && pd.value) current.exdates.push(pd);
                    }
                    break;
                }
                case "SEQUENCE":    current.sequence    = parseInt(parsed.value, 10); break;
                case "STATUS":      current.status      = parsed.value; break;
            }
            continue;
        }
    }

    // Zoned times: now that every VTIMEZONE is known (a feed may send them after its events).
    const zones = {};
    for (const id in timezones)
        zones[id] = _zoneFn(timezones[id]);
    const place = function (d) {
        const z = d && !d.isDate && d.tzid && !/Z$/.test(d.raw) ? zones[d.tzid] : null;
        if (!z)
            return null;
        d.wallMs = _wallOf(d.raw);
        d.value = new Date(d.wallMs - z(d.wallMs));
        return z;
    };
    for (let i = 0; i < events.length; i++) {
        const ev = events[i];
        const z = place(ev.dtstart);
        place(ev.dtend);
        if (z) {
            ev.zone = z;
            // rrule.js compares exceptions with occurrences in the series' own clock
            ev.exdates = ev.exdates.map(function (pd) {
                return pd.tzid === ev.dtstart.tzid && !pd.isDate && !/Z$/.test(pd.raw) ? new Date(_wallOf(pd.raw))
                    : (/Z$/.test(pd.raw) ? new Date(pd.value.getTime() + z(pd.value.getTime())) : new Date(_wallOf(pd.raw)));
            });
        } else {
            ev.exdates = ev.exdates.map(function (pd) { return pd.value; });
        }
    }

    return { calendar: calendar, events: events, timezones: timezones };
}
