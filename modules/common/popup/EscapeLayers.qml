import QtQml

// =============================================================================
// EscapeLayers.qml -- what Escape undoes in a popup, the first that is up first: a list instead of an if-chain, so one press does one
// thing and never both goes back and closes (contract: docs/contracts/popup_owner.md, Escape).
//
//     EscapeLayers {
//         id: layers
//         EscapeLayer { active: menu.open; onBack: menu.open = false }
//         EscapeLayer { active: root.query !== ""; onBack: root.setQuery("") }
//         EscapeLayer { detail: true; active: root.secondaryOpen; onBack: root.closeSecondary() }
//     }
//     function handleEscape(): bool { return layers.handleEscape(); }
//     function stepBack(): bool { return layers.stepBack(); }
//
// The two functions are the engine's contract (gooey_engine.md, pressEscape): false from both closes the popup.
// =============================================================================
QtObject {
    id: root
    default property list<EscapeLayer> layers

    function handleEscape(): bool {
        return root._undo(false);
    }
    function stepBack(): bool {
        return root._undo(true);
    }
    function _undo(detail: bool): bool {
        for (let i = 0; i < root.layers.length; i++) {
            const l = root.layers[i];
            if (!l.active || l.detail !== detail)
                continue;
            if (l.tries) {
                if (l.tries() === true)
                    return true;
                continue;
            }
            l.back();
            return true;
        }
        return false;
    }
}
