import QtQuick
import Quickshell.Io
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pam

Scope {
    id: lockScope
    property bool locked: false

    IpcHandler {
        target: "lockscreen"
        function lock() { lockScope.locked = true }
    }

    WlSessionLock {
        id: sessionLock
        locked: lockScope.locked

        WlSessionLockSurface {
            id: lockSurface

            SystemClock { id: lockClock; precision: SystemClock.Minutes }

            PamContext {
                id: pam
                config: "system-auth"
                onCompleted: result => {
                    if (result === PamResult.Success) {
                        pwInput.text = ""
                        lockScope.locked = false
                    } else {
                        pwInput.text = ""
                        shakeAnim.start()
                    }
                }
            }

            // Blurred Wallpaper Background (fixes black screen)
            Image {
                id: bgImage
                anchors.fill: parent
                source: Theme.wallpaper ? ("file://" + Theme.wallpaper) : ""
                fillMode: Image.PreserveAspectCrop
                visible: false
            }

            MultiEffect {
                anchors.fill: parent
                source: bgImage
                blurEnabled: true
                blur: 0.78
                blurMax: 48
                saturation: 0.05
            }

            // Subtle dark scrim for contrast
            Rectangle {
                anchors.fill: parent
                color: "#2E000000"
            }

            // Hidden input capturing all keystrokes
            TextInput {
                id: pwInput
                width: 1; height: 1
                opacity: 0
                focus: true
                echoMode: TextInput.Password
                onAccepted: {
                    if (text.length > 0 && !pam.active) {
                        pam.start()
                        pam.respond(text)
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: pwInput.forceActiveFocus()
            }

            // Top Notch / Pill (lock icon hides when typing, expands for dots)
            Rectangle {
                id: lockPill
                anchors.top: parent.top
                anchors.topMargin: 10
                anchors.horizontalCenter: parent.horizontalCenter
                height: 30
                width: pwInput.text.length > 0 ? Math.max(84, dotsRow.implicitWidth + 30) : 38
                radius: 15
                color: "#000000"
                border.width: 1
                border.color: pam.messageIsError ? "#EF4444" : "#26FFFFFF"

                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                SequentialAnimation {
                    id: shakeAnim
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: -10; duration: 50 }
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: 10; duration: 50 }
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: -6; duration: 50 }
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: 0; duration: 50 }
                }

                // Lock icon (hidden while typing)
                Text {
                    anchors.centerIn: parent
                    visible: pwInput.text.length === 0
                    text: "󰌾"
                    color: pam.messageIsError ? "#EF4444" : Theme.accent
                    font.family: Theme.monoFont
                    font.pixelSize: 13
                }

                // Password dots (shown while typing)
                Row {
                    id: dotsRow
                    anchors.centerIn: parent
                    spacing: 6
                    visible: pwInput.text.length > 0
                    Repeater {
                        model: pwInput.text.length
                        Rectangle {
                            width: 6; height: 6; radius: 3
                            color: pam.messageIsError ? "#EF4444" : "#FFFFFF"
                        }
                    }
                }
            }

            // Huge Frosted 12-Hour Clock
            Text {
                id: bigClock
                anchors.centerIn: parent
                text: Qt.formatTime(lockClock.date, "hh:mm")
                color: "#D9FFFFFF"
                font.family: Theme.fontFamily
                font.pixelSize: 162
                font.weight: Font.Black
                font.letterSpacing: -4

                opacity: 0
                scale: 0.92
                Component.onCompleted: { opacity = 1; scale = 1.0 }
                Behavior on opacity { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                Behavior on scale { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }

                layer.enabled: true
                layer.effect: MultiEffect {
                    shadowEnabled: true
                    shadowColor: "#66000000"
                    shadowBlur: 0.65
                    shadowVerticalOffset: 6
                }
            }
        }
    }
}
