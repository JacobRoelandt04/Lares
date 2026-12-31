pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "UpdateGroups.js" as Groups
import "SystemUpdateWork.js" as Work
import "../../../common/components"
import "../../../common/system"

// Favorites JSON shape ($XDG_STATE_HOME/lares/system-update/favorites.json: shell state, never the repo; it was
// $XDG_CONFIG_HOME/quickshell/system_update_favorites.json until 2026-11-23, moved from there once -- favoritesLegacyPath):
//   { "favorites": ["hyprland-git", "linux-zen", "firefox", ...] }
// Names match exactly, with the old Flatpak ID fallback below. The file, its watcher and its writes are
// FavoritesStore's (the launcher keeps its own file through the same one).

// =============================================================================
// AvailableUpdatesService.qml
//
// Live sources are discovered at each check (tools/lib/update_sources.py).
// Parallel results arrive together. A failed source keeps its last good rows.
// ListModel of `{name, oldVer, newVer, source, isAur, isFlatpak}`
// rows so a popup can render them grouped or filtered.
//
// Non-visual by design. Drop into any scene, call `refresh()`, bind `updates`
// / `totalCount` / `refreshing` / `lastRefreshAtMs`. Host modules drive the cadence:
// `pollIntervalMs` > 0 polls one interval after each check ENDS (whoever started it), and a
// check already out is joined by refresh(), never doubled.
// =============================================================================
Item {
    id: root

    // ---- Public state ----
    ListModel { id: _updates }
    property alias updates: _updates

    property int officialCount: 0
    property int nonOfficialCount: 0
    property int totalCount: 0
    // What the bar glyph's STATUS counts: every package group (the popup's own, UpdateGroups.js)
    // once, every other package once. `totalCount` stays the real number of packages -- the
    // popup, the lockscreen and the nudge say that one (one qemu update
    // is a hundred packages and no reason for level 2).
    property int statusCount: 0

    // ---- Category registry -------------------------------------------------
    // A "category" is the finest-grained bucket the UI groups by. Official
    // repos are split apart (core / extra / multilib) rather than lumped into
    // one "Official" list, because that is how pacman and yay present them and
    // it is the distinction the user actually reasons about.
    //
    // Repos not listed here (a user's custom repo, testing, a kde-unstable
    // pin, …) are still handled: they get a category of their own, keyed by
    // the repo name, ranked after the known official repos, and counted as
    // official.
    readonly property var categoryOrder: ["core", "extra", "multilib", "aur"].concat(Object.keys(Work.apps))
    readonly property var categoryMeta: {
        const meta = {
            core:     {label: "Core",     official: true},
            extra:    {label: "Extra",    official: true},
            multilib: {label: "Multilib", official: true},
            aur:      {label: "AUR",      official: false}
        };
        for (const key of Object.keys(Work.apps))
            meta[key] = {label: Work.apps[key], official: false};
        return meta;
    }

    // Live, ordered category list for the UI to bind to. Each entry is
    // `{key, label, official, count}`. Recomputed whenever the model
    // or the favourites set changes, so a view can bind straight to it without
    // walking `updates` itself.
    property var categories: []

    function _sameCategoryList(a, b) {
        if (!a || !b || a.length !== b.length) return false;
        for (let i = 0; i < a.length; i++) {
            if (a[i].key !== b[i].key) return false;
            if (a[i].count !== b[i].count) return false;
            if (a[i].label !== b[i].label) return false;
            if (a[i].official !== b[i].official) return false;
        }
        return true;
    }

    function categoryIsOfficial(key) {
        const m = root.categoryMeta[key];
        return m ? m.official : true;      // unknown repo => official
    }
    function categoryLabel(key) {
        const m = root.categoryMeta[key];
        if (m) return m.label;
        return key.charAt(0).toUpperCase() + key.slice(1);
    }
    // Sort rank: known categories in registry order, unknown official repos
    // slotted just after the known official ones, ahead of AUR/flatpak.
    function categoryRank(key) {
        const i = root.categoryOrder.indexOf(key);
        if (i >= 0) return i;
        return root.categoryOrder.indexOf("aur") - 0.5;   // unknown repo
    }
    property bool refreshing: false
    property string lastError: ""
    // The sources whose probe failed in the last check, in the order
    // they reported. A fresh array each time (a plain `_failedSources` object notifies nobody).
    property var failedSourceList: []
    property double lastRefreshAtMs: 0

    // A check began (never for one that joined a check already out)
    signal refreshStarted()
    signal refreshFinished(int count)
    signal refreshFailed(string source, string err)

    // ---- Result cache -----------------------------------------------------
    // The last successful result is persisted and reloaded at startup, so a
    // host can show the previous list the instant it opens instead of an empty
    // "Checking for updates…" panel. A user opens the popup BECAUSE the bar
    // already told them updates exist; making them wait for a fresh check to
    // see anything defeats the purpose. The refresh then runs in the
    // background and swaps the list when it lands.
    //
    // `lastRefreshAtMs` is restored with it, so the UI can honestly say how
    // old the displayed data is.
    property bool cacheEnabled: true
    property string cachePath:
        (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache"))
        + "/lares/available_updates.json"

    // ---- Mock mode ---------------------------------------------------------
    // Generates a synthetic update set instead of shelling out. Deliberately
    // fed through the SAME _appendRow / _commitStaged / _recomputeCategories
    // path the real probes use, so categorisation, ordering, favourites and
    // counts behave identically — a separate mock implementation would be free
    // to drift from the real one, which is the whole failure mode this is
    // meant to avoid.
    //
    // Sizes are chosen to exercise the list machinery: one category far larger
    // than any viewport (stagger capping, collapse-from-off-screen), a couple
    // of mid-size ones, and small ones that fit entirely on screen.
    property bool mockMode: false
    property var mockSpec: ({ core: 9, extra: 180, multilib: 14, aur: 6, flatpak: 5 })

    readonly property var _mockNames: ({
        core: ["linux", "linux-headers", "linux-lts", "systemd", "glibc", "pacman",
               "openssl", "coreutils", "iproute2", "e2fsprogs", "shadow", "tar"],
        extra: ["qt6-base", "qt6-declarative", "kf6-kio", "plasma-desktop", "mesa",
                "vulkan-icd-loader", "ffmpeg", "gstreamer", "python", "python-requests",
                "nodejs", "npm", "rust", "gcc", "llvm", "clang", "firefox", "chromium",
                "thunderbird", "libreoffice-fresh", "gimp", "inkscape", "blender",
                "krita", "vlc", "mpv", "obs-studio", "audacity", "pipewire",
                "wireplumber", "hyprland", "waybar", "kitty", "alacritty", "neovim",
                "git", "docker", "podman", "kubectl", "helm", "terraform", "ansible",
                "postgresql", "mariadb", "redis", "nginx", "sqlite", "curl", "wget",
                "openssh", "gnupg", "imagemagick", "ghostscript", "poppler", "cairo",
                "pango", "harfbuzz", "freetype2", "fontconfig", "noto-fonts"],
        multilib: ["lib32-mesa", "lib32-vulkan-intel", "lib32-glibc", "lib32-gcc-libs",
                   "lib32-alsa-lib", "lib32-libpulse", "lib32-openssl", "lib32-curl",
                   "lib32-fontconfig", "lib32-freetype2", "lib32-libx11", "lib32-zlib"],
        aur: ["visual-studio-code-bin", "zen-browser-bin", "docker-desktop",
              "postman-bin", "vesktop-bin", "antigravity-cli", "spotify",
              "google-chrome", "slack-desktop", "zoom"],
        flatpak: ["org.signal.Signal", "com.discordapp.Discord", "org.gimp.GIMP",
                  "md.obsidian.Obsidian", "com.spotify.Client", "org.blender.Blender"]
    })

    // Deterministic pseudo-version so a package looks the same across reloads.
    function _mockVersion(seed, bump) {
        const a = 1 + (seed * 7) % 9;
        const b = (seed * 13) % 20;
        const c = 1 + (seed * 3) % 5;
        return a + "." + (b + (bump ? 1 : 0)) + "." + c + "-" + (1 + seed % 3);
    }

    function _runMock() {
        root._pendingSources += 1;
        const spec = root.mockSpec;
        for (const key in spec) {
            const want = spec[key];
            const pool = root._mockNames[key] || [];
            for (let i = 0; i < want; i++) {
                // Reuse the pool cyclically, suffixing repeats so names stay
                // unique and sort sensibly.
                const base = pool.length > 0 ? pool[i % pool.length] : (key + "-pkg");
                const name = i < pool.length ? base : base + "-" + Math.floor(i / pool.length);
                _appendRow(name, root._mockVersion(i + key.length, false),
                           root._mockVersion(i + key.length, true), key);
            }
        }
        // Land asynchronously like a real probe, so the UI exercises its
        // "checking" state rather than being handed everything synchronously.
        _mockTimer.restart();
    }
    Timer {
        id: _mockTimer
        interval: 180
        repeat: false
        onTriggered: root._finishSource("mock", 0, "")
    }

    // ---- Optional polling -------------------------------------------------
    // Off by default: the popup mockup drives refresh() itself. The bar module
    // sets this (≈15 min) and additionally calls refresh() when the popup
    // opens. Kept here rather than in the host so every consumer gets the same
    // cadence semantics for free.
    //
    // THE NEXT POLL IS ONE INTERVAL AFTER THE LAST CHECK ENDED, WHOEVER STARTED IT.
    // A timer running free has its own phase: a popup that opened a check at minute 14 would see
    // the poll's own check a minute later, and the skeleton twice. So every check that ends -- the
    // poll's, a popup's, a run's, the notifier's -- re-arms the one single-shot, and none runs
    // while a check is out (refresh() joins one in flight).
    property int pollIntervalMs: 0
    // system_update.jsonc check: a source that is off is never asked and lists nothing.
    property bool officialEnabled: true
    property bool aurEnabled: true
    property bool flatpakEnabled: true
    property bool snapEnabled: true
    property bool npmEnabled: false
    property bool archAllowed: true
    property var sources: []
    readonly property bool archReady: root.mockMode ? root.archAllowed
        : root.archAllowed && (root.sources.includes("official") || root.sources.includes("aur"))
    readonly property bool hasSource: root.mockMode ? root.archAllowed : root.sources.length > 0
    // Checked work only. Mock rows, failed checks and the cache cannot authorise an app update.
    readonly property var pendingApps: root.mockMode || !root.checkedSettings ? [] : Object.keys(Work.apps).filter(k =>
        root.sources.includes(k) && !root.failedSourceList.includes(k)
        && !root.failedSourceList.includes("updates") && root.categories.some(c => c.key === k))
    readonly property string sourceTool: RepoRoot.dir + "/tools/lib/update_sources.py"
    readonly property string request: JSON.stringify({official: root.officialEnabled, aur: root.aurEnabled,
        flatpak: root.flatpakEnabled, snap: root.snapEnabled, npm: root.npmEnabled, arch: root.archAllowed})
    // A changed setting or machine file while a check runs invalidates its answer.
    property string _checking: ""
    readonly property bool checkedSettings: !root.refreshing && root._checking === root.request
    ProcLane { id: lane; timeoutMs: 135000 }
    // list.groupMin: this many packages of one category with a common prefix are one group (the icon's count counts it once); 0 = none.
    property int groupMin: 3
    // The shortest poll. A probe lowers it; a host never needs to.
    property int pollFloorMs: 60000
    function _armPoll() {
        if (root.pollIntervalMs > 0 && !root.refreshing)
            _pollTimer.restart();
        else
            _pollTimer.stop();
    }
    onRefreshingChanged: root._armPoll()
    onPollIntervalMsChanged: root._armPoll()
    Component.onCompleted: root._armPoll()
    Timer {
        id: _pollTimer
        interval: Math.max(root.pollFloorMs, root.pollIntervalMs)
        repeat: false
        onTriggered: root.refresh()
    }

    FileView {
        id: _cacheFile
        path: root.cachePath
        preload: true
        printErrors: false
        onLoaded: root._loadCache(text())
    }

    function _loadCache(txt) {
        if (!root.cacheEnabled || root.mockMode) return;
        // Never let a restore clobber live data.
        if (root.refreshing || _updates.count > 0) return;
        if (!txt || txt.length === 0) return;
        try {
            const obj = JSON.parse(txt);
            if (obj.request !== root.request || !Array.isArray(obj.rows)) return;
            for (const r of obj.rows) {
                if (!r || !r.name) continue;
                _appendRow(r.name, r.oldVer || "", r.newVer || "",
                           r.category || "unknown");
            }
            root.lastRefreshAtMs = obj.savedAtMs || 0;
            // The cache stores the order that was correct WHEN IT WAS SAVED.
            // Favourites can have changed since (they live in their own file,
            // and the two FileViews load in an unspecified order), so re-sort
            // against the favourites currently in effect. The favourites
            // loading later is the opposite order: the store's favoriteChanged
            // fires for every key it brings, and each one is placed.
            root._reorder();
            root._recomputeCategories();
        } catch (e) {
            // Corrupt cache is not worth surfacing — the refresh will replace
            // it either way.
        }
    }

    function _writeCache() {
        // Mock data must never reach the cache: it would be restored on the
        // next real start and look like genuine pending updates.
        if (root.mockMode) return;
        if (!root.cacheEnabled || _cacheProc.running) return;
        const rows = [];
        for (let i = 0; i < _updates.count; i++) {
            const r = _updates.get(i);
            rows.push({name: r.name, oldVer: r.oldVer, newVer: r.newVer,
                       category: r.category || r.source});
        }
        const json = JSON.stringify({request: root.request, savedAtMs: Date.now(), rows: rows}) + "\n";
        _cacheProc.stdinEnabled = true;
        _cacheProc.command = ["sh", "-c",
            "mkdir -p \"$(dirname \"$1\")\" && cat > \"$1.tmp\" && mv -f \"$1.tmp\" \"$1\"",
            "sh", root.cachePath];
        _cacheProc.running = true;
        _cacheProc.write(json);
        _cacheProc.stdinEnabled = false;
    }
    Process { id: _cacheProc; running: false; stdinEnabled: true }

    // ---- Favorites ----
    property string favoritesPath: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state"))
        + "/lares/system-update/favorites.json"
    property string favoritesLegacyPath: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config"))
        + "/quickshell/system_update_favorites.json"
    readonly property alias favorites: _fav.favorites   // string list of package names

    // Every change of a key -- a toggle here, or the file loaded or edited
    // elsewhere -- places that one row. A load that lands after the rows
    // (the two files load in an unspecified order) is a change of every key
    // it brings, so the rows built before it are marked and moved too.
    FavoritesStore {
        id: _fav
        path: root.favoritesPath
        legacyPath: root.favoritesLegacyPath
        onFavoriteChanged: key => {
            root._markAndReposition(key, root.isFavorite(key));
            for (const name of root._flatpakCopies(key))
                root._markAndReposition(name, root.isFavorite(name));
        }
    }

    // Older stars were just an ID. Honour one for all its installations
    // until the user unpins a copy, then keep the other listed copies pinned.
    function _flatpakId(name) {
        return name.startsWith("app/") || name.startsWith("runtime/") ? name.split("/")[1] : "";
    }
    function _flatpakCopies(id) {
        const names = [];
        if (!id.includes(".") || id.includes("/")) return names;
        for (let i = 0; i < _updates.count; i++) {
            const r = _updates.get(i);
            if (r.isFlatpak && root._flatpakId(r.name) === id) names.push(r.name);
        }
        return names;
    }
    function isFavorite(name) {
        const id = root._flatpakId(name);
        return _fav.isFavorite(name) || (id !== "" && _fav.isFavorite(id));
    }
    function addFavorite(name) { _fav.add(name); }
    function removeFavorite(name) {
        const id = root._flatpakId(name);
        if (id && _fav.isFavorite(id)) {
            for (const other of root._flatpakCopies(id))
                if (other !== name) _fav.add(other);
            _fav.remove(id);
        }
        _fav.remove(name);
    }
    function toggleFavorite(name) {
        if (root.isFavorite(name)) root.removeFavorite(name);
        else root.addFavorite(name);
    }

    // Incremental update: flip isFavorite on the row, recompute its sorted
    // position, and move() the row there. Avoids the clear+append churn of
    // full _reorder so toggle is instant even with 200+ packages on screen.
    function _markAndReposition(name, isFav) {
        let srcIdx = -1;
        for (let i = 0; i < _updates.count; i++) {
            if (_updates.get(i).name === name) { srcIdx = i; break; }
        }
        if (srcIdx < 0 || _updates.get(srcIdx).isFavorite === isFav) return;
        _updates.setProperty(srcIdx, "isFavorite", isFav);
        const dest = _sortedDestFor(srcIdx);
        if (dest !== srcIdx) _updates.move(srcIdx, dest, 1);
        root._recomputeCategories();
    }

    // Compute where `_updates.get(srcIdx)` should sit under the
    // source → favorite → alphabetical order, ignoring its current slot.
    function _sortedDestFor(srcIdx) {
        const target = _updates.get(srcIdx);
        // Walk the others in their current order and count how many would
        // sort before `target`. That count IS the destination index.
        let dest = 0;
        for (let i = 0; i < _updates.count; i++) {
            if (i === srcIdx) continue;
            if (root._rowLess(_updates.get(i), target) >= 0) break;
            dest++;
        }
        return dest;
    }

    onMockModeChanged: {
        // A late answer from the previous mode must not replace the new list.
        lane.cancel();
        _mockTimer.stop();
        root.refreshing = false;
        root._checking = "";
        root.sources = [];
        _updates.clear();
        root.refresh();
    }


    // ---- Public API ----
    function refresh() {
        if (root.refreshing) return;
        root.refreshing = true;
        root.refreshStarted();
        root.lastError = "";
        // NOTE: the model is deliberately NOT cleared here. Whatever is on
        // screen (cached or from the previous check) stays until the new
        // results are ready, so opening the popup never shows an empty list
        // while a check runs. _commitStaged swaps the contents atomically.
        root._pendingRows = [];
        root._staging = true;
        root._pendingSources = 0;
        root._failedSources = ({});
        root.failedSourceList = [];
        if (root.mockMode) {
            root._runMock();
            return;
        }
        root._checking = root.request;
        root._ask(["discover", root.archAllowed ? "arch" : "other", root.request], sources => {
            root.sources = sources;
            if (sources.length === 0) {
                root._pendingSources = 1;
                root._finishSource("", 0, "");
                return;
            }
            root._ask(["check"].concat(sources), results => {
                root._pendingSources = results.length;
                for (const result of results) {
                    for (const row of result.rows)
                        root._appendRow(row[1], row[2], row[3], row[0]);
                    root._finishSource(result.source, result.rows.length, result.error || "");
                }
            });
        });
    }

    property int _pendingSources: 0
    property var _failedSources: ({})

    function _ask(args, receive) {
        lane.run(["python3", "-B", root.sourceTool].concat(args), result => {
            if (root._checking !== root.request) {
                root.refreshing = false;
                root.refresh();
                return;
            }
            let answer = null;
            if (result.code === 0) {
                try { answer = JSON.parse(result.out); } catch (e) {}
            }
            if (Array.isArray(answer)) {
                receive(answer);
                return;
            }
            root._pendingSources = 1;
            root._finishSource("updates", 0, result.err || "The update check did not finish");
        });
    }

    // Single construction point for a model row, so every ingest path agrees
    // on the schema. `category` is the fine-grained bucket key (core / extra /
    // multilib / aur / flatpak / <custom repo>); `source` is a coarse alias for existing bindings.
    // During a refresh rows are STAGED rather than appended, so the list on
    // screen keeps showing the previous (or cached) results until the whole
    // check has finished. Sources land at different times; appending live
    // would show a partial list that grows in visible jumps.
    property var _pendingRows: []
    property bool _staging: false

    function _appendRow(name, oldVer, newVer, category) {
        const row = {
            name: name, oldVer: oldVer, newVer: newVer,
            category: category,
            source: category,
            official: root.categoryIsOfficial(category),
            isAur: category === "aur",
            isFlatpak: category === "flatpak",
            isFavorite: root.isFavorite(name)
        };
        if (root._staging) root._pendingRows.push(row);
        else               _updates.append(row);
    }

    // Category first (registry order), then favourites to the top of their own
    // group, then alphabetical. Favourites are pinned WITHIN their category
    // rather than hoisted into a global favourites block, so a package never
    // leaves its colour group when it is starred.
    function _rowLess(a, b) {
        const ca = root.categoryRank(a.category), cb = root.categoryRank(b.category);
        if (ca !== cb) return ca - cb;
        if (a.category !== b.category) return a.category.localeCompare(b.category);
        if (a.isFavorite !== b.isFavorite) return a.isFavorite ? -1 : 1;
        return a.name.localeCompare(b.name);
    }

    // Swap staged results in as one atomic replacement.
    function _commitStaged() {
        const all = root._pendingRows;
        // Favourites may have loaded or changed since a row was staged.
        for (const row of all) row.isFavorite = root.isFavorite(row.name);

        // A source that FAILED contributes nothing to the staged rows, and
        // swapping that in would delete everything it had reported last time.
        // Its previous rows are carried over instead, so a broken probe leaves
        // the list as it was rather than quietly emptying a whole category.
        let carried = 0;
        for (let i = 0; i < _updates.count; i++) {
            const r = _updates.get(i);
            if (!root._failedSources[r.official ? "official" : r.source] && !root._failedSources.updates) continue;
            all.push({
                name: r.name, oldVer: r.oldVer, newVer: r.newVer,
                category: r.category || r.source, source: r.source,
                official: r.official, isAur: r.isAur, isFlatpak: r.isFlatpak,
                isFavorite: root.isFavorite(r.name)
            });
            carried += 1;
        }
        if (carried > 0)
            console.info("AvailableUpdatesService: carried " + carried
                + " row(s) from failed source(s); list left as it was");

        all.sort(root._rowLess);
        _updates.clear();
        for (const r of all) _updates.append(r);
        root._pendingRows = [];
        root._staging = false;
    }

    // Rebuild `categories` (and the headline counters) from the model.
    // Called after every refresh and after any favourite toggle.
    function _recomputeCategories() {
        const seen = {};
        const names = {};
        for (let i = 0; i < _updates.count; i++) {
            const r = _updates.get(i);
            const k = r.category || r.source || "unknown";
            if (!seen[k]) seen[k] = {key: k, count: 0};
            seen[k].count += 1;
            if (!names[k]) names[k] = [];
            names[k].push({ name: r.name });
        }
        const list = [];
        for (const k in seen) {
            list.push({
                key: k,
                label: root.categoryLabel(k),
                official: root.categoryIsOfficial(k),
                count: seen[k].count
            });
        }
        list.sort((a, b) => {
            const ra = root.categoryRank(a.key), rb = root.categoryRank(b.key);
            if (ra !== rb) return ra - rb;
            return a.key.localeCompare(b.key);
        });

        // Only publish when the STRUCTURE actually changed.
        //
        // `categories` is a plain array, so any reassignment makes the Repeater
        // bound to it tear down and rebuild every category delegate. Favourite
        // toggles do not change which categories exist or how many packages
        // they hold — only which rows are starred. Reassigning anyway would make every
        // star press destroy and recreate all the sections, wiping their row models
        // mid-animation: collapsing a list straight after favouriting something would
        // snap instantly, and the flight's destination row could vanish from
        // under it. Comparing first makes a favourite toggle a no-op here.
        if (!root._sameCategoryList(root.categories, list))
            root.categories = list;

        let off = 0, nonOff = 0;
        for (const c of list) {
            if (c.official) off += c.count; else nonOff += c.count;
        }
        root.officialCount    = off;
        root.nonOfficialCount = nonOff;
        root.totalCount       = off + nonOff;
        // A group never spans two categories in the popup, so the status is the sum of each one's.
        let status = 0;
        for (const k in names)
            status += Groups.statusCount(names[k], root.groupMin > 0 ? root.groupMin : Infinity);
        root.statusCount = status;
    }

    // A cached list can have been saved with different favourites.
    function _reorder() {
        if (_updates.count === 0) return;
        const all = [];
        for (let i = 0; i < _updates.count; i++) {
            const r = _updates.get(i);
            all.push({
                name: r.name, oldVer: r.oldVer, newVer: r.newVer,
                category: r.category || r.source, source: r.source,
                official: r.official, isAur: r.isAur, isFlatpak: r.isFlatpak,
                isFavorite: root.isFavorite(r.name)
            });
        }
        all.sort(root._rowLess);
        _updates.clear();
        for (const r of all) _updates.append(r);
    }

    function _finishSource(source, count, errText) {
        // Per-source counts are not authoritative — one source
        // ("official") fans out into several categories — so the
        // headline numbers are recomputed from the model once every source
        // has reported in.
        if (errText && errText.length > 0) {
            root._failedSources[source] = true;
            // The first line that SAYS something. yay's stderr opens with
            // " -> 1 error occurred:" and puts the reason on the line after,
            // so taking line one would give the card a counter with no error on it.
            const lines = errText.split("\n").map(l => l.trim()).filter(l => l.length > 0);
            const said = lines.filter(l => !/^->\s*\d+\s+errors?\s+occur+ed:?$/i.test(l));
            root.lastError = source + ": " + ((said.length > 0 ? said : lines)[0] || "failed");
            root.failedSourceList = root.failedSourceList.concat([source]);
            console.info("AvailableUpdates: " + source + " check failed: " + lines.slice(0, 4).join(" | "));
            root.refreshFailed(source, errText);
        }
        root._pendingSources -= 1;
        if (root._pendingSources <= 0) {
            root._commitStaged();
            root._recomputeCategories();
            root.refreshing = false;
            root.lastRefreshAtMs = Date.now();
            // Never cache a run in which any probe failed: the cache is what
            // the next launch trusts, and persisting a hole in it would make
            // a transient yay failure look permanent.
            let anyFailed = false;
            for (const k in root._failedSources) { anyFailed = true; break; }
            if (!anyFailed) root._writeCache();
            root.refreshFinished(root.totalCount);
        }
    }

}
