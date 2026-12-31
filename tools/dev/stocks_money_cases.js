#!/usr/bin/env node
// stocks_money_cases.js -- the stocks in somebody's own currency: the table of countries and their money (Money.js, against iso-codes where that
// is installed), which pair is asked for and which way round, whose prices the real figures are counted in and how the IMF's answer is read
// (Markets.js), the same portfolio counted in five currencies (Portfolio.js, on the mock's captured data), and how an amount is written.
//
//   node tools/dev/stocks_money_cases.js           STOCKS_MONEY RESULT PASS | FAIL
//   ARM=all node tools/dev/stocks_money_cases.js   every fault must be seen: STOCKS_MONEY ARMS PASS | FAIL
"use strict";
const fs = require("fs"), path = require("path"), vm = require("vm");
const ROOT = path.resolve(__dirname, "../.."), D = "modules/stocks/data/", MONEY = "modules/common/locale/Money.js";
// arm: [file, what it says, what the fault says, the start of the check that must see it]
const ARMS = {
    land: [MONEY, "CH CHE CHF", "CH CHE EUR", "iso-codes"],
    shared: [MONEY, "currencyOf(c) === currency ? c", "c ? c", "whose prices"],
    decimals: [MONEY, "WHOLE.indexOf(currency) >= 0", "false", "written"],
    rounded: [D + "Markets.js", "(PER_USD[base] || 1) >= 10", "(PER_USD[base] || 1) >= 1e9", "the pair"],
    unturned: [D + "Markets.js", "s.c.map(_turned)", "s.c", "yen in dollars: the spark"],
    history: [D + "Markets.js", "c: hist.c.map(_turned)", "c: hist.c", "yen in dollars: paid"],
    euroland: [D + "Markets.js", 'geo === "EA" || EURO.indexOf(geo) >= 0', "true", "who is asked"],
    level: [D + "Markets.js", "q.v * level", "q.v", "months and quarters"],
    quarter: [D + "Markets.js", "Number(q.slice(5)) * 3 - k", "Number(q.slice(5)) * 3", "quarters alone"],
    base: [D + "Portfolio.js", "code === ctx.base)", 'code === "EUR")', "in "],
    fiveday: [D + "Portfolio.js", "pair ? Markets.fxSpark(pair, sp5[pair.symbol]) : NO_SPARK", "NO_SPARK", "five days"]
};

function load(rel, arm, seen) {
    seen = seen || {};
    if (seen[rel]) return seen[rel];
    let src = fs.readFileSync(path.join(ROOT, rel), "utf8");
    if (arm && ARMS[arm][0] === rel) {
        if (!src.includes(ARMS[arm][1])) throw new Error("the anchor of " + arm + " is gone");
        src = src.replace(ARMS[arm][1], () => ARMS[arm][2]);
    }
    const box = vm.createContext({ console });
    src = src.replace(/^\.pragma.*$/m, "").replace(/^\.import "([^"]+)" as (\w+)$/mg, (m, file, name) => {
        box[name] = load(path.join(path.dirname(rel), file), arm, seen);
        return "";
    });
    vm.runInContext(src, box, { filename: rel });
    return seen[rel] = box;
}

