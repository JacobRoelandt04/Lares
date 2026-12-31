pragma ComponentBehavior: Bound

import QtQuick

import "../common/popup"
import "../common/locale"
import "../bar/workspaces"
import "data/timers.js" as T

// =============================================================================
// ClockBarOwner.qml -- the clock module's owner (docs/contracts/popup_owner.md). The clock's own button sits in Workspaces' clock split.
// The timers, the calendar's feeds, the wiki and the screentime are the shell's services, handed in (a null one is a feature that is
// absent); here is what is this screen's own:
//
//   - the popup's last tab, which the content hands back on every change and gets again on every open (for the session). The CLICK first
//     turns it into the tab to open on (docs/clock.md "Default tab"): the calendar, unless a timer is in progress and the Timers tab is
//     the one it was last left on, and the Timers tab ONCE after a timer finished that nobody has looked at (`finishedUnseen`);
//   - the link to the Workspaces groove: the fills the timers put in it, and the dust when one finishes;
//   - the ways in for a request (a notification's click, routed by the host): `openTimers(kind)`, `openScreentime()`, and `openWiki(tab)`:
//     the wiki has no bar button, its home is this popup's Calendar tab and its full card is the popup's secondary.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "clock"
    ready: true
    popup.prebuild: true
    sharedFlags: ({ popupOpen: owner.popupMine, timersAttended: owner.popupMine && owner.currentTab === "timers" })

    // ---- what it is handed -------------------------------------------------
    property var timers: null                 // TimerService
    property var calendarData: null           // CalendarService
    property var wiki: null                   // WikiService
    property var screentime: null             // ScreentimeService: null = no third tab
    property var workspaces: null             // the Workspaces module the timers fill
    readonly property int weekStart: owner.calendarData && owner.calendarData.config && owner.calendarData.config.weekStart !== undefined
                                     ? owner.calendarData.config.weekStart : Notation.firstDay

    // ---- what it holds ------------------------------------------------------
    property string currentTab: "calendar"
    // The tab a click opens on (clock.jsonc `open`, timers.js openTab): "auto" | "calendar" | "timers" | "last".
    property string openMode: "auto"
    // The face the screentime card showed last (0 bars | 1 hours | 2 span).
    property int screentimeFace: 0
    // Where the wiki's card opens (ClockPopupContent's header) and its face.
    property string wikiSide: "end"
    property string wikiAnchor: "start"
    property string wikiFontFamily: "Inter"
    property bool wikiTearoff: true
    // The tab the next popup opens the card on (a request), taken once by the content that is built.
    property string pendingWiki: ""

    // A timer finished and the Timers tab has not been shown since: the next open lands on it, once. Told by the service's `finished`
    // (not when the popup is already open on the Timers tab: it shows the finish itself), forgotten when the click that opens the tab
    // takes it, and when nothing rings any more (the timer was stopped, or its notification dismissed: nothing is left to look at).
    property bool finishedUnseen: false
    // ... and which timer it was (the latest, when several finished): the view of the Timers card the next open lands on.
    property string finishedKind: ""
    Connections {
        target: owner.timers
        ignoreUnknownSignals: true
        function onFinished(kind, info) {
            if (!(owner.popupMine && owner.currentTab === "timers")) {
                owner.finishedUnseen = true;
                owner.finishedKind = kind;
            }
        }
        function onRingingChanged() {
            if (owner.timers && Object.keys(owner.timers.ringing).length === 0) {
                owner.finishedUnseen = false;
                owner.finishedKind = "";
            }
        }
    }
    // WHICH VIEW OF THE TIMERS CARD to show (T.openView): decided at the bar's click, handed to the card as a REQUEST -- a new object
    // every click, so that asking for the same view twice is two requests, and one the card takes when it exists (a card is built when
    // first shown, a kept one has been put back on its first view). The popup's content never decides it: it is the owner's rule, as
    // the tab is.
    property var viewRequest: null
    property int _viewSerial: 0

    // ---- the groove -----------------------------------------------------------
    Binding {
        target: owner.workspaces
        when: !!owner.workspaces && !!owner.timers
        property: "fills"
        value: owner.timers ? owner.timers.barFills : []
        restoreMode: Binding.RestoreBindingOrValue
    }
    Binding {
        target: owner.workspaces
        when: !!owner.workspaces && !!owner.timers && !!owner.timers.clock
        property: "fillClock"
        value: owner.timers ? owner.timers.clock : null
        restoreMode: Binding.RestoreBindingOrValue
    }
    // The break nudge: the shell's one BreakClock fills this screen's rail under the timers' fills.
    Binding {
        target: owner.workspaces
        when: !!owner.workspaces
        property: "breakSource"
        value: BreakClock
        restoreMode: Binding.RestoreBindingOrValue
    }
    Connections {
        target: owner.timers
        ignoreUnknownSignals: true
        function onFinished(kind, info) {
            if (!owner.workspaces)
                return;
            if (kind === "countdown")
                owner.workspaces.burst(-1, 0);
            else if (kind === "pomodoro")
                owner.workspaces.burst(info.phase === "long" ? -1 : info.session, info.phase === "focus" ? 1 : 2);
        }
    }

    // ---- the popup ------------------------------------------------------------
    // Its tab is written back on every change, so the next open starts where this one ended.
    popupComponent: Component {
        ClockPopupContent {
            id: content
            timers: owner.timers
            calendarData: owner.calendarData
            weekStart: owner.weekStart
            currentTab: owner.currentTab
            onCurrentTabChanged: owner.currentTab = content.currentTab
            onCloseRequested: owner.close()
            // The binding above dies at the content's own first assignment (a tab clicked in it); this does not: a content kept
            // parked between opens (recycle) is told the tab the OWNER chose for the open that adopts it (open()).
            Binding {
                target: content
                property: "currentTab"
                value: owner.currentTab
                restoreMode: Binding.RestoreNone
            }
            // The owner's choice of the Timers card's view (see `viewRequest`), taken by the card whenever it exists.
            Binding {
                target: content.timersCard
                property: "viewRequest"
                value: owner.viewRequest
                when: !!content.timersCard
                restoreMode: Binding.RestoreNone
            }
            wiki: owner.wiki
            wikiSide: owner.wikiSide
            wikiTearoffShown: owner.wikiTearoff
            wikiAnchor: owner.wikiAnchor
            wikiFontFamily: owner.wikiFontFamily
            screentime: owner.screentime
            screentimeFace: owner.screentimeFace
            onScreentimeFaceChanged: owner.screentimeFace = content.screentimeFace
            // A card asked for while the popup was closed (a notification's
            // click) comes out once the tear-off is placed.
            Component.onCompleted: {
                if (owner.pendingWiki !== "") {
                    const t = owner.pendingWiki;
                    owner.pendingWiki = "";
                    Qt.callLater(() => content.openWiki(t));
                }
            }
        }
    }

    // The click's tab, decided from what `currentTab` holds NOW -- the last tab shown -- and written back, so that what this open shows is
    // what the next one finds; a content built ahead of the click takes it through its binding. Not in open(): a request that names its tab
    // (openWiki's calendar, a finished timer's) sets `currentTab` and calls open(), and is not overruled.
    onAsked: {
        owner.currentTab = T.openTab(owner.currentTab, !!owner.timers && owner.timers.inProgress === true, owner.finishedUnseen, owner.openMode);
        // and which timer of that tab: the one that finished unseen, else the one started last (a pomodoro running, closed and
        // opened again is the pomodoro's view, not the countdown's)
        const view = owner.timers
            ? T.openView(owner.finishedUnseen ? owner.finishedKind : "", owner.timers.countdown, owner.timers.pomodoro, owner.timers.stopwatch, owner.timers.touched)
            : -1;
        owner.viewRequest = view >= 0 ? { view: view, serial: ++owner._viewSerial } : null;
        owner.finishedUnseen = false;
        owner.finishedKind = "";
    }

    // A ring's toast was clicked (`timers.openRequested`): the popup on the Timers tab, on the view of the timer that rang. An open popup
    // is moved to the tab; the host calls this on the focused screen's owner.
    function openTimers(kind) {
        if (!owner.timers)
            return;
        const view = T.openView(kind, owner.timers.countdown, owner.timers.pomodoro, owner.timers.stopwatch, owner.timers.touched);
        owner.currentTab = "timers";
        owner.viewRequest = view >= 0 ? { view: view, serial: ++owner._viewSerial } : null;
        owner.finishedUnseen = false;
        owner.finishedKind = "";
        if (!owner.popupMine)
            owner.open();
    }

    // The Screentime tab (a click on the weekly digest): nothing when the tab is not there.
    function openScreentime() {
        if (!owner.screentime)
            return;
        owner.currentTab = "screentime";
        if (!owner.popupMine)
            owner.open();
    }

    // Open the wiki's card on `tab` ("discover" | "deepen"): out of the open popup
    // (moved to the Calendar tab first), else out of a popup opened for it.
    function openWiki(tab) {
        if (!owner.wiki)
            return;
        const t = tab === "deepen" ? "deepen" : "discover";
        const content = owner.popupMine ? owner._clockContent() : null;
        if (content) {
            content.openWiki(t);
            return;
        }
        owner.currentTab = "calendar";
        owner.pendingWiki = t;
        if (!owner.popupMine)
            owner.open();
        // a content built ahead of the click completed long before the ask: handed over now, or, while another owner's popup is still on
        // screen (the engine travels to this one and swaps the content a fade later), when the clock's content takes over
        owner._handPendingWiki();
    }

    // The content on show when it is THE CLOCK'S: a popup that is another owner's, still on screen while the engine travels to this one
    // (the swap is a fade later), is not the one a request for the wiki's card is for -- asking `thePopup.contentItem` for an
    // `openWiki` alone would take the notification manager for it. The clock's content is the one with both halves of the card's contract.
    function _clockContent() {
        const c = owner.engine && owner.engine.thePopup ? owner.engine.thePopup.contentItem : null;
        return c && typeof c.openWiki === "function" && typeof c.closeWiki === "function" ? c : null;
    }

    function _handPendingWiki() {
        if (owner.pendingWiki === "" || !owner.popupMine)
            return;
        const t = owner.pendingWiki, content = owner._clockContent();
        if (!content)
            return;
        owner.pendingWiki = "";
        Qt.callLater(() => content.openWiki(t));
    }
    // A content kept parked (recycled, prebuilt) is adopted without being built: its Component.onCompleted ran long ago and cannot
    // take the ask. The content is on show when `contentItem` changes to it.
    Connections {
        target: owner.engine ? owner.engine.thePopup : null
        ignoreUnknownSignals: true
        function onContentItemChanged() {
            owner._handPendingWiki();
        }
    }
}
