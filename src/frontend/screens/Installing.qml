pragma ComponentBehavior: Bound

import QtQuick
import ".."

Rectangle {
    id: root

    color: Theme.bg

    readonly property real designScale: Math.min(width / 1728, height / 1117)
    property int bufferFrame: 0
    readonly property real progress: controller.progress
    readonly property int filledBlocks: Math.floor(progress * 10)
    property int completedCount: 0

    // Names the machine being installed onto; the design shows up to four
    // words as coloured tags.
    readonly property var words: controller.deviceName.trim().split(/\s+/).slice(0, 4)

    readonly property var deviceColors: [
        { bg: "#ffe51d", fg: "#632b0f" }, { bg: "#ff9f67", fg: "#632b0f" },
        { bg: "#cba6f7", fg: "#33273d" }, { bg: "#ff9faf", fg: "#632b0f" }
    ]
    readonly property var stages: ({
        "download-pond": { labels: ["Downloading", "Pond"], loader: "download",
                           colors: ["#ffe51d", "#632b0f", "#cef058", "#1b322d", "#cba6f7", "#33273d"] },
        "extract-pond": { labels: ["Extracting", "Pond"], loader: "hourglass",
                          colors: ["#ff9f67", "#632b0f", "#cef058", "#1b322d"] },
        "download-updates": { labels: ["Downloading", "Updates"], loader: "download",
                              colors: ["#cba6f7", "#33273d", "#ffe51d", "#632b0f", "#ffe51d", "#632b0f"] },
        "install-updates": { labels: ["Installing", "Updates"], loader: "diamond",
                             colors: ["#ffe51d", "#632b0f", "#cef058", "#1b322d"] },
        "install-drivers": { labels: ["Installing", "Drivers"], loader: "sprout",
                             colors: ["#ffe51d", "#632b0f", "#cef058", "#1b322d"] },
        "finalize-installation": { labels: ["Finalizing", "Installation"], loader: "hourglass",
                                   colors: ["#ff9f67", "#632b0f", "#cef058", "#1b322d"] }
    })

    readonly property var chipWidths: ({ Downloading: 148, Extracting: 148, Installing: 113, Finalizing: 118,
                                         Pond: 75, Updates: 103, Drivers: 95, Installation: 131 })

    property string shownStage: ""
    readonly property var shown: stages[shownStage] || stages["download-pond"]
    readonly property int chipCount: shown.colors.length / 2 + 1
    property int chipsGone: 0
    property int chipsArrived: 0

    function chipOpacity(index) {
        return index >= chipsGone && index < chipsArrived ? 1 : 0
    }

    Timer {
        interval: Theme.motionFrameMs
        running: root.visible
        repeat: true
        onTriggered: root.bufferFrame = 1 - root.bufferFrame
    }

    Timer {
        interval: 150
        running: root.shownStage !== controller.stage || root.chipsArrived < root.chipCount
        repeat: true
        onTriggered: {
            if (root.shownStage === controller.stage) {
                root.chipsArrived += 1
            } else if (root.chipsGone < root.chipsArrived) {
                root.chipsGone += 1
            } else {
                root.shownStage = controller.stage
                root.chipsGone = 0
                root.chipsArrived = 0
            }
        }
    }

    Timer {
        interval: 150
        running: root.progress >= 1 && root.completedCount < 10
        repeat: true
        onTriggered: root.completedCount += 1
    }

    component LoaderTile: Item {
        id: tile

        required property string animation
        required property int frame
        readonly property var frames: ({
            diamond: ["diamond.svg", "square.svg"],
            download: ["download-raised.svg", "download-lowered.svg"],
            hourglass: ["hourglass.svg", "hourglass.svg"],
            sprout: ["sprout.svg", "plant.svg"]
        })
        readonly property rect box: animation === "hourglass" ? Qt.rect(22.056, 17, 35.887, 46.578)
            : animation !== "sprout" ? Qt.rect(0, 0, 80, 80)
            : frame === 0 ? Qt.rect(23.884, 39.887, 32.233, 20.113) : Qt.rect(19, 18.73, 41.999, 41.671)

        width: 80
        height: 80
        clip: true

        Rectangle {
            anchors.fill: parent
            color: tile.animation === "hourglass" ? "#ff9f67" : "#ffe51d"
        }

        Image {
            x: tile.box.x
            y: tile.box.y
            width: tile.box.width
            height: tile.box.height
            source: "../assets/animations/" + tile.frames[tile.animation][tile.frame]
            sourceSize: Qt.size(width * 2, height * 2)
            rotation: tile.animation === "hourglass" && tile.frame === 1 ? 90 : 0
        }
    }

    Item {
        width: 1728
        height: 1117
        anchors.centerIn: parent
        scale: root.designScale

        Column {
            x: 824
            y: 159
            width: 80
            height: 800

            Repeater {
                model: 10

                Item {
                    id: block
                    required property int index
                    width: 80
                    height: 80
                    clip: true

                    readonly property string blockState: root.progress >= 1
                        ? (index < root.completedCount ? "complete" : "filled")
                        : (index < root.filledBlocks ? "filled"
                           : index === root.filledBlocks ? "active" : "empty")

                    // One 1 px separator between cells: every cell but the
                    // last lets the clip swallow its bottom edge.
                    Rectangle {
                        width: parent.width
                        height: block.index === 9 ? parent.height : parent.height + 1
                        color: "transparent"
                        border.width: 1
                        border.color: "#cba6f7"
                        visible: block.blockState === "empty"
                    }

                    Image {
                        x: -0.5
                        y: -0.5
                        width: 81
                        height: 81
                        visible: block.blockState === "filled" || block.blockState === "complete"
                        source: block.blockState === "complete"
                                ? "../assets/animations/complete.svg" : "../assets/animations/filled.svg"
                        sourceSize: Qt.size(162, 162)
                    }

                    LoaderTile {
                        visible: block.blockState === "active"
                        animation: root.shown.loader
                        frame: root.bufferFrame
                    }
                }
            }
        }

        Row {
            x: 10
            y: 532
            height: 54

            Repeater {
                model: root.words

                Item {
                    id: word
                    required property int index
                    required property var modelData
                    // The third and fourth words sit 50 px apart, clearing the
                    // loader column; the first two are adjacent.
                    readonly property int leadingGap: index >= 2 ? 50 : 0
                    width: plate.width + leadingGap
                    height: 54

                    readonly property var colors: root.deviceColors[index]

                    Rectangle {
                        id: plate
                        x: word.leadingGap
                        width: wordText.implicitWidth + 30
                        height: 54
                        color: word.colors.bg

                        Text {
                            id: wordText
                            anchors.centerIn: parent
                            text: word.modelData
                            color: word.colors.fg
                            font.family: Theme.displayFont
                            font.pixelSize: 20
                            font.weight: Font.Normal
                        }
                    }
                }
            }
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: 10
            y: 532
            spacing: 50

            Repeater {
                model: root.shown.labels

                Rectangle {
                    id: chip
                    required property int index
                    required property string modelData
                    width: root.chipWidths[modelData]
                    height: 54
                    color: root.shown.colors[index * 2]
                    opacity: root.chipOpacity(index)

                    Text {
                        id: chipText
                        anchors.centerIn: parent
                        text: chip.modelData
                        color: root.shown.colors[chip.index * 2 + 1]
                        font.family: Theme.displayFont
                        font.pixelSize: 20
                        font.weight: 350
                    }
                }
            }

            Row {
                Item {
                    width: 54
                    height: 54
                    opacity: root.chipOpacity(2)

                    LoaderTile {
                        animation: root.shown.loader
                        frame: root.bufferFrame
                        scale: 0.675
                        transformOrigin: Item.TopLeft
                    }
                }

                Rectangle {
                    width: speedText.implicitWidth + 26
                    height: 54
                    visible: root.chipCount === 4
                    color: root.shown.colors[4] ?? "transparent"
                    opacity: root.chipOpacity(3)

                    Text {
                        id: speedText
                        anchors.centerIn: parent
                        text: controller.downloadSpeed
                        color: root.shown.colors[5] ?? "transparent"
                        font.family: Theme.displayFont
                        font.pixelSize: 20
                        font.weight: 350
                    }
                }
            }
        }

        Image {
            objectName: "pondLogo"
            x: 10
            y: 10
            width: 100
            height: 100
            source: "../assets/icons/pond-logo-dark.svg"
            sourceSize: Qt.size(200, 200)
        }

        Rectangle {
            x: 10
            y: 1037
            width: 116
            height: 30
            radius: 4
            color: "transparent"
            border.width: 1
            border.color: Theme.chromeMuted

            Text {
                anchors.centerIn: parent
                text: "ISO INSTALLER"
                color: Theme.chromeMuted
                font.family: Theme.plexMonoMedium.name
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }

        Text {
            x: 10
            y: 1071
            height: 36
            verticalAlignment: Text.AlignVCenter
            text: "Early Preview"
            color: Theme.chromeMuted
            font.family: Theme.displayFont
            font.pixelSize: 32
            font.letterSpacing: -0.64
        }

    }
}
