.pragma library
.import "HelperProto.js" as Proto
.import "CardwireParse.js" as CW

// =============================================================================
// PowerProfiles.js -- the words of power-profiles-daemon, the system's own keeper of the power profiles (GNOME and KDE switch through it too).
// tuned-ppd (Fedora) and tlp-pd answer under the same name. Pure functions, no Qt; PowerProfilesClient does the talking.
//
//   readArgv(bus) / setArgv(bus, word) / monitorArgv(bus)      `bus`: "system", or "session" for a probe's PRIVATE bus
//   parse(res)          what the read printed (a ProcLane result) -> { ok: true, status } | { ok: false, why }
//                       `status` is a HelperProto status with nothing in it but the profile, so whoever reads the helper's reads this one:
//                       Lares's names for the profiles, the daemon's word for each in `profileWords`
//   monitorSays(line)   "changed" | "lost" | ""
//
// Where a machine has nothing to set, the daemon still offers two profiles that do nothing, by a driver it calls `placeholder`: no profiles then.
// =============================================================================

var NAME = "org.freedesktop.UPower.PowerProfiles";
var PATH = "/org/freedesktop/UPower/PowerProfiles";

function _busctl(bus) {
    return ["busctl", bus === "session" ? "--user" : "--system", "--json=short"];
}

function readArgv(bus) {
    return _busctl(bus).concat(["call", NAME, PATH, "org.freedesktop.DBus.Properties", "GetAll", "s", NAME]);
}

function setArgv(bus, word) {
    return _busctl(bus).concat(["set-property", NAME, PATH, NAME, "ActiveProfile", "s", word]);
}

function monitorArgv(bus) {
    return ["setpriv", "--pdeathsig", "TERM", "--", "gdbus", "monitor", bus === "session" ? "--session" : "--system", "--dest", NAME];
}

function errorOf(res) {
    if (res.timedOut)
        return "power-profiles-daemon did not answer";
    if (/not provided by any|ServiceUnknown|not activatable/.test(res.err))
        return "power-profiles-daemon is not installed";
    return "power-profiles-daemon: " + CW.errorText(res.err, res.code);
}

function _real(profile) {
    return ["CpuDriver", "PlatformDriver", "Driver"].some(function (k) {
        return profile[k] && profile[k].data !== "placeholder" && profile[k].data !== "multiple";
    });
}

function parse(res) {
    if (res.timedOut || res.code !== 0)
        return { ok: false, why: errorOf(res) };
    var r = CW.parseReply(res.out);
    var said = r.ok && Array.isArray(r.data) ? r.data[0] : null;
    if (!said || !said.ActiveProfile || !said.Profiles || !Array.isArray(said.Profiles.data))
        return { ok: false, why: "power-profiles-daemon's answer is not understood" };
    var profiles = said.Profiles.data.filter(function (p) { return p && p.Profile; });
    if (!profiles.some(_real))
        return { ok: false, why: "power-profiles-daemon finds nothing to set here" };
    return { ok: true, status: Proto.normaliseStatus({
        features: { profile: true },
        values: { profile: String(said.ActiveProfile.data) },
        lists: { profiles: profiles.map(function (p) { return p.Profile.data; }) }
    }) };
}

// gdbus prints "The name ... is owned by :1.7", "... does not have an owner", and one line per signal, which starts with the object's path.
function monitorSays(line) {
    if (/ does not have an owner$/.test(line))
        return "lost";
    return / is owned by /.test(line) || line.indexOf(PATH + ":") === 0 ? "changed" : "";
}
