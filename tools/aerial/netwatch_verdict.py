"""The network watch's judge: a run's records -> episodes -> incidents -> ONE verdict. Pure (no clock, no files, no network).

    analyze(records)  -> stats {durationMs, episodes: [{l, startMs, endMs, kind, concurrent, minSignal, linkEvent}]}
    verdict(stats)    -> {verdict, headline, words, dominant, evidence}

THE RECORDS are lares-netwatch's JSONL (docs/aerial.md "The network watch"): `header`, `s` (a sample: l = layer, st = ok|slow|fail,
v = ms or dBm), `event` (kind disconnect|reconnect|roam), `fault` (l, open, startMs, endMs, kind), `summary`.

THE RULES, evidence first. Faults of several layers that overlap in time (within SLACK_MS) are ONE incident: a dead router makes the
DNS and the internet fail too, and counting those would drown the cause. Per incident, the first rule that holds names it:
    wifi        a link fault, a disconnect / roam event next to it, or a signal under WEAK_DBM during it
    router      the gateway stopped answering (loss) with a good signal
    congestion  only slowdowns (no loss), the gateway's or any layer's
    isp         the internet layer failed (TCP to the public resolvers / the connectivity page), gateway fine
    routerdns   the router's DNS failed while the public DNS answered and the internet was fine
    dns         every DNS failed, direct connections worked
    publicdns   only a public resolver failed
The dominant cause is the one with the most fault time; with more than one, the words name the dominant with counts.
"""

WEAK_DBM = -75
SLACK_MS = 10000

CAUSES = {
    "wifi": ("Wi-Fi", "the link dropped or the signal was weak"),
    "router": ("The router or its Wi-Fi", "the gateway stopped answering while the signal was good"),
    "routerdns": ("The router's DNS", "it stopped answering while the gateway and the public DNS were fine"),
    "isp": ("The internet line", "the router answered but nothing beyond it did"),
    "dns": ("DNS everywhere", "every resolver stopped answering while direct connections still worked"),
    "publicdns": ("A public resolver", "it stopped answering; your own DNS was fine"),
    "congestion": ("A busy line", "slowdowns only, no loss: the line or the air was crowded"),
}


ALSO = {"wifi": "Wi-Fi", "router": "the router", "routerdns": "the router's DNS", "isp": "the internet line", "dns": "DNS everywhere",
        "publicdns": "a public resolver", "congestion": "a busy line"}


def duration_words(ms):
    m = ms / 60000.0
    if m < 1:
        return "%d s" % max(1, round(ms / 1000.0))
    if m < 60:
        return "%d min" % round(m)
    h = m / 60.0
    return ("%d h" % round(h)) if abs(h - round(h)) < 0.05 else ("%.1f h" % h)


def analyze(records):
    """Episodes with their evidence, from the records of a run (open faults without a close end at the last record)."""
    last = 0
    start = 0
    eps, opened, events, link = [], {}, [], []
    for r in records:
        t = r.get("t")
        ms = r.get("ms") or r.get("endMs") or r.get("startMs") or 0
        last = max(last, ms)
        if t == "header":
            start = r.get("startMs", 0)
        elif t == "event":
            events.append(r)
        elif t == "s" and r.get("l") == "link" and isinstance(r.get("v"), (int, float)):
            link.append((ms, r["v"]))
        elif t == "fault":
            if r.get("open"):
                opened[r["l"]] = r
            else:
                opened.pop(r["l"], None)
                eps.append({"l": r["l"], "startMs": r["startMs"], "endMs": r["endMs"], "kind": r.get("kind", "fail")})
    for l, r in opened.items():
        eps.append({"l": l, "startMs": r["startMs"], "endMs": max(last, r["startMs"]), "kind": r.get("kind", "fail")})
    eps.sort(key=lambda e: (e["startMs"], e["l"]))
    for e in eps:
        lo, hi = e["startMs"] - SLACK_MS, e["endMs"] + SLACK_MS
        e["concurrent"] = sorted({o["l"] for o in eps if o is not e and o["startMs"] <= hi and o["endMs"] >= lo})
        e["linkEvent"] = any(ev.get("kind") in ("disconnect", "roam") and lo <= ev.get("ms", 0) <= hi for ev in events)
        sig = [v for ms, v in link if lo <= ms <= e["endMs"]]
        e["minSignal"] = min(sig) if sig else None
    end = max(last, max((e["endMs"] for e in eps), default=0))
    return {"durationMs": max(0, end - start) if start else 0, "episodes": eps}


def incidents(episodes):
    """Episodes that overlap (within SLACK_MS, transitively) are one incident: [{start, end, eps}]."""
    out = []
    for e in sorted(episodes, key=lambda e: e["startMs"]):
        if out and e["startMs"] <= out[-1]["end"] + SLACK_MS:
            out[-1]["eps"].append(e)
            out[-1]["end"] = max(out[-1]["end"], e["endMs"])
        else:
            out.append({"start": e["startMs"], "end": e["endMs"], "eps": [e]})
    return out


def cause_of(inc):
    eps = inc["eps"]
    failing = {e["l"] for e in eps if e["kind"] == "fail"}
    layers = {e["l"] for e in eps}
    weak = any(e.get("minSignal") is not None and e["minSignal"] < WEAK_DBM for e in eps)
    if "link" in layers or any(e.get("linkEvent") for e in eps) or weak:
        return "wifi"
    if "gateway" in failing:
        return "router"
    if "gateway" in layers:
        return "congestion"
    if "net" in failing:
        return "isp"
    if "rdns" in failing and "pdns" in failing:
        return "dns"
    if "rdns" in failing:
        return "routerdns"
    if "pdns" in failing:
        return "publicdns"
    return "congestion"


def verdict(stats):
    eps = stats.get("episodes", [])
    dur = stats.get("durationMs", 0)
    if not eps:
        return {"verdict": "clean", "headline": "No fault", "dominant": "clean",
                "words": "No fault in %s." % duration_words(dur) if dur else "No fault.",
                "evidence": {"incidents": 0, "byCause": {}, "minSignal": None}}
    by = {}
    mins = [e["minSignal"] for e in eps if e.get("minSignal") is not None]
    for inc in incidents(eps):
        c = cause_of(inc)
        b = by.setdefault(c, {"n": 0, "ms": 0})
        b["n"] += 1
        b["ms"] += max(0, inc["end"] - inc["start"])
    order = sorted(by, key=lambda c: (-by[c]["ms"], -by[c]["n"], c))
    dom = order[0]
    total = sum(b["n"] for b in by.values())
    name, why = CAUSES[dom]
    words = "%s: %s (%d of %d fault%s, %s)." % (name, why, by[dom]["n"], total, "" if total == 1 else "s", duration_words(by[dom]["ms"]))
    if len(order) > 1:
        words += " Also " + ", ".join("%s (%d)" % (ALSO[c], by[c]["n"]) for c in order[1:]) + "."
    return {"verdict": dom, "headline": name, "dominant": dom, "words": words,
            "evidence": {"incidents": total, "byCause": by, "minSignal": min(mins) if mins else None}}
