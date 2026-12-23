pragma ComponentBehavior: Bound

import QtQuick


// =============================================================================
// LtopSensorsBox.qml -- ltop's sensors box (key 6: btop shows only the CPU's), drawn where LtopLayout's sensorsPlan
// puts it: every temperature, hottest first, then the fans -- a name, a meter against the sensor's critical point (100 °C
// without one; a fan against 6000 rpm) and the figure, in as few columns as the height allows. What the box cannot hold
// is not shown (the coolest first), never drawn half.
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.sensors || null
    readonly property var list: box.ltop.sensorList
    readonly property real lh: box.ltop.metrics.lh

    labels: box.ltop.labelsOf("sensors")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("sensors")
    hueShare: box.ltop.boxHueShare

    component Fig: LtopFig {
        height: box.lh
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideNone
    }

    Repeater {
        model: box.plan ? box.plan.shown : 0
        delegate: Item {
            id: s
            required property int index
            readonly property var e: box.list[s.index] || null
            x: Math.floor(s.index / box.plan.rows) * (box.plan.colW + box.plan.colGap)
            y: (s.index % box.plan.rows) * box.lh
            width: box.plan.colW
            height: box.lh
            Fig {
                width: s.width - box.plan.meterW - box.plan.valW - 8
                muted: true
                elide: Text.ElideRight
                text: s.e ? s.e.label : ""
            }
            LtopMeter {
                x: s.width - box.plan.valW - 4 - box.plan.meterW
                y: 4
                width: box.plan.meterW
                height: box.lh - 8
                value: s.e ? s.e.value / s.e.max : 0
            }
            Fig {
                x: s.width - box.plan.valW
                width: box.plan.valW
                horizontalAlignment: Text.AlignRight
                text: !s.e ? "" : s.e.fan ? Math.round(s.e.value) + " rpm" : Math.round(s.e.value) + "°C"
            }
        }
    }
}
