import QtQuick
import QtMultimedia

// CastPlayer.qml -- the part of CastView that needs Qt Multimedia: the player, the picture it draws, the sound. It is the one file of the shell
// that imports it, and it is named by its address only (CastView's Loader, BridgeService.castMissing), so a machine without that module starts
// the shell and has no casting.
Item {
    id: root

    property string url: ""
    property bool sound: false
    property bool cover: false
    // quarters clockwise, 0 .. 3
    property int quarters: 0

    readonly property alias player: feed
    readonly property var videoSink: out.videoSink
    // the stream is open: a picture comes with the next key frame
    readonly property bool ready: feed.mediaStatus === MediaPlayer.BufferingMedia || feed.mediaStatus === MediaPlayer.BufferedMedia

    signal opened
    signal failed(words: string)
    signal frame

    MediaPlayer {
        id: feed
        source: root.url
        videoOutput: out
        audioOutput: root._ao
        playbackOptions.playbackIntent: PlaybackOptions.PlaybackIntent.LowLatencyStreaming
        // A probe that reads more than a few frames waits for them at the phone's own rate: ~2 s for 32 KB of a small stream, 5 s of
        // silence at 100 KB. The FLV carries the codec's record, so a little is enough.
        playbackOptions.probeSize: 4096
        onSourceChanged: {
            if (root.url !== "") {
                root.opened();
                feed.play();
            }
        }
        onErrorOccurred: (error, errorString) => root.failed(errorString)
    }

    // The sound only while the session carries it (the sink is the user's audio device): made then, destroyed with it.
    property AudioOutput _ao: null
    function _sound(): void {
        if (root.sound && root._ao === null) {
            root._ao = aoComp.createObject(root);
        } else if (!root.sound && root._ao !== null) {
            const o = root._ao;
            root._ao = null;
            o.destroy();
        }
    }
    onSoundChanged: root._sound()
    Component.onCompleted: root._sound()
    Component {
        id: aoComp
        AudioOutput {}
    }

    // turned about the view's centre; for a side turn the output's own box is the view's with its sides swapped
    VideoOutput {
        id: out
        readonly property bool side: root.quarters % 2 === 1
        width: out.side ? root.height : root.width
        height: out.side ? root.width : root.height
        x: (root.width - out.width) / 2
        y: (root.height - out.height) / 2
        rotation: root.quarters * 90
        fillMode: root.cover ? VideoOutput.PreserveAspectCrop : VideoOutput.PreserveAspectFit
    }
    Connections {
        target: out.videoSink
        function onVideoFrameChanged(): void {
            root.frame();
        }
    }
}
