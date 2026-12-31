pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "../system"
import "Place.js" as P

// SystemPlace.qml -- where the system says this machine is: its time zone. For a default a config leaves open (the weather's place, the country
// of the stocks' inflation); a place the user named, or a fix, goes before it. The locale is no answer: many a machine speaks another country's.
//
//   settled    the system was asked and has answered       place      { name, lat, lon, elevation: null } of the zone's city, null until then
//   country    two letters, "" until then or not known
//
// It costs a process, so read it only where nothing else answers: the first read asks, once per shell.
Singleton {
    id: root

    readonly property bool settled: root._said !== null
    readonly property var place: root._said?.place ?? null
    readonly property string country: root._said?.country ?? ""

    property var _said: null

    Process {
        id: ask
        running: true
        command: [RepoRoot.dir + "/tools/lib/system_place.sh"]
        stdout: StdioCollector { id: out }
    }
    Connections {
        target: ask
        function onExited(): void {
            root._said = P.read(out.text, Qt.locale().name);
        }
    }
}
