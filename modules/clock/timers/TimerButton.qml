import QtQuick

import "../../common/components"
import "../../common/theme"

// The timers card's button: RaisedButton on the card's own ground, in the
// theme's button tokens, whole pixels wide (a width that is a sum of glyph
// advances puts the next label off the pixel grid).
RaisedButton {
    width: Math.ceil(implicitWidth)
    fontFamily: "Audiowide"
    fontPixelSize: 12
    plateauColor: Theme.buttonPlateau
    plateauHoverColor: Theme.buttonPlateauHover
    bevelColor: Theme.buttonBevel
    shadowColor: Theme.buttonShadow
    accentColor: Theme.accent
    accentHoverColor: Theme.accentHover
    accentBevelColor: Theme.accentBevel
}
