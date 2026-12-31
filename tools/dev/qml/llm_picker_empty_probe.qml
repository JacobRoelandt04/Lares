pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import Quickshell

import "modules/common/theme"
import "modules/bar/llm"
import "modules/bar/llm/components"

// =============================================================================
// llm_picker_empty_probe.qml -- the model picker's empty list SAYS why (commits 0110d6c9, 2cb3bb6f). The REAL LlmModelPicker in a window, no
// service, no ollama; the empty-list Text is read from its properties:
//   busy                        -> "Loading models…"
//   offline (backend said so)   -> "Ollama is not running"
//   online with none            -> "No models installed"
//   with a model                -> none of the three words is drawn (no empty line at all)
// And the flag an open list sets on the service (`vramLive`): a second, shut copy that comes and goes (the prewarm's) leaves it, an open one
// that goes takes it along.
// And what a row's tip says: the real services on the canned run (no network) answer once; the speed file remembers it, and the tip
// holds that figure, the server's facts, and nothing written by hand.
// Run by tools/dev/llm_picker_empty_probe.sh; bare it quits at once (no LPE_RUN). One `LPE ok|FAIL <id>: what` line per check, then `LPE DONE PASS|FAIL`.
// =============================================================================
ShellRoot {
    id: probe
    settings.watchFiles: false
    readonly property bool run: Quickshell.env("LPE_RUN") === "1"
    property int checks: 0
    property int fails: 0
    function check(id: string, ok: bool, what: string): void {
        probe.checks++;
        if (!ok)
            probe.fails++;
        console.log("LPE " + (ok ? "ok  " : "FAIL ") + id + ": " + what);
    }
    Timer { interval: 0; running: !probe.run; onTriggered: Qt.quit() }

    Window {
        id: win
        visible: probe.run
        width: 520
        height: 420
        color: Theme.surface
        LlmModelPicker {
            id: picker
            x: 20
            y: 20
            width: 360
            open: true
            models: []
            busy: false
            offline: false
        }
    }

    QtObject { id: standIn; property bool vramLive: false }
    Component { id: pickerCopy; LlmModelPicker { width: 360; service: standIn } }
    // a canned answer long enough to time, from a model that sits for 28 % on the card
    LlmServices { id: chat }
    readonly property var speeds: chat.store.speeds
    function tipOf(id: string): string {
        const m = chat.backend.models.find(x => x.id === id);
        return picker.tipLinesOf(m).map(l => l.text).join(" | ");
    }
    property var held: null
    property var shut: null

    readonly property var words: ["Loading models…", "Ollama is not running", "No models installed"]
    // the visible empty-list Texts of the picker: any Text item showing one of the three words (case as shipped)
    // qmllint disable missing-property
    function emptyWords(item: Item, out: var): var {
        if (!item)
            return out;
        if (item.text !== undefined && probe.words.indexOf(String(item.text)) >= 0 && item.visible && item.height > 0)
            out.push(String(item.text));
        for (let i = 0; i < item.children.length; i++)
            probe.emptyWords(item.children[i], out);
        return out;
    }
    // qmllint enable missing-property
    function said(): string { return probe.emptyWords(picker, []).join("|"); }

    property var steps: []
    property int stepAt: 0
    Timer {
        id: driver
        interval: 30
        repeat: true
        onTriggered: {
            if (probe.stepAt >= probe.steps.length) {
                driver.stop();
                console.log("LPE DONE " + (probe.fails === 0 && probe.checks > 0 ? "PASS" : "FAIL") + " (" + (probe.checks - probe.fails) + "/" + probe.checks + ")");
                Qt.quit();
                return;
            }
            try {
                probe.steps[probe.stepAt]();
            } catch (e) {
                probe.check("step" + probe.stepAt, false, "threw: " + e);
            }
            probe.stepAt++;
        }
    }
    Component.onCompleted: Qt.callLater(() => {
        if (!probe.run) {
            Qt.quit();
            return;
        }
        probe.steps = [
            // two quiet turns first: the picker is laid out
            () => {},
            () => {},
            () => probe.check("none.online", probe.said() === "No models installed", "online with no models says 'No models installed' (read: '" + probe.said() + "')"),
            () => { picker.offline = true; },
            () => probe.check("offline", probe.said() === "Ollama is not running", "offline says 'Ollama is not running' (read: '" + probe.said() + "')"),
            () => { picker.busy = true; },
            () => probe.check("busy", probe.said() === "Loading models…", "busy says 'Loading models…', before offline (read: '" + probe.said() + "')"),
            () => { picker.busy = false; picker.offline = false; picker.models = [{ id: "stub:1b", family: "stub", sizeBytes: 1e9, quant: "Q4", paramSize: "1B", ctx: 4096, caps: { vision: false, tools: false, thinking: false, audio: false }, loaded: false, sizeVram: 0 }]; },
            () => {},
            () => probe.check("healthy", probe.said() === "", "a healthy list draws none of the empty words (read: '" + probe.said() + "')"),
            () => { picker.offline = true; },
            () => probe.check("healthy.offline", probe.said() === "", "offline with a model listed still draws no empty word (read: '" + probe.said() + "')"),
            () => { probe.held = pickerCopy.createObject(win.contentItem); probe.held.open = true; probe.shut = pickerCopy.createObject(win.contentItem); },
            () => { probe.check("live.open", standIn.vramLive, "an open list asks for the live figures"); probe.shut.destroy(); },
            () => {},
            () => { probe.check("live.copy", standIn.vramLive, "a shut copy that goes leaves them on"); probe.held.destroy(); },
            () => {},
            () => probe.check("live.gone", !standIn.vramLive, "an open list that goes takes them along"),
            () => { picker.service = chat.service; },
            () => probe.check("tip.fresh", probe.tipOf("mock:large").startsWith("Not measured here yet"), "no answer yet: '" + probe.tipOf("mock:large") + "'"),
            () => probe.speeds.noteAnswer("mock:large", "mock-large-0001", { evalTokens: 200, tokensPerSecond: 43.24, loadMs: 8337 }, -1),
            () => probe.check("tip.speed", probe.tipOf("mock:large").startsWith("43 tokens a second here, loads in 8 s"), "the figure without a place: '" + probe.tipOf("mock:large") + "'"),
            () => { chat.service._placing = "mock:large"; chat.backend.loaded = { "mock:large": { sizeVram: 28, size: 100, ctx: 4096, expiresAt: "" } }; },
            () => probe.check("tip.place", probe.tipOf("mock:large").indexOf("28 % on the card") > 0 && probe.tipOf("mock:large").indexOf("4 of its 64 experts") > 0, "the place lands with the next read: '" + probe.tipOf("mock:large") + "'"),
            () => probe.speeds.noteAnswer("mock:large", "mock-large-0001", { evalTokens: 5, tokensPerSecond: 900, loadMs: 0 }, 1),
            () => probe.check("tip.short", probe.speeds.recordOf("mock:large", "mock-large-0001").tps === 43.2, "an answer of five tokens times nothing"),
            () => probe.check("tip.digest", probe.speeds.recordOf("mock:large", "another") === null, "a model pulled again starts without figures"),
            () => { chat.service.incognito = true; chat.service.model = "mock:medium"; chat.service.ask("hello", []); },
            () => { if (chat.service.generating) probe.stepAt--; },
            () => { probe.check("tip.private", probe.speeds.byModel["mock:medium"] === undefined, "a private conversation leaves no figure"); chat.service.setIncognito(false); chat.service.newChat(); },
            () => chat.service.ask("hello", []),
            () => { if (chat.service.generating) probe.stepAt--; },
            () => probe.check("tip.answer", /^\d+(\.\d)? tokens a second here/.test(probe.tipOf("mock:medium")), "an answer writes its figure: '" + probe.tipOf("mock:medium") + "' " + JSON.stringify(chat.service._lastStats))
        ];
        driver.start();
    })
}
