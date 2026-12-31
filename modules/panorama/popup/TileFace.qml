pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/float"
import ".."

// Hold the face and its outside rim in one texture while it sways. The layout and the
// display's drag target stay still. A button inside the face follows its picture.
FloatCard {
    id: card

    required property PanoramaStyle metrics
    default property alias content: face.data
    anchors.fill: parent
    style: card.clock ? card.metrics.floatStyle : null

    data: [
        DeviceScale {
            id: dev
        },
        Item {
            id: held
            readonly property real margin: Math.ceil(Math.max(card.metrics.tileLiftShadow, card.metrics.tileShadow, 2)) + 2
            anchors.fill: parent
            anchors.margins: -held.margin
            layer.enabled: !!card.clock && card.clock.layers
            layer.smooth: true
            layer.mipmap: true
            layer.textureSize: Qt.size(Math.ceil(held.width * dev.value * card.metrics.faceScale),
                                       Math.ceil(held.height * dev.value * card.metrics.faceScale))

            Item {
                id: face
                anchors.fill: parent
                anchors.margins: held.margin
            }
        }
    ]
}
