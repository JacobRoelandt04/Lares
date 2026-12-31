import QtQuick

import "../../common/theme"
import "../../common/components"

// =============================================================================
// PanelButton.qml -- the raised button of the aerial panels. `accent` is the default answer.
// =============================================================================
RaisedButton {
    property PanelStyle look: null

    height: 28
    minWidth: 0
    horizontalPadding: 12
    fontFamily: look ? look.fontFamily : "Inter"
    fontPixelSize: (look ? look.figureSize : 11) + 1
    plateauColor: Theme.buttonPlateau
    plateauHoverColor: Theme.buttonPlateauHover
    bevelColor: Theme.buttonBevel
    shadowColor: Theme.buttonShadow
    accentColor: Theme.accent
    accentHoverColor: Theme.accentHover
    accentBevelColor: Theme.accentBevel
    accentTextColor: Theme.textOnAccent
    textColor: Theme.textPrimary
    faintTextColor: Theme.textFaint
}
