import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import Quickshell.Services.Pam
import Quickshell.Services.Mpris

Scope {
    id: lockScope
    property bool locked: false
    onLockedChanged: {
        Quickshell.execDetached(["qs", "-p", "/home/xal/.config/quickshell/sane-niri", "ipc", "call", "idle", "setLocked", locked ? "true" : "false"])
    }

    IpcHandler {
        target: "lockscreen"
        function lock() { lockScope.locked = true }
    }

    WlSessionLock {
        id: sessionLock
        locked: lockScope.locked

        WlSessionLockSurface {
            id: lockSurface

            property string weatherTemp: "--°"
            property string weatherDesc: "Loading..."
            property int weatherCode: 0
            property string weatherSunrise: "6:30 AM"
            property string weatherSunset: "6:00 PM"

            function weatherGlyph(code) {
                if (code === 0) return "󰖙"
                if (code <= 3) return "󰖕"
                if (code === 45 || code === 48) return "󰖑"
                if (code <= 67) return "󰖗"
                if (code <= 77) return "󰼶"
                if (code <= 82) return "󰖖"
                return "󰖓"
            }
            function weatherLabel(code) {
                if (code === 0) return "Clear"
                if (code <= 2) return "Partly Cloudy"
                if (code === 3) return "Overcast"
                if (code === 45 || code === 48) return "Foggy"
                if (code <= 57) return "Drizzle"
                if (code <= 67) return "Rain"
                if (code <= 77) return "Snow"
                if (code <= 82) return "Showers"
                return "Storm"
            }
            function formatIsoTime12(iso) {
                if (!iso || iso.indexOf("T") === -1) return "--"
                let hm = iso.split("T")[1].split(":")
                let h = parseInt(hm[0]), m = hm[1]
                let ap = h >= 12 ? "PM" : "AM"
                h = h % 12; if (h === 0) h = 12
                return h + ":" + m + " " + ap
            }

            readonly property var activePlayer: {
                let vals = Mpris.players.values
                if (!vals || vals.length === 0) return null
                for (let i = 0; i < vals.length; i++) if (vals[i].isPlaying) return vals[i]
                return vals[0]
            }

            SystemClock { id: lockClock; precision: SystemClock.Minutes }

            Process {
                id: lockWeatherProc
                command: ["curl", "-s", "--max-time", "8", "https://api.open-meteo.com/v1/forecast?latitude=30.9010&longitude=75.8573&current=temperature_2m,weather_code&daily=sunrise,sunset&timezone=Asia%2FKolkata&forecast_days=1"]
                stdout: StdioCollector {
                    onStreamFinished: {
                        if (!text || text.trim() === "") return
                        try {
                            let d = JSON.parse(text)
                            if (d.current) {
                                lockSurface.weatherTemp = Math.round(d.current.temperature_2m) + "°"
                                lockSurface.weatherCode = d.current.weather_code || 0
                                lockSurface.weatherDesc = lockSurface.weatherLabel(lockSurface.weatherCode)
                            }
                            if (d.daily && d.daily.sunrise && d.daily.sunrise.length > 0)
                                lockSurface.weatherSunrise = lockSurface.formatIsoTime12(d.daily.sunrise[0])
                            if (d.daily && d.daily.sunset && d.daily.sunset.length > 0)
                                lockSurface.weatherSunset = lockSurface.formatIsoTime12(d.daily.sunset[0])
                        } catch (e) {}
                    }
                }
            }

            Component.onCompleted: lockWeatherProc.running = true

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

            // Overscanned Blurred Wallpaper Background (eliminates glowing corners)
            Item {
                anchors.fill: parent
                clip: true
                Item {
                    anchors.fill: parent
                    anchors.margins: -56
                    Image {
                        id: bgImage
                        anchors.fill: parent
                        source: Theme.wallpaper ? (Theme.wallpaper.indexOf("file://") === 0 ? Theme.wallpaper : ("file://" + Theme.wallpaper)) : ""
                        fillMode: Image.PreserveAspectCrop
                        visible: false
                    }
                    MultiEffect {
                        anchors.fill: parent
                        source: bgImage
                        autoPaddingEnabled: false
                        blurEnabled: true
                        blur: 0.92
                        blurMax: 64
                        saturation: -0.05
                    }
                }
            }

            // Soft theme-matched vignette/scrim for smooth blending
            Rectangle {
                anchors.fill: parent
                color: Theme.bg
                opacity: 0.34
            }
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "#40000000" }
                    GradientStop { position: 0.45; color: "#14000000" }
                    GradientStop { position: 1.0; color: "#52000000" }
                }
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
                anchors.topMargin: 12
                anchors.horizontalCenter: parent.horizontalCenter
                height: 32
                width: pwInput.text.length > 0 ? Math.max(92, dotsRow.implicitWidth + 32) : 44
                radius: 16
                color: Theme.bg
                border.width: 1
                border.color: pam.messageIsError ? "#EF4444" : Theme.border

                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                SequentialAnimation {
                    id: shakeAnim
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: -10; duration: 50 }
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: 10; duration: 50 }
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: -6; duration: 50 }
                    NumberAnimation { target: lockPill; property: "anchors.horizontalCenterOffset"; to: 0; duration: 50 }
                }

                Text {
                    anchors.centerIn: parent
                    visible: pwInput.text.length === 0
                    text: "󰌾"
                    color: pam.messageIsError ? "#EF4444" : Theme.accent
                    font.family: Theme.monoFont
                    font.pixelSize: 13
                }

                Row {
                    id: dotsRow
                    anchors.centerIn: parent
                    spacing: 6
                    visible: pwInput.text.length > 0
                    Repeater {
                        model: pwInput.text.length
                        Rectangle {
                            width: 6; height: 6; radius: 3
                            color: pam.messageIsError ? "#EF4444" : Theme.text
                        }
                    }
                }
            }

            // Center Date + Huge Frosted Clock
            Column {
                anchors.centerIn: parent
                anchors.verticalCenterOffset: -24
                spacing: -6

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatDate(lockClock.date, "dddd, MMMM d")
                    color: "#D9FFFFFF"
                    font.family: Theme.fontFamily
                    font.pixelSize: 18
                    font.weight: Font.Medium
                    font.letterSpacing: 1
                }

                Text {
                    id: bigClock
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatTime(lockClock.date, "hh:mm")
                    color: "#E8FFFFFF"
                    font.family: Theme.fontFamily
                    font.pixelSize: 158
                    font.weight: Font.Black
                    font.letterSpacing: -4

                    opacity: 0
                    scale: 0.94
                    Component.onCompleted: { opacity = 1; scale = 1.0 }
                    Behavior on opacity { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }
                    Behavior on scale { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }

                    layer.enabled: true
                    layer.effect: MultiEffect {
                        shadowEnabled: true
                        shadowColor: "#55000000"
                        shadowBlur: 0.72
                        shadowVerticalOffset: 8
                    }
                }
            }

            // Bottom-Left Frosted Weather Widget
            Rectangle {
                anchors.left: parent.left; anchors.leftMargin: 28
                anchors.bottom: parent.bottom; anchors.bottomMargin: 28
                width: 248; height: 84; radius: 22
                color: Qt.rgba(Theme.bg.r, Theme.bg.g, Theme.bg.b, 0.72)
                border.width: 1; border.color: Theme.border

                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 18; anchors.rightMargin: 18; spacing: 12
                    Text {
                        text: lockSurface.weatherGlyph(lockSurface.weatherCode)
                        color: Theme.accent
                        font.family: Theme.monoFont
                        font.pixelSize: 34
                        Layout.alignment: Qt.AlignVCenter
                    }
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.alignment: Qt.AlignVCenter; spacing: 1
                        Text {
                            text: lockSurface.weatherTemp + "  " + lockSurface.weatherDesc
                            color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 17; font.weight: Font.Bold
                        }
                        Text {
                            text: "Ludhiana  ·  ↑ " + lockSurface.weatherSunrise + "  ↓ " + lockSurface.weatherSunset
                            color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 10
                            elide: Text.ElideRight; Layout.fillWidth: true
                        }
                    }
                }
            }

            // Bottom-Right Frosted Media Player Widget (shown when MPRIS player active)
            Rectangle {
                visible: lockSurface.activePlayer !== null && (lockSurface.activePlayer.trackTitle || "") !== ""
                anchors.right: parent.right; anchors.rightMargin: 28
                anchors.bottom: parent.bottom; anchors.bottomMargin: 28
                width: 312; height: 84; radius: 22
                color: Qt.rgba(Theme.bg.r, Theme.bg.g, Theme.bg.b, 0.72)
                border.width: 1; border.color: Theme.border

                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14; spacing: 12

                    ClippingRectangle {
                        Layout.preferredWidth: 54; Layout.preferredHeight: 54; radius: 14
                        color: Theme.surface; Layout.alignment: Qt.AlignVCenter
                        Image {
                            anchors.fill: parent
                            source: lockSurface.activePlayer && lockSurface.activePlayer.trackArtUrl ? lockSurface.activePlayer.trackArtUrl : ""
                            fillMode: Image.PreserveAspectCrop; asynchronous: true
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: !lockSurface.activePlayer || !lockSurface.activePlayer.trackArtUrl
                            text: "󰎈"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 22
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true; Layout.alignment: Qt.AlignVCenter; spacing: 2
                        Text {
                            Layout.fillWidth: true
                            text: lockSurface.activePlayer ? (lockSurface.activePlayer.trackTitle || "Unknown") : ""
                            color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; font.weight: Font.Bold
                            elide: Text.ElideRight
                        }
                        Text {
                            Layout.fillWidth: true
                            text: lockSurface.activePlayer ? (lockSurface.activePlayer.trackArtist || "") : ""
                            color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    RowLayout {
                        spacing: 6; Layout.alignment: Qt.AlignVCenter
                        Rectangle {
                            width: 28; height: 28; radius: 14; color: Theme.surface
                            Text { anchors.centerIn: parent; text: "󰒮"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 12 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (lockSurface.activePlayer) lockSurface.activePlayer.previous() }
                        }
                        Rectangle {
                            width: 34; height: 34; radius: 17; color: Theme.accent
                            Text { anchors.centerIn: parent; text: lockSurface.activePlayer && lockSurface.activePlayer.isPlaying ? "󰏤" : "󰐊"; color: Theme.bg; font.family: Theme.monoFont; font.pixelSize: 14 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (lockSurface.activePlayer) lockSurface.activePlayer.togglePlaying() }
                        }
                        Rectangle {
                            width: 28; height: 28; radius: 14; color: Theme.surface
                            Text { anchors.centerIn: parent; text: "󰒭"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 12 }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (lockSurface.activePlayer) lockSurface.activePlayer.next() }
                        }
                    }
                }
            }
        }
    }
}
