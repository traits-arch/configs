import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Mpris
import Quickshell.Services.UPower
import Quickshell.Services.Pipewire
import Quickshell.Services.Notifications

Scope {
    id: barWin
    property var modelData

    // --- Core State ---
    property bool pillMode: false
    property bool focusMode: false
    property bool airplaneMode: false
    property string activeDrawer: "" // "", "control", "media", "launcher", "clipboard", "themes", "wallpapers", "power"
    readonly property bool drawerOpen: activeDrawer !== ""
    property bool barIsHovered: false
    readonly property bool isHovered: barIsHovered && !drawerOpen && osdMode === ""

    onActiveDrawerChanged: {
        collapseTimer.stop()
        if (activeDrawer === "launcher") Qt.callLater(() => launcherInput.forceActiveFocus())
        else if (activeDrawer === "clipboard") Qt.callLater(() => clipInput.forceActiveFocus())
        else if (activeDrawer === "themes") Qt.callLater(() => themeInput.forceActiveFocus())
        else if (activeDrawer === "wallpapers") Qt.callLater(() => wallRoot.forceActiveFocus())
        else if (activeDrawer === "power") Qt.callLater(() => powerRoot.forceActiveFocus())
    }

    // --- Recent Apps Tracking (for Top-Left Hat/App Pill) ---
    property var recentApps: [] // [{ id, name, glyph, entry }]

    function appGlyph(appId) {
        let id = (appId || "").toLowerCase()
        if (id === "") return "󰮤" // Empty triggers custom Fedora Hat Canvas
        if (id.indexOf("firefox") !== -1 || id.indexOf("zen") !== -1) return "󰈹"
        if (id.indexOf("chrom") !== -1 || id.indexOf("brave") !== -1 || id.indexOf("gemini") !== -1) return "󰊯"
        if (id.indexOf("alacritty") !== -1 || id.indexOf("foot") !== -1 || id.indexOf("kitty") !== -1 || id.indexOf("ghostty") !== -1 || id.indexOf("term") !== -1) return "󰆍"
        if (id.indexOf("code") !== -1 || id.indexOf("nvim") !== -1 || id.indexOf("zed") !== -1) return "󰨞"
        if (id.indexOf("spotify") !== -1) return "󰓇"
        if (id.indexOf("vlc") !== -1 || id.indexOf("mpv") !== -1) return "󰕼"
        if (id.indexOf("nautilus") !== -1 || id.indexOf("thunar") !== -1 || id.indexOf("files") !== -1) return "󰉋"
        if (id.indexOf("localsend") !== -1) return "󰒍"
        if (id.indexOf("discord") !== -1 || id.indexOf("vesktop") !== -1) return "󰙯"
        return "󰣆"
    }

    Connections {
        target: NiriService
        function onFocusedAppIdChanged() {
            let fid = NiriService.focusedAppId
            if (!fid || fid === "") return
            let vals = DesktopEntries.applications.values
            let matchedEntry = null
            let matchedName = fid
            for (let i = 0; i < vals.length; i++) {
                let a = vals[i]
                if (!a) continue
                if ((a.id && a.id.toLowerCase().indexOf(fid.toLowerCase()) !== -1) ||
                    a.name.toLowerCase().indexOf(fid.toLowerCase()) !== -1) {
                    matchedEntry = a
                    matchedName = a.name
                    break
                }
            }
            let next = [{ id: fid, name: matchedName, glyph: barWin.appGlyph(fid), entry: matchedEntry }]
            for (let j = 0; j < barWin.recentApps.length && next.length < 4; j++) {
                if (barWin.recentApps[j].id.toLowerCase() !== fid.toLowerCase()) {
                    next.push(barWin.recentApps[j])
                }
            }
            barWin.recentApps = next
        }
    }

    // --- OSD State ---
    property string osdMode: ""
    property real osdValue: 0
    property bool osdMuted: false
    property int brightnessPct: 70
    property bool volumeReady: false

    // --- System Stats ---
    property string uptimeText: "0m"
    property string wifiSsid: "Disconnected"
    property bool wifiEnabled: false
    property bool btEnabled: false
    property string tunedProfile: "balanced"

    // --- Control Center Pages ---
    property int ccPage: 0

    // --- Pomodoro State ---
    property int pomoSeconds: 25 * 60
    property bool pomoRunning: false
    Timer {
        interval: 1000; running: barWin.pomoRunning; repeat: true
        onTriggered: {
            if (barWin.pomoSeconds > 0) barWin.pomoSeconds--
            else barWin.pomoRunning = false
        }
    }
    function formatPomo(sec) {
        let m = Math.floor(sec / 60)
        let s = sec % 60
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

    // --- Power Menu State ---
    property int powerIdx: 2
    readonly property var powerActions: [
        { icon: "󰤄", label: "Suspend",  cmd: "systemctl suspend" },
        { icon: "󰍃", label: "Logout",   cmd: "niri msg action quit --skip-confirmation" },
        { icon: "󰌾", label: "Lock",     cmd: "qs -p /home/xal/.config/quickshell/sane-niri ipc call lockscreen lock" },
        { icon: "󰜉", label: "Reboot",   cmd: "systemctl reboot" },
        { icon: "󰐥", label: "Shutdown", cmd: "systemctl poweroff" }
    ]

    // --- Launcher State ---
    property string launcherQuery: ""
    property int launcherIndex: 0
    property var filteredApps: []

    function updateFilteredApps() {
        let out = []
        let vals = DesktopEntries.applications.values
        let q = barWin.launcherQuery.toLowerCase()
        for (let i = 0; i < vals.length; i++) {
            let a = vals[i]
            if (!a || a.noDisplay) continue
            if (q === "" || a.name.toLowerCase().indexOf(q) !== -1) out.push(a)
        }
        out.sort((a, b) => a.name.localeCompare(b.name))
        barWin.filteredApps = out
        if (barWin.launcherIndex >= out.length) barWin.launcherIndex = Math.max(0, out.length - 1)
    }

    // --- Clipboard State ---
    property var clipItems: []
    property string clipQuery: ""
    property int clipIndex: 0
    property var filteredClips: []

    function updateFilteredClips() {
        let out = []
        let q = barWin.clipQuery.toLowerCase()
        for (let i = 0; i < barWin.clipItems.length; i++) {
            let c = barWin.clipItems[i]
            if (q === "" || c.text.toLowerCase().indexOf(q) !== -1) out.push(c)
        }
        barWin.filteredClips = out
        if (barWin.clipIndex >= out.length) barWin.clipIndex = Math.max(0, out.length - 1)
    }

    // --- Control Center Bottom Swipe ---
    property int ccTab: 0
    property var todos: [
        { text: "Finish Quickshell setup", done: false },
        { text: "Test theme switcher", done: false }
    ]
    function openTodoCount() {
        let n = 0
        for (let i = 0; i < barWin.todos.length; i++) if (!barWin.todos[i].done) n++
        return n
    }

    // --- Calendar + Task Scheduler State ---
    property int mediaSideTab: 0
    property string selectedDateKey: Qt.formatDate(new Date(), "yyyy-MM-dd")
    property var scheduledTasks: ({})

    function tasksForDate(key) { return barWin.scheduledTasks[key] ? barWin.scheduledTasks[key] : [] }
    function addScheduledTask(key, text) {
        if (!text || text.trim() === "") return
        let copy = Object.assign({}, barWin.scheduledTasks)
        let list = copy[key] ? copy[key].slice() : []
        list.push(text.trim())
        copy[key] = list
        barWin.scheduledTasks = copy
    }
    function removeScheduledTask(key, idx) {
        let copy = Object.assign({}, barWin.scheduledTasks)
        if (!copy[key]) return
        let list = copy[key].slice()
        list.splice(idx, 1)
        if (list.length === 0) delete copy[key]
        else copy[key] = list
        barWin.scheduledTasks = copy
    }

    // --- Theme & Wallpaper Picker State ---
    property int pickerIndex: 0
    property string themeQuery: ""
    property var allThemes: [
        { "id": "crimson-katana", "name": "Crimson Katana", "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-0we3m7_1920x1200.png", "surface": "#141416", "border": "#33FFFFFF", "accent": "#E62E2D", "text": "#F4F4F5", "muted": "#71717A" },
        { "id": "slate-rose",     "name": "Slate Rose",     "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-3q5953_1920x1200.png", "surface": "#161822", "border": "#33F08CA7", "accent": "#F08CA7", "text": "#ECEFF4", "muted": "#8189A9" },
        { "id": "magenta-sun",    "name": "Magenta Sun",    "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-6lml66_1920x1200.png", "surface": "#0F1A2B", "border": "#40FF1E6E", "accent": "#FF1E6E", "text": "#F8FAFC", "muted": "#7B93B8" },
        { "id": "mono-wave",      "name": "Mono Wave",      "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-7jwp69_1920x1200.png", "surface": "#18181B", "border": "#2EFFFFFF", "accent": "#E4E4E7", "text": "#FAFAFA", "muted": "#71717A" },
        { "id": "manga-ink",      "name": "Manga Ink",      "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-7jwy3o_1920x1200.png", "surface": "#121212", "border": "#33FFFFFF", "accent": "#FFFFFF", "text": "#F5F5F5", "muted": "#737373" },
        { "id": "void-glow",      "name": "Void Glow",      "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-9orq98_1920x1080.png", "surface": "#101014", "border": "#26FFFFFF", "accent": "#E2E8F0", "text": "#FFFFFF", "muted": "#64748B" },
        { "id": "quasar-gold",    "name": "Quasar Gold",    "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-d82j7g_1920x1200.png", "surface": "#12100E", "border": "#33E2B378", "accent": "#E2B378", "text": "#FAF5EE", "muted": "#8C7A65" },
        { "id": "baroque-bloom",  "name": "Baroque Bloom",  "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-gwdlm7_1920x1200.png", "surface": "#151216", "border": "#33C7A26B", "accent": "#D495A2", "text": "#F2EAE4", "muted": "#8E7F85" },
        { "id": "blood-mask",     "name": "Blood Mask",     "wallpaper": "/home/xal/Downloads/wallpapers/wallhaven-gwmzxe_1920x1200.png", "surface": "#140D0E", "border": "#40C92424", "accent": "#C92424", "text": "#F5ECEC", "muted": "#826868" }
    ]
    property var filteredThemes: []

    function updateFilteredThemes() {
        let out = []
        let q = barWin.themeQuery.toLowerCase()
        for (let i = 0; i < barWin.allThemes.length; i++) {
            let t = barWin.allThemes[i]
            if (q === "" || t.name.toLowerCase().indexOf(q) !== -1) out.push(t)
        }
        barWin.filteredThemes = out
        if (barWin.pickerIndex >= out.length) barWin.pickerIndex = Math.max(0, out.length - 1)
    }

    Component.onCompleted: {
        updateFilteredApps()
        updateFilteredThemes()
        themesLoadProc.running = true
        Qt.callLater(() => { barWin.volumeReady = true })
    }

    Process {
        id: themesLoadProc
        command: ["cat", "/home/xal/.config/quickshell/sane-niri/themes.json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    let parsed = JSON.parse(text)
                    if (Array.isArray(parsed) && parsed.length > 0) {
                        barWin.allThemes = parsed
                        barWin.updateFilteredThemes()
                    }
                } catch (e) {}
            }
        }
    }

    // --- Media State ---
    readonly property var activePlayer: {
        let vals = Mpris.players.values
        if (!vals || vals.length === 0) return null
        for (let i = 0; i < vals.length; i++) if (vals[i].playbackState === MprisPlaybackState.Playing) return vals[i]
        for (let i = 0; i < vals.length; i++) if (vals[i].trackTitle !== "") return vals[i]
        return vals[0]
    }
    readonly property bool hasMedia: activePlayer !== null && (activePlayer.playbackState === MprisPlaybackState.Playing || activePlayer.trackTitle !== "")

    function mediaGlyph() {
        let id = (barWin.activePlayer ? barWin.activePlayer.identity : NiriService.focusedAppId).toLowerCase()
        if (id.indexOf("spotify") !== -1) return "󰓇"
        if (id.indexOf("vlc") !== -1) return "󰕼"
        if (id.indexOf("firefox") !== -1 || id.indexOf("zen") !== -1 || id.indexOf("chrom") !== -1) return "󰈹"
        if (id.indexOf("mpv") !== -1) return "󰐹"
        return "󰎈"
    }

    // --- Audio Tracking ---
    readonly property var defaultSink: Pipewire.defaultAudioSink
    PwObjectTracker { objects: [barWin.defaultSink] }
    readonly property real volumeVal: defaultSink && defaultSink.audio ? defaultSink.audio.volume : 0.5
    readonly property bool volumeMuted: defaultSink && defaultSink.audio ? defaultSink.audio.muted : false

    onVolumeValChanged: {
        if (barWin.volumeReady && !barWin.drawerOpen) {
            barWin.osdMode = "volume"; barWin.osdValue = barWin.volumeVal; barWin.osdMuted = barWin.volumeMuted; osdTimer.restart()
        }
    }
    onVolumeMutedChanged: {
        if (barWin.volumeReady && !barWin.drawerOpen) {
            barWin.osdMode = "volume"; barWin.osdValue = barWin.volumeVal; barWin.osdMuted = barWin.volumeMuted; osdTimer.restart()
        }
    }

    SystemClock { id: clock; precision: SystemClock.Minutes }
    NotificationServer { id: notifServer; bodySupported: true; actionsSupported: false }

    FolderListModel {
        id: wallpaperModel
        folder: "file:///home/xal/Downloads/wallpapers"
        nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp"]
        showDirs: false
    }

    function applyTheme(themeObj) {
        if (!themeObj) return
        Quickshell.execDetached(["sh", "-c", "printf '%s' '" + JSON.stringify(themeObj).replace(/'/g, "'\\''") + "' > /home/xal/.config/quickshell/sane-niri/active-theme.json"])
        if (themeObj.wallpaper) applyWallpaper(themeObj.wallpaper, false)
    }

    function applyWallpaper(path, matchTheme) {
        if (!path) return
        Quickshell.execDetached(["sh", "-c", "pkill swaybg; swaybg -m fill -i \"" + path + "\" &"])
        if (matchTheme) {
            for (let i = 0; i < barWin.allThemes.length; i++) {
                if (barWin.allThemes[i].wallpaper === path) { applyTheme(barWin.allThemes[i]); break }
            }
        }
    }

    function cycleTuned() {
        let profiles = ["balanced", "powersave", "throughput-performance"]
        let idx = profiles.indexOf(barWin.tunedProfile)
        let next = profiles[(idx + 1) % profiles.length]
        barWin.tunedProfile = next
        Quickshell.execDetached(["tuned-adm", "profile", next])
    }

    // --- Clipboard Loader ---
    Process {
        id: clipLoadProc
        command: ["sh", "-c", "cliphist list | head -n 40"]
        stdout: StdioCollector {
            onStreamFinished: {
                let lines = text.split("\n")
                let parsed = []
                for (let i = 0; i < lines.length; i++) {
                    let line = lines[i]
                    let tab = line.indexOf("\t")
                    if (tab === -1) continue
                    let id = line.slice(0, tab).trim()
                    let preview = line.slice(tab + 1).trim()
                    let isImg = preview.indexOf("[[ binary data") === 0 &&
                                (preview.indexOf("png") !== -1 || preview.indexOf("jpg") !== -1 || preview.indexOf("jpeg") !== -1 || preview.indexOf("webp") !== -1)
                    if (isImg) Quickshell.execDetached(["sh", "-c", "[ -f /tmp/qs_clip_" + id + ".png ] || cliphist decode " + id + " > /tmp/qs_clip_" + id + ".png 2>/dev/null"])
                    parsed.push({ id: id, text: preview, isImage: isImg, thumb: isImg ? ("file:///tmp/qs_clip_" + id + ".png") : "" })
                }
                barWin.clipItems = parsed
                barWin.updateFilteredClips()
            }
        }
    }

    Timer { id: osdTimer; interval: 1500; onTriggered: barWin.osdMode = "" }
    Timer {
        id: collapseTimer; interval: 180
        onTriggered: {
            if (!barWin.barIsHovered && (barWin.activeDrawer === "control" || barWin.activeDrawer === "media")) {
                barWin.activeDrawer = ""
            }
        }
    }

    Timer {
        interval: 15000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: { uptimeProc.running = true; wifiProc.running = true; btProc.running = true; brightReadProc.running = true; tunedProc.running = true }
    }

    Process { id: uptimeProc; command: ["sh", "-c", "uptime -p | sed 's/^up //; s/ hours*/h/g; s/ minutes*/m/g; s/ days*/d/g; s/,//g'"]; stdout: StdioCollector { onStreamFinished: { if (text.trim() !== "") barWin.uptimeText = text.trim() } } }
    Process { id: wifiProc; command: ["sh", "-c", "nmcli -t -f active,ssid dev wifi | grep '^yes:' | head -n1 | cut -d: -f2"]; stdout: StdioCollector { onStreamFinished: { let s = text.trim(); barWin.wifiEnabled = s !== ""; barWin.wifiSsid = s !== "" ? s : "Disconnected" } } }
    Process { id: btProc; command: ["sh", "-c", "bluetoothctl show | grep -q 'Powered: yes' && echo on || echo off"]; stdout: StdioCollector { onStreamFinished: barWin.btEnabled = (text.trim() === "on") } }
    Process { id: tunedProc; command: ["sh", "-c", "tuned-adm active 2>/dev/null | awk -F': ' '{print $2}'"]; stdout: StdioCollector { onStreamFinished: { if (text.trim() !== "") barWin.tunedProfile = text.trim() } } }
    Process { id: brightReadProc; command: ["sh", "-c", "brightnessctl -m | cut -d, -f4 | tr -d '%'"]; stdout: StdioCollector { onStreamFinished: { let v = parseInt(text.trim()); if (!isNaN(v)) { barWin.brightnessPct = v; if (barWin.osdMode === "brightness") barWin.osdValue = v / 100.0 } } } }

    // --- IPC Handlers ---
    IpcHandler {
        target: "osd"
        function showVolume() { barWin.osdMode = "volume"; barWin.osdValue = barWin.volumeVal; barWin.osdMuted = barWin.volumeMuted; osdTimer.restart() }
        function showBrightness() { barWin.osdMode = "brightness"; brightReadProc.running = true; barWin.osdValue = barWin.brightnessPct / 100.0; osdTimer.restart() }
    }
    IpcHandler {
        target: "launcher"
        function toggle() {
            if (barWin.activeDrawer === "launcher") barWin.activeDrawer = ""
            else { barWin.launcherQuery = ""; barWin.launcherIndex = 0; barWin.updateFilteredApps(); barWin.activeDrawer = "launcher" }
        }
    }
    IpcHandler {
        target: "clipboard"
        function toggle() {
            if (barWin.activeDrawer === "clipboard") barWin.activeDrawer = ""
            else { barWin.clipQuery = ""; barWin.clipIndex = 0; clipLoadProc.running = true; barWin.activeDrawer = "clipboard" }
        }
    }
    IpcHandler {
        target: "picker"
        function toggleThemes() {
            if (barWin.activeDrawer === "themes") barWin.activeDrawer = ""
            else { barWin.themeQuery = ""; barWin.pickerIndex = 0; barWin.updateFilteredThemes(); barWin.activeDrawer = "themes" }
        }
        function toggleWallpapers() {
            if (barWin.activeDrawer === "wallpapers") barWin.activeDrawer = ""
            else { barWin.pickerIndex = 0; barWin.activeDrawer = "wallpapers" }
        }
    }

    // =========================================================================
    // 1. TOP-LEFT FEDORA HAT / RECENT APPS NOTCH (Same Top Lining, Wider)
    // =========================================================================
    PanelWindow {
        id: appWin
        anchors.top: true; anchors.left: true
        margins.top: 0; margins.left: 12
        implicitWidth: 310; implicitHeight: 46
        exclusiveZone: -1; color: "transparent"

        WlrLayershell.namespace: "sane-apps"
        WlrLayershell.layer: WlrLayer.Top
        mask: Region { item: appContainer }

        Item {
            id: appContainer
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 4 : 0
            anchors.left: parent.left
            width: (appHover.hovered && barWin.recentApps.length > 0 ? Math.min(280, 68 + barWin.recentApps.length * 44) : 56) + (barWin.pillMode ? 0 : 28)
            height: 38
            Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            HoverHandler { id: appHover }

            Shape {
                visible: !barWin.pillMode
                anchors.right: appPill.left; anchors.top: appPill.top
                width: 14; height: 14; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeWidth: 0; fillColor: "#000000"; startX: 0; startY: 0; PathLine { x: 14; y: 0 } PathLine { x: 14; y: 14 } PathArc { x: 0; y: 0; radiusX: 14; radiusY: 14; direction: PathArc.Counterclockwise } }
            }
            Shape {
                visible: !barWin.pillMode
                anchors.left: appPill.right; anchors.top: appPill.top
                width: 14; height: 14; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeWidth: 0; fillColor: "#000000"; startX: 0; startY: 0; PathLine { x: 14; y: 0 } PathArc { x: 0; y: 14; radiusX: 14; radiusY: 14; direction: PathArc.Counterclockwise } PathLine { x: 0; y: 0 } }
            }

            Rectangle {
                id: appPill
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: appHover.hovered && barWin.recentApps.length > 0 ? Math.min(280, 68 + barWin.recentApps.length * 44) : 56
                height: 38
                topLeftRadius: barWin.pillMode ? 19 : 0
                topRightRadius: barWin.pillMode ? 19 : 0
                bottomLeftRadius: 18; bottomRightRadius: 18
                color: "#000000"; clip: true
                Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left; anchors.leftMargin: 15
                    spacing: 10

                    // Custom Monochrome Fedora Hat OR Active App Glyph
                    Item {
                        width: 26; height: 22
                        anchors.verticalCenter: parent.verticalCenter

                        // Crisp Vector Fedora Hat when idle
                        Canvas {
                            anchors.fill: parent
                            visible: barWin.appGlyph(NiriService.focusedAppId) === ""
                            onPaint: {
                                var ctx = getContext("2d")
                                ctx.reset()
                                ctx.fillStyle = "#FFFFFF"
                                // Crown
                                ctx.beginPath()
                                ctx.moveTo(6, 13)
                                ctx.quadraticCurveTo(8, 4, 11.5, 4.5)
                                ctx.lineTo(13, 6)
                                ctx.lineTo(14.5, 4.5)
                                ctx.quadraticCurveTo(18, 4, 20, 13)
                                ctx.closePath()
                                ctx.fill()
                                // Hatband cutout
                                ctx.fillStyle = "#000000"
                                ctx.fillRect(6, 11, 14, 1.8)
                                // Sweeping Brim
                                ctx.fillStyle = "#FFFFFF"
                                ctx.beginPath()
                                ctx.moveTo(1, 14.5)
                                ctx.quadraticCurveTo(13, 18.5, 25, 13.5)
                                ctx.quadraticCurveTo(13, 15.8, 1, 14.5)
                                ctx.closePath()
                                ctx.fill()
                            }
                        }

                        // Focused App Glyph
                        Text {
                            anchors.centerIn: parent
                            visible: barWin.appGlyph(NiriService.focusedAppId) !== ""
                            text: barWin.appGlyph(NiriService.focusedAppId)
                            color: "#FFFFFF"
                            font.family: Theme.monoFont
                            font.pixelSize: 16
                        }
                    }

                    // Sliding Recent 4 Apps on Hover
                    Row {
                        visible: appHover.hovered
                        spacing: 8
                        anchors.verticalCenter: parent.verticalCenter
                        Repeater {
                            model: barWin.recentApps
                            Rectangle {
                                width: 34; height: 26; radius: 13
                                color: "#18181B"
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.glyph !== "" ? modelData.glyph : "󰣆"
                                    color: "#FFFFFF"
                                    font.family: Theme.monoFont
                                    font.pixelSize: 13
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        if (modelData.entry) modelData.entry.execute()
                                        else Quickshell.execDetached(["sh", "-c", modelData.id])
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 2. CENTER DYNAMIC ISLAND / NOTCH WINDOW
    // =========================================================================
    PanelWindow {
        id: centerWin
        anchors.top: true; anchors.left: true; anchors.right: true
        implicitWidth: 760; implicitHeight: 560
        exclusiveZone: barWin.pillMode ? 42 : 38
        color: "transparent"

        WlrLayershell.namespace: "sane-bar"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: barWin.drawerOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        mask: Region { item: notchContainer }

        readonly property int targetW: {
            if (barWin.activeDrawer === "themes" || barWin.activeDrawer === "wallpapers") return 660
            if (barWin.activeDrawer === "media") return 590
            if (barWin.activeDrawer === "power") return 420
            if (barWin.activeDrawer === "launcher" || barWin.activeDrawer === "clipboard") return 430
            if (barWin.activeDrawer === "control") return 460
            if (barWin.osdMode !== "") return 270
            if (barWin.isHovered) return 680
            if (barWin.hasMedia) return 320
            return 280
        }

        readonly property int targetH: {
            if (barWin.activeDrawer === "themes" || barWin.activeDrawer === "wallpapers") return 195
            if (barWin.activeDrawer === "media") return 260
            if (barWin.activeDrawer === "power") return 125
            if (barWin.activeDrawer === "launcher" || barWin.activeDrawer === "clipboard") return 390
            if (barWin.activeDrawer === "control") return 440
            if (barWin.osdMode !== "") return 38
            if (barWin.isHovered) return 76
            return 38
        }

        Item {
            id: notchContainer
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 4 : 0
            anchors.horizontalCenter: parent.horizontalCenter
            width: centerWin.targetW; height: centerWin.targetH

            Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            HoverHandler {
                id: barHover
                onHoveredChanged: {
                    barWin.barIsHovered = hovered
                    if (hovered) collapseTimer.stop()
                    else if (barWin.activeDrawer === "control" || barWin.activeDrawer === "media") collapseTimer.restart()
                }
            }

            Shape {
                visible: !barWin.pillMode
                anchors.right: notchBody.left; anchors.top: notchBody.top
                width: 14; height: 14; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeWidth: 0; fillColor: "#000000"; startX: 0; startY: 0; PathLine { x: 14; y: 0 } PathLine { x: 14; y: 14 } PathArc { x: 0; y: 0; radiusX: 14; radiusY: 14; direction: PathArc.Counterclockwise } }
            }

            Shape {
                visible: !barWin.pillMode
                anchors.left: notchBody.right; anchors.top: notchBody.top
                width: 14; height: 14; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeWidth: 0; fillColor: "#000000"; startX: 0; startY: 0; PathLine { x: 14; y: 0 } PathArc { x: 0; y: 14; radiusX: 14; radiusY: 14; direction: PathArc.Counterclockwise } PathLine { x: 0; y: 0 } }
            }

            Rectangle {
                id: notchBody
                anchors.fill: parent; color: "#000000"; clip: true
                topLeftRadius: barWin.pillMode ? 20 : 0; topRightRadius: barWin.pillMode ? 20 : 0
                bottomLeftRadius: barWin.drawerOpen ? 26 : (barWin.isHovered ? 24 : 18)
                bottomRightRadius: barWin.drawerOpen ? 26 : (barWin.isHovered ? 24 : 18)
                border.width: 0

                // 1. IDLE / HOVERED / MEDIA BAR
                Item {
                    anchors.fill: parent
                    visible: !barWin.drawerOpen && barWin.osdMode === ""
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    // Swipe + Click Handler (replaces blocked DragHandler)
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        preventStealing: true
                        property real startX: 0
                        onPressed: mouse => { startX = mouse.x }
                        onReleased: mouse => {
                            let dx = mouse.x - startX
                            if (barWin.hasMedia && Math.abs(dx) > 24) {
                                if (dx < 0) barWin.activePlayer.next()
                                else barWin.activePlayer.previous()
                                return
                            }
                            if (Math.abs(dx) <= 10) {
                                if (mouse.button === Qt.RightButton) barWin.activeDrawer = "control"
                                else if (barWin.hasMedia) barWin.activeDrawer = "media"
                                else barWin.activeDrawer = "control"
                            }
                        }
                    }

                    WheelHandler {
                        onWheel: event => {
                            if (!barWin.hasMedia) return
                            let d = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y
                            if (d < -30) barWin.activePlayer.next()
                            else if (d > 30) barWin.activePlayer.previous()
                        }
                    }

                    // MEDIA COMPACT VIEW (Strictly Centered Title)
                    Item {
                        anchors.fill: parent
                        anchors.leftMargin: 16; anchors.rightMargin: 16
                        visible: barWin.hasMedia && !barWin.isHovered

                        Row {
                            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                            spacing: 2.5; height: 15
                            Repeater {
                                model: [
                                    { min: 4, max: 13, dur: 420 },
                                    { min: 5, max: 15, dur: 340 },
                                    { min: 4, max: 11, dur: 480 },
                                    { min: 6, max: 14, dur: 380 }
                                ]
                                Rectangle {
                                    width: 2.5; height: modelData.min; radius: 1.5
                                    color: Theme.accent; anchors.bottom: parent.bottom
                                    SequentialAnimation on height {
                                        running: barWin.activePlayer !== null && barWin.activePlayer.playbackState === MprisPlaybackState.Playing
                                        loops: Animation.Infinite
                                        NumberAnimation { to: modelData.max; duration: modelData.dur; easing.type: Easing.InOutSine }
                                        NumberAnimation { to: modelData.min; duration: modelData.dur; easing.type: Easing.InOutSine }
                                    }
                                }
                            }
                        }

                        Text {
                            anchors.centerIn: parent
                            width: parent.width - 76
                            horizontalAlignment: Text.AlignHCenter
                            text: (barWin.activePlayer ? (barWin.activePlayer.trackTitle || "Playing") : "") + (barWin.activePlayer && barWin.activePlayer.trackArtist ? " — " + barWin.activePlayer.trackArtist : "")
                            color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 12; elide: Text.ElideRight
                        }

                        Text {
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                            text: barWin.mediaGlyph(); color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 13
                        }
                    }

                    // STANDARD / HOVERED VIEW
                    Item {
                        anchors.fill: parent
                        anchors.leftMargin: barWin.isHovered ? 24 : 18
                        anchors.rightMargin: barWin.isHovered ? 24 : 18
                        visible: !barWin.hasMedia || barWin.isHovered

                        Column {
                            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; spacing: 5
                            Row {
                                visible: barWin.isHovered; spacing: 6
                                Rectangle { width: 5; height: 5; radius: 2.5; color: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
                                Text { text: barWin.uptimeText; color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11 }
                            }
                            Row {
                                spacing: 5
                                Repeater {
                                    model: NiriService.workspaces.length > 0 ? NiriService.workspaces : [{ id: 1, is_active: true }, { id: 2, is_active: false }, { id: 3, is_active: false }, { id: 4, is_active: false }]
                                    Rectangle {
                                        width: modelData.is_active ? 8 : 5
                                        height: modelData.is_active ? (barWin.isHovered ? 16 : 14) : (barWin.isHovered ? 11 : 10)
                                        radius: 3; anchors.verticalCenter: parent.verticalCenter
                                        color: modelData.is_active ? Theme.accent : "#3F3F46"
                                        Behavior on height { NumberAnimation { duration: 150 } }
                                        Behavior on width { NumberAnimation { duration: 150 } }
                                    }
                                }
                            }
                        }

                        Row {
                            anchors.centerIn: parent; spacing: 8
                            Text {
                                text: Qt.formatTime(clock.date, "hh:mm AP")
                                color: Theme.text; font.family: Theme.fontFamily
                                font.pixelSize: barWin.isHovered ? 30 : 17
                                font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter
                                Behavior on font.pixelSize { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            }
                            Text {
                                visible: barWin.isHovered
                                text: Qt.formatDate(clock.date, "ddd, MMM d")
                                color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter
                            }
                        }

                        Column {
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 5
                            Row {
                                visible: barWin.isHovered; anchors.right: parent.right; spacing: 6
                                Text {
                                    text: barWin.openTodoCount() === 0 ? "All caught up" : (barWin.openTodoCount() + " todo" + (barWin.openTodoCount() > 1 ? "s" : ""))
                                    color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11
                                }
                                Text { text: "󰂚"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 11 }
                            }
                            Row {
                                anchors.right: parent.right; spacing: 8
                                Text {
                                    text: barWin.wifiEnabled ? "󰤨" : "󰤭"
                                    color: barWin.wifiEnabled ? Theme.accent : "#52525B"
                                    font.family: Theme.monoFont; font.pixelSize: 13; anchors.verticalCenter: parent.verticalCenter
                                }
                                Rectangle {
                                    width: 22; height: 11; radius: 4; color: "transparent"
                                    border.width: 1; border.color: "#52525B"; anchors.verticalCenter: parent.verticalCenter
                                    Rectangle {
                                        anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.margins: 2
                                        width: Math.max(3, (parent.width - 4) * (UPower.displayDevice.percentage || 0.8))
                                        radius: 2; color: Theme.accent
                                    }
                                }
                            }
                        }
                    }
                }

                // 2. TRANSIENT OSD
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 16; anchors.rightMargin: 16; spacing: 10
                    visible: barWin.osdMode !== ""
                    Text { text: barWin.osdMode === "volume" ? (barWin.osdMuted ? "󰝟" : "󰕾") : "󰃠"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 14 }
                    Rectangle {
                        Layout.fillWidth: true; height: 6; radius: 3; color: "#27272A"
                        Rectangle { height: parent.height; width: parent.width * Math.max(0, Math.min(1, barWin.osdValue)); radius: 3; color: Theme.accent; Behavior on width { NumberAnimation { duration: 100 } } }
                    }
                    Text { text: Math.round(barWin.osdValue * 100) + "%"; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 11 }
                }

                // 3. MEDIA + CALENDAR & TASK SCHEDULER
                RowLayout {
                    anchors.fill: parent; anchors.margins: 18; spacing: 18
                    visible: barWin.activeDrawer === "media"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    ListView {
                        id: mediaSideList
                        Layout.preferredWidth: 290
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        orientation: ListView.Horizontal
                        snapMode: ListView.SnapOneItem
                        highlightRangeMode: ListView.StrictlyEnforceRange
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true
                        model: 2
                        currentIndex: barWin.mediaSideTab
                        onCurrentIndexChanged: barWin.mediaSideTab = currentIndex

                        WheelHandler {
                            onWheel: event => {
                                let d = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y
                                if (d < -30) mediaSideList.currentIndex = 1
                                else if (d > 30) mediaSideList.currentIndex = 0
                            }
                        }

                        delegate: Item {
                            width: mediaSideList.width
                            height: mediaSideList.height

                            ColumnLayout {
                                anchors.fill: parent; visible: index === 0; spacing: 12
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: "Now Playing"; color: Theme.muted; font.pixelSize: 11 }
                                    Item { Layout.fillWidth: true }
                                    Text { text: "Tasks →"; color: Theme.accent; font.pixelSize: 11; MouseArea { anchors.fill: parent; onClicked: mediaSideList.currentIndex = 1 } }
                                }
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 14
                                    ClippingRectangle {
                                        width: 72; height: 72; radius: 14; color: "#141416"
                                        Image { anchors.fill: parent; source: barWin.activePlayer ? barWin.activePlayer.trackArtUrl : ""; fillMode: Image.PreserveAspectCrop }
                                        Text { anchors.centerIn: parent; visible: !barWin.activePlayer || barWin.activePlayer.trackArtUrl === ""; text: "󰎈"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 20 }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 8
                                        Text { Layout.fillWidth: true; text: barWin.activePlayer ? (barWin.activePlayer.trackTitle || "Nothing playing...") : "Nothing playing..."; color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold; elide: Text.ElideRight }
                                        Row {
                                            spacing: 18
                                            Text { text: "󰒮"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 16; MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.previous() } }
                                            Text { text: barWin.activePlayer && barWin.activePlayer.playbackState === MprisPlaybackState.Playing ? "󰏤" : "󰐊"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 18; MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.togglePlaying() } }
                                            Text { text: "󰒭"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 16; MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.next() } }
                                        }
                                    }
                                }
                                Item { Layout.fillHeight: true }
                            }

                            ColumnLayout {
                                anchors.fill: parent; visible: index === 1; spacing: 8
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: "← Media"; color: Theme.muted; font.pixelSize: 11; MouseArea { anchors.fill: parent; onClicked: mediaSideList.currentIndex = 0 } }
                                    Item { Layout.fillWidth: true }
                                    Text { text: barWin.selectedDateKey; color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; height: 30; radius: 10; color: "#141416"
                                    TextInput {
                                        anchors.fill: parent; anchors.margins: 8; color: Theme.text; font.pixelSize: 11; clip: true
                                        Text { text: "Add task for " + barWin.selectedDateKey + "..."; color: "#52525B"; visible: parent.text.length === 0 }
                                        Keys.onReturnPressed: { barWin.addScheduledTask(barWin.selectedDateKey, text); text = "" }
                                    }
                                }
                                ListView {
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 4
                                    model: barWin.tasksForDate(barWin.selectedDateKey)
                                    delegate: RowLayout {
                                        width: ListView.view.width; spacing: 8
                                        Rectangle { width: 6; height: 6; radius: 3; color: Theme.accent }
                                        Text { Layout.fillWidth: true; text: modelData; color: Theme.text; font.pixelSize: 11; elide: Text.ElideRight }
                                        Text { text: "✕"; color: "#52525B"; font.pixelSize: 10; MouseArea { anchors.fill: parent; onClicked: barWin.removeScheduledTask(barWin.selectedDateKey, index) } }
                                    }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.preferredWidth: 230; Layout.fillHeight: true; spacing: 6
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: Qt.formatDate(clock.date, "MMMM yyyy"); color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold }
                            Item { Layout.fillWidth: true }
                            Text { text: Qt.formatTime(clock.date, "hh:mm AP"); color: Theme.muted; font.pixelSize: 11 }
                        }
                        GridLayout {
                            Layout.fillWidth: true; columns: 7; columnSpacing: 4; rowSpacing: 4
                            Repeater { model: ["M", "T", "W", "T", "F", "S", "S"]; Text { text: modelData; color: Theme.muted; font.pixelSize: 9; Layout.alignment: Qt.AlignCenter } }
                            Repeater {
                                model: 31
                                delegate: Rectangle {
                                    property int dayNum: index + 1
                                    property string dKey: Qt.formatDate(clock.date, "yyyy-MM-") + (dayNum < 10 ? "0" : "") + dayNum
                                    property bool isToday: dayNum === clock.date.getDate()
                                    property bool isSelected: dKey === barWin.selectedDateKey
                                    property bool hasTasks: barWin.tasksForDate(dKey).length > 0
                                    width: 24; height: 24; radius: 12
                                    color: isSelected ? Theme.accent : (isToday ? "#27272A" : "transparent")
                                    Text {
                                        anchors.centerIn: parent; text: dayNum
                                        color: isSelected ? "#000000" : (hasTasks ? Theme.accent : Theme.text)
                                        font.pixelSize: 10; font.weight: (isSelected || hasTasks) ? Font.Bold : Font.Normal
                                    }
                                    Rectangle {
                                        visible: hasTasks && !isSelected; width: 4; height: 4; radius: 2; color: Theme.accent
                                        anchors.bottom: parent.bottom; anchors.bottomMargin: 1; anchors.horizontalCenter: parent.horizontalCenter
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: { barWin.selectedDateKey = dKey; mediaSideList.currentIndex = 1 } }
                                }
                            }
                        }
                    }
                }

                // 4. CONTROL CENTER
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 16; spacing: 12
                    visible: barWin.activeDrawer === "control"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 6
                            ListView {
                                id: ccTileList
                                Layout.fillWidth: true; height: 118; clip: true
                                orientation: ListView.Horizontal
                                snapMode: ListView.SnapOneItem
                                highlightRangeMode: ListView.StrictlyEnforceRange
                                boundsBehavior: Flickable.StopAtBounds
                                model: 2
                                currentIndex: barWin.ccPage
                                onCurrentIndexChanged: barWin.ccPage = currentIndex

                                WheelHandler {
                                    onWheel: event => {
                                        let d = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y
                                        if (d < -30) ccTileList.currentIndex = 1
                                        else if (d > 30) ccTileList.currentIndex = 0
                                    }
                                }

                                delegate: Item {
                                    width: ccTileList.width
                                    height: ccTileList.height

                                    // Page 0
                                    GridLayout {
                                        anchors.fill: parent; visible: index === 0
                                        columns: 2; columnSpacing: 10; rowSpacing: 10

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.wifiEnabled ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰤨"; color: barWin.wifiEnabled ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Wi-Fi"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.wifiSsid; color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight; width: 90 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: { barWin.wifiEnabled = !barWin.wifiEnabled; Quickshell.execDetached(["nmcli", "radio", "wifi", barWin.wifiEnabled ? "on" : "off"]) } }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.focusMode ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰍷"; color: barWin.focusMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Focus"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.focusMode ? "On" : "Off"; color: Theme.muted; font.pixelSize: 10 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: barWin.focusMode = !barWin.focusMode }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.btEnabled ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰂯"; color: barWin.btEnabled ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Bluetooth"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.btEnabled ? "On" : "Off"; color: Theme.muted; font.pixelSize: 10 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: { barWin.btEnabled = !barWin.btEnabled; Quickshell.execDetached(["sh", "-c", barWin.btEnabled ? "rfkill unblock bluetooth && bluetoothctl power on" : "bluetoothctl power off"]) } }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.tunedProfile === "throughput-performance" ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰓅"; color: barWin.tunedProfile === "throughput-performance" ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Power"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.tunedProfile === "throughput-performance" ? "Performance" : (barWin.tunedProfile === "powersave" ? "Powersave" : "Balanced"); color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight; width: 90 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: barWin.cycleTuned() }
                                        }
                                    }

                                    // Page 1
                                    GridLayout {
                                        anchors.fill: parent; visible: index === 1
                                        columns: 2; columnSpacing: 10; rowSpacing: 10

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.pomoRunning ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󱎫"; color: barWin.pomoRunning ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Pomodoro"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.formatPomo(barWin.pomoSeconds); color: barWin.pomoRunning ? Theme.accent : Theme.muted; font.pixelSize: 10 } }
                                            }
                                            MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton; onClicked: mouse => { if (mouse.button === Qt.RightButton) { barWin.pomoRunning = false; barWin.pomoSeconds = 25 * 60 } else barWin.pomoRunning = !barWin.pomoRunning } }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.airplaneMode ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰀝"; color: barWin.airplaneMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Airplane"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.airplaneMode ? "On" : "Off"; color: Theme.muted; font.pixelSize: 10 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: { barWin.airplaneMode = !barWin.airplaneMode; Quickshell.execDetached(["nmcli", "radio", "all", barWin.airplaneMode ? "off" : "on"]); if (barWin.airplaneMode) { barWin.wifiEnabled = false; barWin.btEnabled = false } } }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: barWin.pillMode ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰘖"; color: barWin.pillMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Style"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.pillMode ? "Pill" : "Notch"; color: Theme.muted; font.pixelSize: 10 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: barWin.pillMode = !barWin.pillMode }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true; height: 54; radius: 27; color: "#141416"
                                            RowLayout {
                                                anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                Rectangle { width: 38; height: 38; radius: 19; color: "#27272A"; Text { anchors.centerIn: parent; text: "󰏘"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                Column { Layout.fillWidth: true; Text { text: "Themes"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: "Pick style"; color: Theme.muted; font.pixelSize: 10 } }
                                            }
                                            MouseArea { anchors.fill: parent; onClicked: { barWin.themeQuery = ""; barWin.pickerIndex = 0; barWin.updateFilteredThemes(); barWin.activeDrawer = "themes" } }
                                        }
                                    }
                                }
                            }

                            Row {
                                Layout.alignment: Qt.AlignHCenter; spacing: 6
                                Rectangle { width: barWin.ccPage === 0 ? 14 : 6; height: 5; radius: 2.5; color: barWin.ccPage === 0 ? Theme.accent : "#3F3F46"; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: ccTileList.currentIndex = 0 } }
                                Rectangle { width: barWin.ccPage === 1 ? 14 : 6; height: 5; radius: 2.5; color: barWin.ccPage === 1 ? Theme.accent : "#3F3F46"; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: ccTileList.currentIndex = 1 } }
                            }
                        }

                        Column {
                            spacing: 10; Layout.alignment: Qt.AlignTop
                            Rectangle {
                                width: 54; height: 54; radius: 27; color: "#141416"
                                Text { anchors.centerIn: parent; text: "󰌾"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 16 }
                                MouseArea { anchors.fill: parent; onClicked: barWin.activeDrawer = "power" }
                            }
                            Rectangle {
                                width: 54; height: 54; radius: 27; color: Theme.accent
                                Text { anchors.centerIn: parent; text: "󰒍"; color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 17 }
                                MouseArea { anchors.fill: parent; onClicked: { Quickshell.execDetached(["localsend"]); barWin.activeDrawer = "" } }
                            }
                        }
                    }

                    // Draggable Sound Slider
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 4
                        Text { text: "Sound"; color: Theme.text; font.pixelSize: 11; font.weight: Font.Medium }
                        Rectangle {
                            Layout.fillWidth: true; height: 28; radius: 14; color: "#141416"
                            Rectangle { height: parent.height; radius: 14; color: Theme.accent; width: Math.max(28, parent.width * Math.max(0, Math.min(1, barWin.volumeVal))) }
                            Text { anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter; text: barWin.volumeMuted ? "󰝟" : "󰕾"; color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 13 }
                            Text { anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: Math.round(barWin.volumeVal * 100) + "%"; color: barWin.volumeVal > 0.85 ? "#000000" : Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                            MouseArea {
                                anchors.fill: parent
                                preventStealing: true
                                function applyVol(mx) {
                                    let p = Math.max(0, Math.min(1, mx / width))
                                    if (barWin.defaultSink && barWin.defaultSink.audio) barWin.defaultSink.audio.volume = p
                                    Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", Math.round(p * 100) + "%"])
                                }
                                onPressed: mouse => applyVol(mouse.x)
                                onPositionChanged: mouse => { if (pressed) applyVol(mouse.x) }
                            }
                        }
                    }

                    // Draggable Display Slider
                    ColumnLayout {
                        Layout.fillWidth: true; spacing: 4
                        Text { text: "Display"; color: Theme.text; font.pixelSize: 11; font.weight: Font.Medium }
                        Rectangle {
                            Layout.fillWidth: true; height: 28; radius: 14; color: "#141416"
                            Rectangle { height: parent.height; radius: 14; color: Theme.accent; width: Math.max(28, parent.width * (barWin.brightnessPct / 100.0)) }
                            Text { anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter; text: "󰃠"; color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 13 }
                            Text { anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: barWin.brightnessPct + "%"; color: barWin.brightnessPct > 85 ? "#000000" : Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                            MouseArea {
                                anchors.fill: parent
                                preventStealing: true
                                function applyBri(mx) {
                                    let p = Math.round(Math.max(5, Math.min(100, (mx / width) * 100)))
                                    barWin.brightnessPct = p
                                    Quickshell.execDetached(["brightnessctl", "set", p + "%"])
                                }
                                onPressed: mouse => applyBri(mouse.x)
                                onPositionChanged: mouse => { if (pressed) applyBri(mouse.x) }
                            }
                        }
                    }

                    // Swipeable Todos <-> Notifications
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 18; color: "#0E0E10"; clip: true

                        Row {
                            anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 12; spacing: 6; z: 5
                            Rectangle { width: barWin.ccTab === 0 ? 14 : 6; height: 6; radius: 3; color: barWin.ccTab === 0 ? Theme.accent : "#3F3F46"; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: ccBottomList.currentIndex = 0 } }
                            Rectangle { width: barWin.ccTab === 1 ? 14 : 6; height: 6; radius: 3; color: barWin.ccTab === 1 ? Theme.accent : "#3F3F46"; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: ccBottomList.currentIndex = 1 } }
                        }

                        ListView {
                            id: ccBottomList
                            anchors.fill: parent; anchors.margins: 12
                            orientation: ListView.Horizontal
                            snapMode: ListView.SnapOneItem
                            highlightRangeMode: ListView.StrictlyEnforceRange
                            boundsBehavior: Flickable.StopAtBounds
                            clip: true
                            model: 2
                            currentIndex: barWin.ccTab
                            onCurrentIndexChanged: barWin.ccTab = currentIndex

                            WheelHandler {
                                onWheel: event => {
                                    let d = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y
                                    if (d < -30) ccBottomList.currentIndex = 1
                                    else if (d > 30) ccBottomList.currentIndex = 0
                                }
                            }

                            delegate: Item {
                                width: ccBottomList.width
                                height: ccBottomList.height

                                ColumnLayout {
                                    anchors.fill: parent; visible: index === 0; spacing: 6
                                    Text { text: "Todos"; color: Theme.muted; font.pixelSize: 11; font.weight: Font.Medium }
                                    TextInput {
                                        Layout.fillWidth: true; color: Theme.text; font.pixelSize: 11; clip: true
                                        Text { text: "Add a todo & press Enter..."; color: "#52525B"; visible: parent.text.length === 0 }
                                        Keys.onReturnPressed: { if (text.trim() !== "") { let copy = barWin.todos.slice(); copy.push({ text: text.trim(), done: false }); barWin.todos = copy; text = "" } }
                                    }
                                    ListView {
                                        Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 4; model: barWin.todos
                                        delegate: RowLayout {
                                            width: ListView.view.width; spacing: 8
                                            Text {
                                                text: modelData.done ? "󰄲" : "󰄱"; color: modelData.done ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13
                                                MouseArea { anchors.fill: parent; onClicked: { let copy = barWin.todos.slice(); copy[index] = { text: copy[index].text, done: !copy[index].done }; barWin.todos = copy } }
                                            }
                                            Text { Layout.fillWidth: true; text: modelData.text; color: modelData.done ? Theme.muted : Theme.text; font.strikeout: modelData.done; font.pixelSize: 11; elide: Text.ElideRight }
                                            Text { text: "✕"; color: "#52525B"; font.pixelSize: 10; MouseArea { anchors.fill: parent; onClicked: { let copy = barWin.todos.slice(); copy.splice(index, 1); barWin.todos = copy } } }
                                        }
                                    }
                                }

                                ColumnLayout {
                                    anchors.fill: parent; visible: index === 1; spacing: 6
                                    Text { text: "Notifications"; color: Theme.muted; font.pixelSize: 11; font.weight: Font.Medium }
                                    Item {
                                        Layout.fillWidth: true; Layout.fillHeight: true
                                        Text { anchors.centerIn: parent; visible: notifServer.trackedNotifications.values.length === 0; text: "No notifications"; color: Theme.muted; font.pixelSize: 11 }
                                        ListView {
                                            anchors.fill: parent; clip: true; spacing: 4; model: notifServer.trackedNotifications
                                            delegate: RowLayout { width: ListView.view.width; Text { Layout.fillWidth: true; text: (modelData.appName ? modelData.appName + ": " : "") + modelData.summary; color: Theme.text; font.pixelSize: 11; elide: Text.ElideRight } }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 5. LOCK / POWER MENU
                ColumnLayout {
                    id: powerRoot
                    anchors.fill: parent; anchors.margins: 14; spacing: 8
                    visible: barWin.activeDrawer === "power"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }
                    Keys.onLeftPressed: barWin.powerIdx = Math.max(0, barWin.powerIdx - 1)
                    Keys.onRightPressed: barWin.powerIdx = Math.min(barWin.powerActions.length - 1, barWin.powerIdx + 1)
                    Keys.onReturnPressed: { let cmd = barWin.powerActions[barWin.powerIdx].cmd; barWin.activeDrawer = ""; Quickshell.execDetached(["sh", "-c", cmd]) }
                    Keys.onEscapePressed: barWin.activeDrawer = ""

                    Text { Layout.alignment: Qt.AlignHCenter; text: "Up " + barWin.uptimeText; color: Theme.muted; font.pixelSize: 11 }
                    RowLayout {
                        Layout.alignment: Qt.AlignHCenter; spacing: 14
                        Repeater {
                            model: barWin.powerActions
                            Column {
                                spacing: 5
                                Rectangle {
                                    width: 44; height: 44; radius: 22; color: index === barWin.powerIdx ? Theme.accent : "#18181B"
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Text { anchors.centerIn: parent; text: modelData.icon; color: index === barWin.powerIdx ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 16 }
                                    MouseArea { anchors.fill: parent; hoverEnabled: true; onEntered: barWin.powerIdx = index; onClicked: { barWin.activeDrawer = ""; Quickshell.execDetached(["sh", "-c", modelData.cmd]) } }
                                }
                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.label; color: index === barWin.powerIdx ? Theme.text : Theme.muted; font.pixelSize: 10 }
                            }
                        }
                    }
                }

                // 6. APP LAUNCHER
                Item {
                    anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "launcher"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 150 } }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        Rectangle {
                            Layout.fillWidth: true; height: 38; radius: 12; color: "#141416"
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                Text { text: "󰍉"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                                TextInput {
                                    id: launcherInput; Layout.fillWidth: true; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; clip: true
                                    onTextChanged: { barWin.launcherQuery = text; barWin.launcherIndex = 0; barWin.updateFilteredApps() }
                                    Text { text: "Search..."; color: Theme.muted; visible: parent.text.length === 0 }
                                    Keys.onUpPressed: { barWin.launcherIndex = Math.max(0, barWin.launcherIndex - 1); launcherList.positionViewAtIndex(barWin.launcherIndex, ListView.Contain) }
                                    Keys.onDownPressed: { barWin.launcherIndex = Math.min(barWin.filteredApps.length - 1, barWin.launcherIndex + 1); launcherList.positionViewAtIndex(barWin.launcherIndex, ListView.Contain) }
                                    Keys.onReturnPressed: { if (barWin.filteredApps[barWin.launcherIndex]) { barWin.filteredApps[barWin.launcherIndex].execute(); barWin.activeDrawer = "" } }
                                    Keys.onEscapePressed: barWin.activeDrawer = ""
                                }
                            }
                        }
                        ListView {
                            id: launcherList; Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 4
                            model: barWin.filteredApps; currentIndex: barWin.launcherIndex
                            delegate: Rectangle {
                                width: ListView.view.width; height: 42; radius: 10; color: index === barWin.launcherIndex ? "#1C1C20" : "transparent"
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: 12; anchors.right: parent.right; anchors.rightMargin: 12
                                    Text { text: modelData.name; color: Theme.text; font.pixelSize: 13; font.weight: Font.Medium; elide: Text.ElideRight; width: parent.width }
                                    Text { visible: modelData.comment !== ""; text: modelData.comment; color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight; width: parent.width }
                                }
                                MouseArea { anchors.fill: parent; onClicked: { modelData.execute(); barWin.activeDrawer = "" } }
                            }
                        }
                    }
                }

                // 7. CLIPBOARD HISTORY
                Item {
                    anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "clipboard"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 150 } }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        Rectangle {
                            Layout.fillWidth: true; height: 38; radius: 12; color: "#141416"
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                Text { text: "󰅌"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                                TextInput {
                                    id: clipInput; Layout.fillWidth: true; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; clip: true
                                    onTextChanged: { barWin.clipQuery = text; barWin.clipIndex = 0; barWin.updateFilteredClips() }
                                    Text { text: "Search clipboard..."; color: Theme.muted; visible: parent.text.length === 0 }
                                    Keys.onUpPressed: { barWin.clipIndex = Math.max(0, barWin.clipIndex - 1); clipList.positionViewAtIndex(barWin.clipIndex, ListView.Contain) }
                                    Keys.onDownPressed: { barWin.clipIndex = Math.min(barWin.filteredClips.length - 1, barWin.clipIndex + 1); clipList.positionViewAtIndex(barWin.clipIndex, ListView.Contain) }
                                    Keys.onReturnPressed: { let item = barWin.filteredClips[barWin.clipIndex]; if (item) { Quickshell.execDetached(["sh", "-c", "cliphist decode " + item.id + " | wl-copy"]); barWin.activeDrawer = "" } }
                                    Keys.onEscapePressed: barWin.activeDrawer = ""
                                }
                            }
                        }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            Text { anchors.centerIn: parent; visible: barWin.filteredClips.length === 0; text: "Clipboard is empty"; color: Theme.muted; font.pixelSize: 12 }
                            ListView {
                                id: clipList; anchors.fill: parent; clip: true; spacing: 4
                                model: barWin.filteredClips; currentIndex: barWin.clipIndex
                                delegate: Rectangle {
                                    width: ListView.view.width; height: modelData.isImage ? 56 : 38; radius: 10; color: index === barWin.clipIndex ? "#1C1C20" : "transparent"
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 10
                                        ClippingRectangle { visible: modelData.isImage; width: 44; height: 44; radius: 8; color: "#111113"; Image { anchors.fill: parent; source: modelData.thumb; fillMode: Image.PreserveAspectCrop; asynchronous: true } }
                                        Text { Layout.fillWidth: true; text: modelData.isImage ? "Image (" + modelData.id + ")" : modelData.text; color: Theme.text; font.pixelSize: 12; elide: Text.ElideRight }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: { Quickshell.execDetached(["sh", "-c", "cliphist decode " + modelData.id + " | wl-copy"]); barWin.activeDrawer = "" } }
                                }
                            }
                        }
                    }
                }

                // 8. THEME PICKER
                Item {
                    anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "themes"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 150 } }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 12
                        RowLayout {
                            Layout.fillWidth: true; spacing: 8
                            Text { text: "󰍉"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                            TextInput {
                                id: themeInput; Layout.fillWidth: true; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; clip: true
                                onTextChanged: { barWin.themeQuery = text; barWin.pickerIndex = 0; barWin.updateFilteredThemes() }
                                Text { text: "Search themes..."; color: Theme.muted; visible: parent.text.length === 0 }
                                Keys.onLeftPressed: { barWin.pickerIndex = Math.max(0, barWin.pickerIndex - 1); themeList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                                Keys.onRightPressed: { barWin.pickerIndex = Math.min(barWin.filteredThemes.length - 1, barWin.pickerIndex + 1); themeList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                                Keys.onReturnPressed: { barWin.applyTheme(barWin.filteredThemes[barWin.pickerIndex]); barWin.activeDrawer = "" }
                                Keys.onEscapePressed: barWin.activeDrawer = ""
                            }
                            Text { text: barWin.filteredThemes.length > 0 ? ((barWin.pickerIndex + 1) + "/" + barWin.filteredThemes.length) : "0/0"; color: Theme.muted; font.pixelSize: 11 }
                        }
                        ListView {
                            id: themeList; Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: barWin.filteredThemes; currentIndex: barWin.pickerIndex
                            delegate: Rectangle {
                                width: 140; height: 92; radius: 12; color: "#141416"
                                border.width: index === barWin.pickerIndex ? 2 : 0; border.color: modelData.accent
                                Column {
                                    anchors.centerIn: parent; spacing: 10
                                    Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 5; Repeater { model: [modelData.surface, modelData.border, modelData.accent, modelData.text, modelData.muted]; Rectangle { width: 12; height: 12; radius: 6; color: modelData } } }
                                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.name; color: Theme.text; font.pixelSize: 11 }
                                }
                                MouseArea { anchors.fill: parent; onClicked: { barWin.pickerIndex = index; barWin.applyTheme(modelData); barWin.activeDrawer = "" } }
                            }
                        }
                        Text { Layout.alignment: Qt.AlignRight; text: "Enter to apply"; color: Theme.muted; font.pixelSize: 10 }
                    }
                }

                // 9. WALLPAPER PICKER
                Item {
                    id: wallRoot; anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "wallpapers"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 150 } }
                    Keys.onLeftPressed: { barWin.pickerIndex = Math.max(0, barWin.pickerIndex - 1); wallList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    Keys.onRightPressed: { barWin.pickerIndex = Math.min(wallpaperModel.count - 1, barWin.pickerIndex + 1); wallList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    Keys.onReturnPressed: { barWin.applyWallpaper(wallpaperModel.get(barWin.pickerIndex, "filePath"), true); barWin.activeDrawer = "" }
                    Keys.onEscapePressed: barWin.activeDrawer = ""
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        RowLayout { Layout.fillWidth: true; Text { text: "Wallpaper"; color: Theme.text; font.pixelSize: 14; font.weight: Font.DemiBold } Item { Layout.fillWidth: true } Text { text: "swaybg"; color: Theme.muted; font.pixelSize: 11 } }
                        ListView {
                            id: wallList; Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: wallpaperModel; currentIndex: barWin.pickerIndex
                            delegate: ClippingRectangle {
                                width: 170; height: 98; radius: 12; border.width: index === barWin.pickerIndex ? 2 : 0; border.color: Theme.accent
                                Image { anchors.fill: parent; source: fileUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                MouseArea { anchors.fill: parent; onClicked: { barWin.pickerIndex = index; barWin.applyWallpaper(filePath, true); barWin.activeDrawer = "" } }
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: wallpaperModel.count > 0 ? wallpaperModel.get(barWin.pickerIndex, "fileName") : ""; color: Theme.muted; font.pixelSize: 11 }
                            Item { Layout.fillWidth: true }
                            Text { text: wallpaperModel.count > 0 ? ((barWin.pickerIndex + 1) + "/" + wallpaperModel.count + "   Enter to apply") : "0/0"; color: Theme.muted; font.pixelSize: 10 }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 3. TOP-RIGHT VOLUME + CPU + RAM NOTCH (Same Top Lining)
    // =========================================================================
    PanelWindow {
        id: sysWin
        anchors.top: true; anchors.right: true
        margins.top: 0; margins.right: 12
        implicitWidth: 460; implicitHeight: 205
        exclusiveZone: -1; color: "transparent"

        WlrLayershell.namespace: "sane-sysmon"
        WlrLayershell.layer: WlrLayer.Top
        mask: Region { item: sysContainer }

        property int totalCpuPct: 0
        property int ramPct: 0
        property var coreUsages: []
        property var topMemApps: []
        property var prevCpuStats: ({})

        Timer {
            interval: sysHover.hovered ? 1200 : 2500
            running: true; repeat: true; triggeredOnStart: true
            onTriggered: sysStatProc.running = true
        }

        Process {
            id: sysStatProc
            command: ["sh", "-c", "grep '^cpu' /proc/stat; echo '---RAM---'; free -m | awk '/Mem:/ {printf \"%d\", $3*100/$2}'; echo ''; echo '---TOP---'; ps -eo comm,rss --sort=-rss --no-headers | head -n 4"]
            stdout: StdioCollector {
                onStreamFinished: {
                    let parts = text.split("---RAM---")
                    if (parts.length < 2) return
                    let cpuLines = parts[0].trim().split("\n")
                    let rest = parts[1].split("---TOP---")
                    sysWin.ramPct = parseInt(rest[0].trim()) || 0

                    let cores = []
                    let nextPrev = {}
                    for (let i = 0; i < cpuLines.length; i++) {
                        let cols = cpuLines[i].trim().split(/\s+/)
                        let name = cols[0]
                        let total = (parseInt(cols[1])||0) + (parseInt(cols[2])||0) + (parseInt(cols[3])||0) + (parseInt(cols[4])||0) + (parseInt(cols[5])||0) + (parseInt(cols[6])||0) + (parseInt(cols[7])||0)
                        let active = total - (parseInt(cols[4])||0) - (parseInt(cols[5])||0)
                        let pct = 0
                        if (sysWin.prevCpuStats[name]) {
                            let dt = total - sysWin.prevCpuStats[name].t
                            let da = active - sysWin.prevCpuStats[name].a
                            if (dt > 0) pct = Math.round((da * 100) / dt)
                        }
                        nextPrev[name] = { t: total, a: active }
                        if (name === "cpu") sysWin.totalCpuPct = pct
                        else cores.push({ name: name.replace("cpu", "C"), pct: pct })
                    }
                    sysWin.prevCpuStats = nextPrev
                    sysWin.coreUsages = cores

                    if (rest.length > 1) {
                        let appLines = rest[1].trim().split("\n")
                        let apps = []
                        for (let j = 0; j < appLines.length; j++) {
                            let c = appLines[j].trim().split(/\s+/)
                            if (c.length >= 2) apps.push({ name: c[0], mb: Math.round((parseInt(c[1]) || 0) / 1024) })
                        }
                        sysWin.topMemApps = apps
                    }
                }
            }
        }

        Item {
            id: sysContainer
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 4 : 0
            anchors.right: parent.right
            width: (sysHover.hovered ? 420 : 238) + (barWin.pillMode ? 0 : 28)
            height: sysHover.hovered ? 175 : 38
            Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            HoverHandler { id: sysHover }

            Shape {
                visible: !barWin.pillMode
                anchors.right: sysPill.left; anchors.top: sysPill.top
                width: 14; height: 14; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeWidth: 0; fillColor: "#000000"; startX: 0; startY: 0; PathLine { x: 14; y: 0 } PathLine { x: 14; y: 14 } PathArc { x: 0; y: 0; radiusX: 14; radiusY: 14; direction: PathArc.Counterclockwise } }
            }
            Shape {
                visible: !barWin.pillMode
                anchors.left: sysPill.right; anchors.top: sysPill.top
                width: 14; height: 14; preferredRendererType: Shape.CurveRenderer
                ShapePath { strokeWidth: 0; fillColor: "#000000"; startX: 0; startY: 0; PathLine { x: 14; y: 0 } PathArc { x: 0; y: 14; radiusX: 14; radiusY: 14; direction: PathArc.Counterclockwise } PathLine { x: 0; y: 0 } }
            }

            Rectangle {
                id: sysPill
                anchors.top: parent.top
                anchors.horizontalCenter: parent.horizontalCenter
                width: sysHover.hovered ? 420 : 238
                height: sysHover.hovered ? 175 : 38
                topLeftRadius: barWin.pillMode ? 19 : 0
                topRightRadius: barWin.pillMode ? 19 : 0
                bottomLeftRadius: 18; bottomRightRadius: 18
                color: "#000000"; clip: true
                Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

                // Compact Idle View: VOL + CPU + RAM in the same box
                Row {
                    anchors.centerIn: parent; spacing: 12; visible: !sysHover.hovered

                    // Volume module (click to mute, scroll to adjust)
                    Row {
                        spacing: 4
                        Text { text: barWin.volumeMuted ? "󰝟" : "󰕾"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
                        Text { text: Math.round(barWin.volumeVal * 100) + "%"; color: Theme.text; font.pixelSize: 12; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
                        }
                        WheelHandler {
                            onWheel: event => {
                                let step = event.angleDelta.y > 0 ? "5%+" : "5%-"
                                Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", step])
                            }
                        }
                    }

                    Row { spacing: 4; Text { text: "CPU"; color: Theme.muted; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter } Text { text: sysWin.totalCpuPct + "%"; color: Theme.text; font.pixelSize: 12; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter } }
                    Row { spacing: 4; Text { text: "RAM"; color: Theme.muted; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter } Text { text: sysWin.ramPct + "%"; color: Theme.text; font.pixelSize: 12; font.weight: Font.Bold; anchors.verticalCenter: parent.verticalCenter } }
                }

                // Expanded Split View
                RowLayout {
                    anchors.fill: parent; anchors.margins: 14; spacing: 14
                    visible: sysHover.hovered; opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    ColumnLayout {
                        Layout.fillWidth: true; Layout.fillHeight: true; spacing: 6
                        Text { text: "CPU Cores (" + sysWin.totalCpuPct + "%)"; color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold }
                        GridView {
                            Layout.fillWidth: true; Layout.fillHeight: true; cellWidth: 90; cellHeight: 20; clip: true
                            model: sysWin.coreUsages
                            delegate: RowLayout {
                                width: 84; height: 18; spacing: 4
                                Text { text: modelData.name; color: Theme.muted; font.pixelSize: 10; Layout.preferredWidth: 20 }
                                Rectangle { Layout.fillWidth: true; height: 5; radius: 2.5; color: "#1E1E22"; Rectangle { height: parent.height; radius: 2.5; color: Theme.accent; width: parent.width * Math.min(1, modelData.pct / 100.0) } }
                                Text { text: modelData.pct + "%"; color: Theme.text; font.pixelSize: 9; Layout.preferredWidth: 24; horizontalAlignment: Text.AlignRight }
                            }
                        }
                    }

                    Rectangle { width: 1; Layout.fillHeight: true; color: "#27272A" }

                    ColumnLayout {
                        Layout.preferredWidth: 170; Layout.fillHeight: true; spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Memory (" + sysWin.ramPct + "%)"; color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold }
                            Item { Layout.fillWidth: true }
                            Text { text: (barWin.volumeMuted ? "󰝟 " : "󰕾 ") + Math.round(barWin.volumeVal * 100) + "%"; color: Theme.text; font.pixelSize: 10 }
                        }
                        Repeater {
                            model: sysWin.topMemApps
                            RowLayout {
                                Layout.fillWidth: true
                                Text { Layout.fillWidth: true; text: modelData.name; color: Theme.text; font.pixelSize: 11; elide: Text.ElideRight }
                                Text { text: modelData.mb + " MB"; color: Theme.muted; font.pixelSize: 10 }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }
}

