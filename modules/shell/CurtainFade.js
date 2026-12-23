.pragma library

// =============================================================================
// CurtainFade.js -- the theme curtain's line, seen from a RECT: ThemeWipe.localFade (a FadeColor's clock inside an island) and the
// curtain_styles probe (tools/dev/curtain_styles_probe.sh) are this one function, so what the probe proves is what the shell runs. No Qt in here.
//
//   STYLES                       the names, in the order of curtain_reveal.glsl's `style` (0 radial ... 7 truchet)
//   styleIndex(name)             the uniform's value; an unknown name is radial
//   bounds(name, w, h, ox, oy, soft, x0, y0, x1, y1) -> [a, b]
//        the progress window over which the rect goes from fully covered (p <= a: coverage 1) to fully revealed (p >= b: coverage 0), in
//        the window's item px; CONSERVATIVE (a is early, b is late), never tight
//   localFade(name, p, w, h, ox, oy, soft, x0, y0, x1, y1) -> 0 before the line reaches the rect, 1 when it has passed all of it
//
// THE TILED STYLES (louvres, herringbone, hexes, argyle, chevron, truchet; curtain_reveal.glsl): a cell starts at progress D * delay and has
// closed at D * delay + (1 - D), D = 0.5, `delay` being its centre's distance from the origin in the style's metric over the furthest the metric
// reaches on this screen. Every metric is monotone in (|dx|, |dy|), so over a rect the nearest and furthest delays are those of the nearest and
// furthest corners; a pixel's cell centre is at most the cell's radius (in that metric) from the pixel, which widens both ends. The cell
// sizes are the shader's: the same fit to the width, the same constants.
// =============================================================================
var STYLES = ["radial", "peel", "louvres", "herringbone", "hexes", "argyle", "chevron", "truchet"];
var D = 0.5;

function styleIndex(name) {
    var i = STYLES.indexOf(name);
    return i < 0 ? 0 : i;
}

function _clamp01(v) {
    return Math.max(0, Math.min(1, v));
}

function _hexN(x, y) {
    x = Math.abs(x);
    y = Math.abs(y);
    return Math.max(y, 0.8660254 * x + 0.5 * y);
}

// [dmin, dmax] of the cells' delays over the rect (0..1)
function _delays(name, w, h, ox, oy, x0, y0, x1, y1) {
    var nx = x0 <= ox && ox <= x1 ? 0 : Math.min(Math.abs(x0 - ox), Math.abs(x1 - ox));
    var ny = y0 <= oy && oy <= y1 ? 0 : Math.min(Math.abs(y0 - oy), Math.abs(y1 - oy));
    var fx = Math.max(Math.abs(x0 - ox), Math.abs(x1 - ox));
    var fy = Math.max(Math.abs(y0 - oy), Math.abs(y1 - oy));
    var mx = Math.max(ox, w - ox), my = Math.max(oy, h - oy);
    var lo, hi;
    if (name === "louvres") {
        var cw = w / Math.max(Math.floor(w / 64 + 0.5), 1), den = Math.max(mx, 1);
        lo = (nx - cw / 2) / den;
        hi = (fx + cw / 2) / den;
    } else if (name === "herringbone") {
        var denH = Math.hypot(mx, my) + 1, rH = 1.118034 * 34 + 1;
        lo = (Math.hypot(nx, ny) - rH) / denH;
        hi = (Math.hypot(fx, fy) + rH) / denH;
    } else if (name === "hexes") {
        var a = w / Math.max(Math.floor(w / 55.4256 + 0.5), 1) / 1.7320508, denX = Math.max(_hexN(mx, my), 1);
        lo = (_hexN(nx, ny) - a) / denX;
        hi = (_hexN(fx, fy) + a) / denX;
    } else if (name === "argyle") {
        var hd = w / Math.max(Math.floor(w / 45.2548 + 0.5), 1), denA = Math.max(mx + my, 1);
        lo = (nx + ny - hd) / denA;
        hi = (fx + fy + hd) / denA;
    } else if (name === "chevron") {
        // a cell's centre is within a quarter period in x and half a band plus the arm's rise (amp = lam / 4, over half a period: 2 amp) in y
        var lam = w / Math.max(Math.floor(w / 128 + 0.5), 1), bh = h / Math.max(Math.floor(h / 56 + 0.5), 1);
        var denC = Math.hypot(mx, my) + 1, rC = Math.hypot(lam / 4, bh / 2 + lam / 4) + 1;
        lo = (Math.hypot(nx, ny) - rC) / denC;
        hi = (Math.hypot(fx, fy) + rC) / denC;
    } else {   // truchet
        var tt = w / Math.max(Math.floor(w / 72 + 0.5), 1), denT = Math.hypot(mx, my) + 1, rT = tt * 0.70710678 + 1;
        lo = (Math.hypot(nx, ny) - rT) / denT;
        hi = (Math.hypot(fx, fy) + rT) / denT;
    }
    return [_clamp01(lo), _clamp01(hi)];
}

function bounds(name, w, h, ox, oy, soft, x0, y0, x1, y1) {
    if (name === "peel") {
        var tx = w / 2 - ox, ty = h / 2 - oy;
        var tl = Math.hypot(tx, ty);
        var dl = Math.hypot(1, 0.35);
        var dx = tl < 8 ? 1 / dl : tx / tl, dy = tl < 8 ? 0.35 / dl : ty / tl;
        var along = function (x, y) { return x * dx + y * dy; };
        var s0 = Math.min(along(0, 0), along(w, 0), along(0, h), along(w, h)) - 64;
        var s1 = Math.max(along(0, 0), along(w, 0), along(0, h), along(w, h)) + 40;
        var lo = Math.min(along(x0, y0), along(x1, y0), along(x0, y1), along(x1, y1));
        var hi = Math.max(along(x0, y0), along(x1, y0), along(x0, y1), along(x1, y1));
        // the shader's coverage is whole from `ahead` = max(soft / 4, 1) and nothing at ahead <= 0
        return [(lo - Math.max(soft * 0.25, 1) - s0) / (s1 - s0), (hi - s0) / (s1 - s0)];
    }
    if (name === "radial" || STYLES.indexOf(name) < 0) {
        var reach = Math.hypot(Math.max(ox, w - ox), Math.max(oy, h - oy)) + 1;
        var f0 = -(soft + 5 + 0.06 * reach), f1 = 1.06 * reach + 36 + soft;
        var nx = Math.max(x0 - ox, 0, ox - x1), ny = Math.max(y0 - oy, 0, oy - y1);
        var fx = Math.max(Math.abs(x0 - ox), Math.abs(x1 - ox)), fy = Math.max(Math.abs(y0 - oy), Math.abs(y1 - oy));
        // the front's wobble is up to 5 % of the reach either way, and its feather is soft / 2 either side
        var wob = 0.05 * reach + soft * 0.5;
        return [(Math.hypot(nx, ny) - wob - f0) / (f1 - f0), (Math.hypot(fx, fy) + wob - f0) / (f1 - f0)];
    }
    var dl2 = _delays(name, w, h, ox, oy, x0, y0, x1, y1);
    return [D * dl2[0], D * dl2[1] + (1 - D)];
}

function localFade(name, p, w, h, ox, oy, soft, x0, y0, x1, y1) {
    var ab = bounds(name, w, h, ox, oy, soft, x0, y0, x1, y1);
    var a = ab[0], b = ab[1];
    return b > a ? Math.max(0, Math.min(1, (p - a) / (b - a))) : (p >= a ? 1 : 0);
}
