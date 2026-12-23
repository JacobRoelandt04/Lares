pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "parts"
import "../common/popup"
import "../common/components/BarSpot.js" as BarSpot

// =============================================================================
// NotificationsBarOwner.qml -- the notifications module on ONE screen's bar (docs/contracts/popup_owner.md). The service is one per shell
// (it owns org.freedesktop.Notifications); this owner does the two things that happen on a screen:
//
//   the manager   in thePopup, hung from the bell: the owner's popup. The service's open request (IPC, "+N more", a held-summary toast)
//                 opens it as a key does, there being no pointer on the bell: on the screen it names, or, unaddressed, on the screen the
//                 service holds for it (`managerScreen`);
//   the lane      theNotification, the toast stack: open on THIS screen while
//                 the scheduler shows toasts, the service's `laneScreen` is
//                 this screen and the manager is not open (opening the
//                 manager folds the toasts away -- they are rows in it
//                 already). It closes on the frame the scheduler's `shown`
//                 empties: the stack holds its height while its last rows play
//                 their exits inside the closing box (NotificationToast, GOING
//                 EMPTY); a swipe that empties it mid-gesture closes it at
//                 once too, and only the close's end waits for the fingers
//                 (the engine's closeLane).
//
// The engine holds ONE lane request, and this owner keeps it equal to what it
// wants (`_syncLane`, on every change of laneWanted): asked for while wanted and
// not held, withdrawn while held and not wanted. Asking by the lane's STATE
// instead (open, mine) would miss two cases: a toast arriving while the lane is
// closing under a swipe finds it still open and asks for nothing, and the lane
// then closes for good under toasts that time out unseen; and a toast that
// leaves while the lane is blocked leaves its request behind, which opens an
// empty lane the moment there is room.
//
// `laneWanted` reads nothing the lane's own open or close changes: the
// engine's laneOpen / laneOwnerId flip INSIDE openLane() / closeLane(), and a
// binding that read them would re-enter itself from its own change handler (a
// "Binding loop detected for property laneWanted").
//
// `useLane: false` keeps this owner off the engine's lane API (a mockup that hosts the toast content itself).
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "notifications"
    popup.prebuild: true

    property string screenName: ""
    // The bars are hidden (the shell's toggle): the stack has no bar to hang from, so it is a floating pill (toast/ToastPill, the host's
    // pill window) -- the lane is not asked for, the pill is. Both are the host's: with null / false the owner has no pill and uses the lane.
    property var pill: null
    property bool barsHidden: false
    property var clock: null
    // The wiki's service: an empty manager shows today's Discover as a card. Null is a manager with no card.
    property var wiki: null

    // What the contents are built with: one style object, handed down to every card. A host may hand its own (a mockup's panel writes into it).
    property NotificationStyle style: NotificationStyle {}
    // a device pixel of the drain's step
    Binding {
        target: owner.style
        property: "renderScale"
        value: owner.renderScale
    }
    property bool useLane: true
    // Where the stack stands, from notifications.jsonc's `spot` (null: no bar
    // for it, no lane): { barId, local, alongAt, corner2D, corner, key }.
    readonly property var lanePlace: BarSpot.placeOf(
        owner.service && owner.service.config ? owner.service.config.spot : null,
        owner.engine ? owner.engine.barsList : null)

    readonly property string laneOwnerId: owner.ownerId + "/toast"
    readonly property bool laneMine: !!owner.engine && !!owner.engine.laneOpen
        && owner.engine.laneOwnerId === owner.laneOwnerId

    Connections {
        target: owner.service
        ignoreUnknownSignals: true
        function onOpenManagerRequested(screenName: string) {
            if ((screenName === "" ? owner.service.managerScreen : screenName) === owner.screenName)
                owner.openByKey();
        }
        function onCloseManagerRequested() {
            owner.close();
        }
    }

    popupComponent: Component {
        NotificationManagerPopup {
            service: owner.service
            clock: owner.clock
            wiki: owner.wiki
            style: owner.style
            openedByKeyboard: owner.keyOpened
            popupRadius: owner.engine && owner.engine.maxR > 0 ? owner.engine.maxR : 20
            // The corners as the engine draws them (a corner beside a bar's
            // end is the fillet into the bar, rounder than maxR): the side
            // cut and the pin flight's cut follow them.
            cornerRadii: owner.engine ? owner.engine.popupCornerRadii : null
        }
    }

    // ---- the lane -------------------------------------------------------------------
    readonly property Component toastComponent: Component {
        NotificationToast {
            service: owner.service
            clock: owner.clock
            style: owner.style
            cornerRadius: owner.engine && owner.engine.maxR > 0 ? owner.engine.maxR : 20
        }
    }
    readonly property int _shownCount: owner.service && owner.service.toasts && owner.service.toasts.shown
        ? owner.service.toasts.shown.length : 0
    readonly property bool pillMode: owner.barsHidden && !!owner.pill
    readonly property bool _stackWanted: owner.useLane && !!owner.service
        && owner.service.laneScreen === owner.screenName && !owner.service.managerOpen
        && owner._shownCount > 0
    readonly property bool laneWanted: owner._stackWanted && !owner.pillMode
    readonly property bool pillWanted: owner._stackWanted && owner.pillMode
    Binding {
        target: owner.pill
        property: "contentComponent"
        value: owner.toastComponent
        when: !!owner.pill
    }
    Binding {
        target: owner.pill
        property: "cornerRadius"
        value: owner.engine && owner.engine.maxR > 0 ? owner.engine.maxR : 20
        when: !!owner.pill
    }
    Binding {
        target: owner.pill
        property: "present"
        value: owner.pillWanted
        when: !!owner.pill
    }

    // THE SPOT: a screen corner or a point along a bar, placed by BarSpot.placeOf
    // (common/components/BarSpot.js, where the rule is written out).
    // The place the engine holds a request for (its `key`), so a spot that
    // moves while the lane is asked for is asked again, and only then.
    property string _askedKey: ""
    function _askLane() {
        const p = owner.lanePlace;
        if (!p)
            return;
        owner._askedKey = p.key;
        owner.engine.openLane(owner.laneOwnerId, p.barId, p.local, null, null, p.corner2D, owner.toastComponent, 0.5,
                              p.alongAt);
    }
    function _syncLane() {
        if (!owner.engine || !owner.engine.openLane)
            return;
        const asked = owner.engine.laneRequestOwner === owner.laneOwnerId;
        if (owner.laneWanted && !asked)
            owner._askLane();
        else if (!owner.laneWanted && asked)
            owner.engine.closeLane();
    }
    onLaneWantedChanged: owner._syncLane()
    // The spot moved (the config, a bar) while the lane is asked for: it goes
    // there -- along its bar it glides, to another bar it folds in and opens
    // there (the engine's hop). And the other way round: a lane wanted
    // while there is no place to stand it (the first turns after a start,
    // before this screen's bars have registered with the engine) is
    // never asked for -- the place appearing is the moment to ask.
    onLanePlaceChanged: {
        if (!owner.lanePlace || !owner.engine)
            return;
        if (owner.engine.laneRequestOwner !== owner.laneOwnerId)
            owner._syncLane();
        else if (owner.lanePlace.key !== owner._askedKey)
            owner._askLane();
    }

    // No room beside thePopup: the engine folds the lane away and waits, and
    // the bell says toasts are held.
    readonly property bool laneHeld: owner.useLane && !!owner.engine && !!owner.engine.laneBlocked
        && owner.laneWanted
    // THE STACK'S CLOCKS STOP WHILE IT IS NOT OUT. Wanted and not out on the
    // screen -- no room beside thePopup (laneHeld), a hop folding in on one
    // bar before it opens on the next, a hop asked for under a live swipe
    // waiting for the fingers to lift, a popup
    // still passing where it will open -- and a toast counts down unseen: one
    // that arrives during a held hop would be on screen for 2 of its 8 s (the
    // reader's idle end comes 6 s after the last wheel). Settled once
    // per turn: this owner asks for the lane inside laneWanted's own change,
    // so "wanted and not out" is true for an instant at every arrival, and
    // every freeze and thaw moves each live deadline (ToastScheduler: a thaw
    // grants the resume minimum). Read-only for hosts.
    readonly property bool _laneUnseenNow: owner.useLane && owner.laneWanted && !owner.laneMine
    property bool laneUnseen: false
    on_LaneUnseenNowChanged: Qt.callLater(owner._settleUnseen)
    function _settleUnseen() {
        owner.laneUnseen = owner._laneUnseenNow;
    }
    // told to the service, one report per screen (it blocks the scheduler's clocks while any screen says yes)
    onLaneUnseenChanged: owner._reportUnseen(owner.laneUnseen)
    function _reportUnseen(unseen: bool): void {
        if (owner.service && owner.useLane)
            owner.service.reportLaneUnseen(owner.screenName, unseen);
    }
    Component.onDestruction: owner._reportUnseen(false)

    Component.onCompleted: {
        // Quickshell scans the desktop entries lazily, from the first lookup,
        // and that lookup answers null: start the scan with the shell, so the
        // first toast's icon (EntryIcon) is not the one that waits for it.
        DesktopEntries.byId("");
        owner._syncLane();
    }
}
