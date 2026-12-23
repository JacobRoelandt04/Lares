import QtQuick
import Quickshell
import Quickshell.Io
import "modules/shell"

// tools/dev/qml/config_files_probe.qml -- ShellConfig's three files (2026-12): config/lares.jsonc, its former name config/shell.jsonc, and
// config/theme.jsonc. Run by tools/dev/config_files_probe.sh, which makes CF_ROOT/start/config/ (a shell.jsonc only) and an empty
// CF_ROOT/hot/config/. Prints CF lines and "CF RESULT PASS|FAIL".
//   start  a ShellConfig born over a shell.jsonc alone reads it in its FIRST turn (the screen's window is built before the load lands)
//   hot    step by step, files written while it runs: the former name is read; theme.jsonc wins over the main file's "theme" (all of it);
//          lares.jsonc wins over shell.jsonc; a theme.jsonc that goes gives the main file's "theme" back; a theme.jsonc that does not parse
//          keeps the previous settings; write() keeps a "theme" that is theme.jsonc's out of lares.jsonc
Scope {
    id: root
    property string base: Quickshell.env("CF_ROOT")
    property int fails: 0
    property int checks: 0
    property int step: 0
    property real stepAt: 0
    property var firstTurn: null

    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("CF " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }
    function put(name: string, text: string): void {
        writer.path = "";
        writer.command = ["sh", "-c", text === "" ? "rm -f \"$1\"" : "printf '%s' \"$2\" > \"$1.tmp\" && mv \"$1.tmp\" \"$1\"", "put",
                          root.base + "/hot/config/" + name, text];
        writer.running = true;
    }
    function state(c: var): string {
        return JSON.stringify({ file: c.fileName, font: c.raw.font, curtain: c.curtain, style: c.curtainStyle, where: c.themeWhere,
                                checkedStyle: c.checked.theme.curtainStyle });
    }

    Process { id: writer; property string path: "" }
    FileView { id: larsRead; path: root.base + "/hot/config/lares.jsonc"; printErrors: false; blockAllReads: true }

    ShellConfig {
        id: started
        live: true
        configPath: root.base + "/start/config/lares.jsonc"
        Component.onCompleted: root.firstTurn = { file: started.fileName, font: started.checked.font,
                                                   style: started.checked.theme.curtainStyle, modules: JSON.stringify(started._startModules.off) }
    }
    ShellConfig {
        id: cfg
        live: true
        configPath: root.base + "/hot/config/lares.jsonc"
    }

    // each step: [what to write, a predicate on cfg, its name]; a step waits up to 5 s for its predicate
    readonly property var steps: [
        [() => root.put("shell.jsonc", '// mine\n{ "font": "A", "theme": { "curtain": true, "curtainStyle": "peel" } }\n'),
         () => cfg.fileName === "shell.jsonc" && cfg.raw.font === "A" && cfg.curtain && cfg.curtainStyle === "peel" && cfg.themeWhere === "shell.jsonc: theme.",
         "the former name alone is read, its theme with it"],
        [() => root.put("theme.jsonc", '// the theme\n{ "curtain": false }\n'),
         () => !cfg.curtain && cfg.curtainStyle === "cycle" && cfg.checked.theme.curtainStyle === "cycle" && cfg.themeWhere === "theme.jsonc: "
               && JSON.stringify(cfg.raw.theme) === '{"curtain":false}' && cfg.raw.font === "A",
         "theme.jsonc wins over the main file's theme, all of it"],
        [() => root.put("lares.jsonc", '{ "font": "B" }\n'),
         () => cfg.fileName === "lares.jsonc" && cfg.raw.font === "B" && !cfg.curtain,
         "lares.jsonc wins over shell.jsonc"],
        [() => root.put("theme.jsonc", '{ "curtain": '),
         () => true,
         "(a theme.jsonc that does not parse)"],
        [() => {},
         () => !cfg.curtain && cfg.themeWhere === "theme.jsonc: " && cfg.raw.font === "B",
         "a theme.jsonc that does not parse keeps the previous settings"],
        [() => root.put("theme.jsonc", ""),
         () => cfg.themeWhere === "lares.jsonc: theme." && cfg.curtain && cfg.raw.theme === undefined,
         "a theme.jsonc that goes: the main file's theme (none here: the defaults, curtain on)"],
        [() => root.put("lares.jsonc", '{ "font": "B", "theme": { "curtain": false } }\n'),
         () => !cfg.curtain && cfg.raw.font === "B",
         "then lares.jsonc's own theme is read"],
        [() => root.put("theme.jsonc", '{ "curtainStyle": "louvres" }\n'),
         () => cfg.curtain && cfg.checked.theme.curtainStyle === "louvres",
         "a theme.jsonc beside a lares.jsonc that has a theme: theme.jsonc's"],
        [() => cfg.write({ font: "C", theme: { curtain: true } }),
         () => {
             if (cfg.raw.font !== "C")
                 return false;
             larsRead.reload();
             return larsRead.text().indexOf("curtain") < 0 && larsRead.text().indexOf('"C"') >= 0;
         },
         "write() keeps a theme that is theme.jsonc's out of lares.jsonc"]
    ]

    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            if (root.step === 0 && root.stepAt === 0) {
                root.check("start: a shell.jsonc alone is read in the first turn (file, font, theme)", root.firstTurn !== null
                           && root.firstTurn.file === "shell.jsonc" && root.firstTurn.font === "S" && root.firstTurn.style === "louvres"
                           && root.firstTurn.modules === '{"wiki":true}', JSON.stringify(root.firstTurn));
                root.steps[0][0]();
                root.stepAt = Date.now();
                return;
            }
            if (writer.running)
                return;
            const s = root.steps[root.step];
            const ok = s[1]();
            if (!ok && Date.now() - root.stepAt < 5000)
                return;
            if (s[2].charAt(0) !== "(")
                root.check(s[2], ok, root.state(cfg));
            root.step++;
            if (root.step >= root.steps.length) {
                running = false;
                console.log("CF RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + ")");
                quitTimer.start();
                return;
            }
            root.steps[root.step][0]();
            root.stepAt = Date.now();
        }
    }
    Timer { id: quitTimer; interval: 0; onTriggered: Qt.quit() }
}