function run(arm) {
    const fails = [], seen = {};
    let n = 0;
    const is = (name, got, want) => { n++; if (JSON.stringify(got) !== JSON.stringify(want)) fails.push(name + ": " + JSON.stringify(got) + " instead of " + JSON.stringify(want)); };
    const near = (name, got, want, part) => { n++; if (!(Math.abs(got - want) <= Math.abs(want) * part + 1e-9)) fails.push(name + ": " + got + " instead of " + want); };
    const Money = load(MONEY, arm, seen), M = load(D + "Markets.js", arm, seen), P = load(D + "Portfolio.js", arm, seen), F = load(D + "StocksFormat.js", arm, seen);

    // ---- the table
    const iso = "/usr/share/iso-codes/json/";
    is("the table's form", Money.COUNTRIES.filter(r => !/^[A-Z]{2} [A-Z]{3} [A-Z]{3}$/.test(r)), []);
    if (fs.existsSync(iso + "iso_4217.json")) {
        const lands = JSON.parse(fs.readFileSync(iso + "iso_3166-1.json"))["3166-1"], money = JSON.parse(fs.readFileSync(iso + "iso_4217.json"))["4217"].map(m => m.alpha_3);
        is("iso-codes: the three letters", lands.filter(l => Money.alpha3(l.alpha_2) && Money.alpha3(l.alpha_2) !== l.alpha_3).map(l => l.alpha_2), []);
        is("iso-codes: no such money", Money.COUNTRIES.filter(r => !money.includes(r.slice(7))), []);
        // a currency is named after a country that uses it, but for the ones several share
        is("iso-codes: a money without its country", [...new Set(Money.COUNTRIES.map(r => r.slice(7)).filter(c => !Money.home(c)))].sort(), ["EUR", "XAF", "XCD", "XCG", "XOF", "XPF"]);
        is("iso-codes: known by heart", ["US", "GB", "CH", "LI", "JP", "HR", "BG", "TW"].map(Money.currencyOf), ["USD", "GBP", "CHF", "CHF", "JPY", "EUR", "EUR", "TWD"]);
    }

    // ---- the pair
    const pair = (a, b) => { const p = M.fxPair(a, b); return p && p.symbol + (p.inverse ? " turned" : ""); };
    is("the pair: as it always was for the euro", ["USD", "GBp", "SEK", "EUR"].map(c => pair(c, "EUR")), ["USDEUR=X", "GBPEUR=X", "SEKEUR=X", null]);
    is("the pair: turned where four decimals say nothing", [["JPY", "USD"], ["JPY", "EUR"], ["IDR", "CHF"], ["USD", "JPY"], ["KRW", "JPY"]].map(p => pair(...p)),
       ["USDJPY=X turned", "EURJPY=X turned", "CHFIDR=X turned", "USDJPY=X", "KRWJPY=X"]);
    is("the pair: no money yet", pair("USD", ""), null);

    // ---- the prices
    is("whose prices", [["BE", "EUR"], ["US", "EUR"], ["US", "USD"], ["EC", "USD"], ["BE", "USD"], ["LI", "CHF"], ["BE", "CHF"], ["", "GBP"], ["SN", "XOF"], ["BE", "XOF"]]
       .map(a => M.hicpGeo(...a)), ["BE", "EA", "US", "EC", "US", "LI", "CH", "GB", "SN", ""]);
    is("who is asked", ["BE", "EA", "US", "SE", "XX"].map(g => (/eurostat|imf/.exec(M.hicpUrl(g)) || [""])[0]), ["eurostat", "eurostat", "imf", "imf", ""]);
    is("who is asked: by three letters", /\/CPI\/CHE\.CPI\._T\.IX\.M\+Q\?/.test(M.hicpUrl("CH")), true);
    const series = (f, obs) => '<Series COUNTRY="X" FREQUENCY="' + f + '" SCALE="0">' + obs.map(o => '<Obs TIME_PERIOD="' + o[0] + '" OBS_VALUE="' + o[1] + '" DERIVATION_TYPE="O"/>').join("") + "</Series>";
    const xml = (...s) => "<?xml version='1.0' encoding='UTF-8'?><message:DataSet>" + s.join("") + "</message:DataSet>";
    const months = [["2024-M04", 100], ["2024-M05", 102], ["2024-M06", 104], ["2024-M10", 110]];
    is("months", M.parseHicp(xml(series("M", months))), { "2024-04": 100, "2024-05": 102, "2024-06": 104, "2024-10": 110 });
    is("quarters alone", M.parseHicp(xml(series("Q", [["2023-Q4", 50], ["2024-Q1", 51]]))),
       { "2023-10": 50, "2023-11": 50, "2023-12": 50, "2024-01": 51, "2024-02": 51, "2024-03": 51 });
    is("months and quarters: the quarters before them, on their level", M.parseHicp(xml(series("M", months), series("Q", [["2024-Q1", 50], ["2024-Q2", 51], ["2024-Q4", 60]]))),
       { "2024-04": 100, "2024-05": 102, "2024-06": 104, "2024-10": 110, "2024-01": 100, "2024-02": 100, "2024-03": 100 });
    is("nobody publishes one", M.parseHicp(xml("")), {});
    const json = name => JSON.parse(fs.readFileSync(path.join(ROOT, D, "fixtures", name + ".json"), "utf8"));
    is("Eurostat's own", Object.keys(M.parseHicp(json("hicp_BE"))).length > 300 && M.parseHicp(JSON.stringify(json("hicp_BE")))["2024-01"] > 100, true);

    // ---- one portfolio, five currencies: each figure of today is the euro one at today's rate, and what was paid is at the day's own
    const now = json("captured").capturedAtMs, slug = s => s.replace(/[^A-Za-z0-9.\-]/g, "_");
    const quotes = M.parseSpark(json("spark"), now), five = M.parseSpark(json("spark_5d"), now);
    const hist = name => M.parseChart(json(name), now);
    const held = [["ASML.AS", "2024-03-11", 10, 880], ["AAPL", "2023-05-02", 12, 169], ["VOD.L", "2023-05-02", 900, 93.3]]
        .map(h => ({ symbol: h[0], actions: [{ type: "buy", date: h[1], shares: h[2], price: h[3], fees: 5 }] }));
    const history = {};
    held.forEach(h => history[h.symbol] = hist("history_" + slug(h.symbol)));
    const euro = { USD: P._daySeries(hist("fx_USDEUR_X")), GBP: P._daySeries(hist("fx_GBPEUR_X")) }, pounds = hist("fx_GBPEUR_X");
    const dayOf = pounds.t.map(t => M.barDay(t, pounds.meta.gmtoffset));
    // one unit of `code` in euros, now and through time; a yen and a franc are made up out of the pound's days
    const live = { EUR: 1, USD: quotes["USDEUR=X"].price, GBP: quotes["GBPEUR=X"].price, CHF: 1.06, JPY: 0.0061 };
    const on = (code, day) => euro[code] ? P._at(euro[code], day) : live[code];
    const input = (base, spark5d) => {
        const fx = {};
        ["EUR", "USD", "GBP"].filter(c => c !== base).forEach(code => {
            const p = M.fxPair(code, base), say = v => p.inverse ? 1 / v : v, r = say(live[code] / live[base]);
            const q = { price: r, prevClose: r, spark: { t: [now - 6e5], c: [r] } };
            if (spark5d) spark5d[p.symbol] = q;
            fx[code] = M.fxFeed(p, q, { t: pounds.t, meta: pounds.meta, c: dayOf.map(d => say(on(code, d) / on(base, d))) });
        });
        return { currency: base, nowMs: now, withholding: 0.15, holdings: held, quotes, history, fx, hicp: {}, tzOffsetSec: 0, spark5d };
    };
    const euros = input("EUR"), inEuros = P.compute(euros);
    is("in EUR: no error", [inEuros.currency, inEuros.errors], ["EUR", []]);
    const [day0, month0] = ["1D", "1M"].map(r => P.valueSeries(euros, inEuros, r).value);
    ["USD", "GBP", "CHF", "JPY"].forEach(base => {
        const five5 = Object.assign({}, five), inp = input(base, five5), p = P.compute(inp);
        is("in " + base + ": no error", [p.currency, p.errors], [base, []]);
        near("in " + base + ": the value", p.value * live[base], inEuros.value, 1e-6);
        near("in " + base + ": today's gain", p.dayGain * live[base], inEuros.dayGain, 1e-6);
        const paid = h => h.trades[0].amount;
        near("in " + base + ": what was paid, at that day's rate", paid(p.holdings[1]) * on(base, "2023-05-02"), paid(inEuros.holdings[1]), 1e-3);
        const today = P.valueSeries(inp, p, "1D"), week = P.valueSeries(inp, p, "5D"), month = P.valueSeries(inp, p, "1M");
        near("in " + base + ": the day's line starts where it should", today.value[0] * live[base], day0[0], 0.02);
        near("in " + base + ": the month's line", month.value[3] * live[base], month0[3], 0.05);
        near("in " + base + ": five days", week.value[week.value.length - 2] * live[base], p.value * live[base], 0.05);
    });
    is("five days by their own rates", (() => {
        const mine = {}, inp = input("JPY", mine);
        ["EUR", "USD", "GBP"].forEach(c => { const s = mine[M.fxPair(c, "JPY").symbol]; s.spark = { t: [five["ASML.AS"].spark.t[0]], c: [s.price * 2] }; });
        inp.spark5d = Object.assign({}, five, mine);
        const w = P.valueSeries(inp, P.compute(inp), "5D");
        return Math.round(w.value[5] / (inEuros.value / 0.0061));
    })(), 2);
    // a stock in yen, counted in dollars: the pair comes the other way round, 150 yen a dollar the day it was bought and 160 today
    const days = ["2026-03-02", "2026-09-23"].map(d => M.dayMs(d)), yen = M.fxPair("JPY", "USD");
    const tokyo = P.compute({ currency: "USD", nowMs: now, holdings: [{ symbol: "T", actions: [{ type: "buy", date: "2026-03-02", shares: 100, price: 3000 }] }],
        quotes: { T: { symbol: "T", currency: "JPY", price: 3200, prevClose: 3200, gmtoffset: 0, spark: { t: [], c: [] } } }, history: {}, hicp: {},
        fx: { JPY: M.fxFeed(yen, { price: 160, prevClose: 158, spark: { t: [now], c: [160] } }, { t: days, c: [150, null], meta: { gmtoffset: 0 } }) } });
    near("yen in dollars: worth", tokyo.value, 2000, 1e-9);
    near("yen in dollars: paid", tokyo.bought, 2000, 1e-9);
    near("yen in dollars: today", tokyo.dayGain, 2000 - 320000 / 158, 1e-9);
    is("yen in dollars: the spark", M.fxSpark(yen, { spark: { t: [1, 2], c: [160, 0] } }), { t: [1, 2], c: [1 / 160, null] });
    is("in francs without a rate: said, not counted", (() => { const i = input("CHF"); delete i.fx.USD; return P.compute(i).errors; })(), ["no USD to CHF rate yet: USD holdings are not counted"]);
    is("the real figures need prices", [P.compute(input("USD")).hicpLatest, P.compute(Object.assign(input("USD"), { hicp: { "2023-05": 100, "2026-08": 110 } })).hicpLatest], ["", "2026-08"]);

    // ---- how it is written
    is("written", ["EUR", "USD", "JPY", "CHF", "SEK"].map(c => F.money(-18100.8, c)), ["−€18,100.80", "−$18,100.80", "−¥18,101", "−CHF\u00a018,100.80", "−SEK\u00a018,100.80"]);
    is("written: a gain", [F.signedMoney(12.3, "EUR"), F.signedMoney(0.3, "JPY"), F.signedMoney(-1.2e9, "IDR"), F.money(NaN, "USD")], ["+€12.30", "¥0", "−IDR\u00a01,200,000,000", "—"]);
    is("written: an axis", [F.axisMoney(40000, "EUR"), F.axisMoney(12500, "EUR"), F.axisMoney(800, "USD"), F.axisMoney(-2.5e6, "JPY"), F.axisMoney(3e9, "IDR")],
       ["€40k", "€12.5k", "$800", "−¥2.5M", "IDR\u00a03B"]);
    is("written: the slot is the figure's own shape", F.signedMoneyTemplate(-1234.5, "CHF"), "+CHF\u00a08,888.88");
    return { n, fails };
}

if (process.env.ARM === "all") {
    let bad = 0;
    for (const arm of Object.keys(ARMS)) {
        const hit = run(arm).fails.find(f => f.startsWith(ARMS[arm][3]));
        if (!hit) bad++;
        console.log("  arm " + arm + ": " + (hit ? "failed as it must (" + hit.slice(0, 90) + ")" : "DID NOT BITE"));
    }
    console.log("STOCKS_MONEY ARMS " + (bad ? "FAIL" : "PASS"));
    process.exit(bad ? 1 : 0);
}
const r = run(process.env.ARM);
r.fails.forEach(f => console.log("  FAIL " + f));
console.log("STOCKS_MONEY RESULT " + (r.fails.length ? "FAIL" : "PASS") + " (" + r.n + " checks)");
process.exit(r.fails.length ? 1 : 0);
