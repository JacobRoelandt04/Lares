pragma ComponentBehavior: Bound

import QtQuick
import "../../common/auth"

// =============================================================================
// PasswordAsk.qml -- the shell's side of the central password check (docs/contracts/password_auth.md): any module asks
// the user for THEIR OWN password through the auth toast, with no face scan, and hands it to its root helper, which
// checks it through PAM's `lares-password` (pam_unix only). ltop is the first user (a signal to another user's
// process); nothing here knows about ltop.
//
// One request at a time per caller is the usual shape, but any number may be open (each its own broker record).
//
//   ask(spec, check) -> id
//       spec   { title, body, detail, iconName, user, source }  -- the card's words (source names the module: "ltop")
//       check  function(secret, reply): the caller sends `secret` to its helper and calls ONE of
//                reply(true)               -- accepted: the card shows ok and goes
//                reply(false, message)     -- wrong password: the card says so and asks again (no lockout: the
//                                             helper's PAM delay is the only cooldown)
//                reply(null, message)      -- refused for another reason (not allowed, the process is gone): the
//                                             card shows the message and goes
//              The secret is not kept here; the caller must not keep or log it either.
//   cancel(id)            the caller gives up (the card goes)
//   signal cancelled(id)  the user cancelled (Cancel, Escape, a click elsewhere)
//
// The record is a broker record (modules/auth/data/AuthBroker.qml) with `face: "none"` and its prompt open from the
// start, so the card draws no face line and an Enter on an empty field answers nothing.
// =============================================================================
QtObject {
    id: root

    property var broker: AuthBus.broker
    // The prompt the card's field answers (a broker record with an empty prompt holds the Enter).
    property string promptText: "Password:"
    property string wrongText: "Wrong password"

    signal cancelled(string id)

    // id -> the caller's check, while the request is open.
    property var _checks: ({})

    function ask(spec, check) {
        if (!root.broker)
            return "";
        const s = spec || {};
        let id = "";
        id = root.broker.open({
            source: String(s.source || "password"),
            title: String(s.title || "Authentication required"),
            body: String(s.body || ""), detail: String(s.detail || ""),
            iconName: String(s.iconName || ""), user: String(s.user || ""),
            prompt: root.promptText, echo: false, face: "none"
        }, {
            respond: secret => root._respond(id, secret),
            cancel: () => {
                delete root._checks[id];
                root.broker.finish(id, "cancelled");
                root.cancelled(id);
            }
        });
        root._checks[id] = check;
        return id;
    }

    function cancel(id) {
        if (!root._checks[id])
            return;
        delete root._checks[id];
        root.broker.finish(id, "cancelled");
    }

    function _respond(id, secret) {
        const check = root._checks[id];
        if (typeof check !== "function") {
            root.broker.finish(id, "cancelled");
            return;
        }
        let answered = false;
        check(secret, (ok, message) => {
            if (answered || !root._checks[id])
                return;
            answered = true;
            const rec = root.broker.record(id);
            if (!rec)
                return;
            if (ok === true) {
                delete root._checks[id];
                root.broker.finish(id, "ok");
            } else if (ok === false) {
                // Asked again: the prompt reopens on the same card.
                root.broker.update(id, {
                    state: "failed", prompt: root.promptText, isError: true,
                    message: String(message || root.wrongText), failCount: rec.failCount + 1
                });
            } else {
                delete root._checks[id];
                root.broker.update(id, { message: String(message || ""), isError: true });
                root.broker.finish(id, "error");
            }
        });
    }
}
