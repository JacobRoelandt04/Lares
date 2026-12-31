pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../../common/components"

// =============================================================================
// ScreenButton.qml -- the phone screen’s raised button, sized to whole pixels.
//
//   accent   the default answer (the accent plateau)
//   enabled  false: faint label, no press -- the host shows the reason beside it, never a dead button alone
// =============================================================================
RaisedButton {
    width: Math.ceil(implicitWidth)
    plateauColor: Theme.buttonPlateau
    plateauHoverColor: Theme.buttonPlateauHover
    bevelColor: Theme.buttonBevel
    shadowColor: Theme.buttonShadow
    accentColor: Theme.accent
    accentHoverColor: Theme.accentHover
    accentBevelColor: Theme.accentBevel
    radius: 9
}
