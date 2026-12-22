import QtQuick
import QtQuick.Layouts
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
    property bool hotspotEnabled: false
    property string activeDrawer: "" // "", "control", "media", "calendar", "pomodoro", "launcher", "clipboard", "themes", "wallpapers", "power"
    readonly property bool drawerOpen: activeDrawer !== ""
    property bool barIsHovered: false
    property bool forceHoverMenu: false
    readonly property bool isHovered: ((barIsHovered && (!barWin.hasMedia || barWin.focusMode)) || forceHoverMenu) && !drawerOpen && osdMode === "" && activeNotif === null
    readonly property bool isMediaHovered: barIsHovered && barWin.hasMedia && !barWin.focusMode && !drawerOpen && osdMode === "" && activeNotif === null && !forceHoverMenu
    property bool hoverShowNotifCount: false
    property bool isFullscreen: false
    property string connectingWifiSsid: ""
    property string failedWifiSsid: ""
    property string connectingBtMac: ""
    property string failedBtMac: ""
    property string btTargetAction: "connect"
    property string osdText: ""
    property bool osdIsCharging: false
    property var lastUsbSet: null
    property bool lastPowerCharging: false
    property bool powerWatchReady: false
    property int lastKbdBri: -1
    property bool trackSwipeLocked: false
    property bool weekScrollLocked: false
    property bool appNavActive: false
    property int selectedAppIdx: 0

    function formatClock12(d) {
        if (!d) return ""
        return Qt.formatTime(d, "h:mm ap").replace(/\s*(am|pm)$/i, "")
    }

    function handleTrackSwipe(dx) {
        // Track swipe replaced by hover prev/next buttons on the media island
    }

    onIsHoveredChanged: {
        if (isHovered) {
            barWin.hoverShowNotifCount = false
            hoverInfoSwapTimer.restart()
        } else {
            hoverInfoSwapTimer.stop()
            barWin.hoverShowNotifCount = false
        }
    }

    onActiveDrawerChanged: {
        collapseTimer.stop()
        if (activeDrawer !== "") barWin.forceHoverMenu = false
        if (activeDrawer === "" || activeDrawer === "calendar" || activeDrawer === "media") {
            barWin.weekOffset = 0
            barWin.calMonthOffset = 0
            barWin.selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd")
        }
        if (activeDrawer !== "control") barWin.ccSubPage = ""
        if (activeDrawer !== "launcher") {
            barWin.launcherQuery = ""
            barWin.launcherIndex = 0
            if (launcherInput.text !== "") launcherInput.text = ""
        }
        if (activeDrawer === "launcher") Qt.callLater(() => launcherInput.forceActiveFocus())
        else if (activeDrawer === "clipboard") Qt.callLater(() => clipInput.forceActiveFocus())
        else if (activeDrawer === "themes") Qt.callLater(() => themeInput.forceActiveFocus())
        else if (activeDrawer === "wallpapers") Qt.callLater(() => wallRoot.forceActiveFocus())
        else if (activeDrawer === "power") Qt.callLater(() => powerRoot.forceActiveFocus())
        else if (activeDrawer === "calendar") Qt.callLater(() => calRoot.forceActiveFocus())
    }

    // --- Recent Apps Tracking (Top-Left Always-Open Bar) ---
    property var recentApps: [] // [{ id, name, glyph, entry }]
    property int hoveredAppIdx: -1

    function appGlyph(appId) {
        let id = (appId || "").toLowerCase()
        if (id === "") return "󰮤"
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

    function focusAppSession(appItem) {
        if (!appItem) return
        let idEsc = appItem.id.toLowerCase().replace(/"/g, "")
        let fallbackCmd = appItem.entry ? "" : appItem.id
        let script = "wid=$(niri msg -j windows 2>/dev/null | python3 -c 'import sys,json; q=\"" + idEsc + "\"; ws=json.load(sys.stdin); m=[w for w in ws if q in (w.get(\"app_id\") or \"\").lower()]; print(m[-1][\"id\"] if m else \"\")'); if [ -n \"$wid\" ]; then niri msg action focus-window --id \"$wid\"; else exit 1; fi"
        Quickshell.execDetached(["sh", "-c", script + (fallbackCmd !== "" ? (" || " + fallbackCmd + " &") : "")])
        if (appItem.entry) {
            appFocusCheck.targetEntry = appItem.entry
            appFocusCheck.command = ["sh", "-c", "niri msg -j windows 2>/dev/null | python3 -c 'import sys,json; q=\"" + idEsc + "\"; ws=json.load(sys.stdin); m=[w for w in ws if q in (w.get(\"app_id\") or \"\").lower()]; print(m[-1][\"id\"] if m else \"\")'"]
            appFocusCheck.running = true
        }
    }

    function launchAppInstance(appItem) {
        if (!appItem) return
        if (appItem.entry) appItem.entry.execute()
        else Quickshell.execDetached(["sh", "-c", appItem.id + " &"])
    }

    function closeInactiveOrSingleApp(appItem) {
        if (!appItem) return
        let idEsc = appItem.id.toLowerCase().replace(/"/g, "")
        // Close an unfocused instance if >1 open; otherwise close the single open instance
        let py = "import sys,json; q='" + idEsc + "'; ws=json.load(sys.stdin); m=[w for w in ws if q in (w.get('app_id') or '').lower()]; inact=[w for w in m if not w.get('is_focused')]; print(inact[0]['id'] if inact else (m[0]['id'] if m else ''))"
        Quickshell.execDetached(["sh", "-c", "wid=$(niri msg -j windows 2>/dev/null | python3 -c \"" + py + "\"); [ -n \"$wid\" ] && niri msg action close-window --id \"$wid\""])
    }

    Process {
        id: appFocusCheck
        property var targetEntry: null
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() === "" && appFocusCheck.targetEntry) {
                    appFocusCheck.targetEntry.execute()
                }
            }
        }
    }

    Connections {
        target: NiriService
        function onFocusedAppIdChanged() {
            fsCheckProc.running = true
            let fid = NiriService.focusedAppId
            if (!fid || fid === "") return
            let vals = DesktopEntries.applications.values
            let matchedEntry = null
            let matchedName = fid
            let lowFid = fid.toLowerCase()
            for (let i = 0; i < vals.length; i++) {
                let a = vals[i]
                if (!a) continue
                if ((a.id && a.id.toLowerCase().indexOf(lowFid) !== -1) ||
                    a.name.toLowerCase().indexOf(lowFid) !== -1) {
                    matchedEntry = a
                    matchedName = a.name
                    break
                }
            }
            let next = [{ id: fid, name: matchedName, glyph: barWin.appGlyph(fid), entry: matchedEntry }]
            for (let j = 0; j < barWin.recentApps.length && next.length < 4; j++) {
                if (barWin.recentApps[j].id.toLowerCase() !== lowFid) next.push(barWin.recentApps[j])
            }
            barWin.recentApps = next
        }
    }

    // --- OSD & Dynamic Audio Device State ---
    property string osdMode: "" // "", "volume", "mic", "brightness"
    property real osdValue: 0
    property bool osdMuted: false
    property int brightnessPct: 70
    property bool volumeReady: false
    property string audioOutputType: "speaker" // "speaker", "headphones", "bluetooth"
    property var audioSinks: [] // [{ name, desc, active, type }]

    function audioDeviceGlyph(muted) {
        if (muted) return "󰝟"
        if (barWin.audioOutputType === "bluetooth") return "󰂰"
        if (barWin.audioOutputType === "headphones") return "󰋋"
        return "󰕾"
    }

    Process {
        id: audioSinksProc
        command: ["python3", "-c", "import subprocess, json\ntry:\n def_sink = subprocess.check_output(['pactl', 'get-default-sink'], text=True).strip()\n data = json.loads(subprocess.check_output(['pactl', '-f', 'json', 'list', 'sinks']))\n for s in data:\n  name = s.get('name', '')\n  desc = s.get('description', name)\n  port = (s.get('active_port') or '').lower()\n  low = (name + ' ' + desc + ' ' + port).lower()\n  kind = 'bluetooth' if 'bluez' in low else ('headphones' if ('headphone' in low or 'headset' in low) else 'speaker')\n  act = 1 if name == def_sink else 0\n  print(f'{act}|{kind}|{name}|{desc}')\nexcept Exception:\n pass"]
        stdout: StdioCollector {
            onStreamFinished: {
                let lines = text.trim().split("\n")
                let list = []
                for (let i = 0; i < lines.length; i++) {
                    let p = lines[i].split("|")
                    if (p.length < 4 || !p[2]) continue
                    let act = p[0].trim() === "1"
                    let kind = p[1].trim()
                    if (act) barWin.audioOutputType = kind
                    list.push({ active: act, type: kind, name: p[2].trim(), desc: p.slice(3).join("|").trim() })
                }
                barWin.audioSinks = list
            }
        }
    }

    // --- System Stats & Network/BT Lists ---
    property string uptimeText: "0m"
    property string wifiSsid: "Disconnected"
    property bool wifiEnabled: false
    property bool btEnabled: false
    property string btConnectedName: ""
    property string tunedProfile: "balanced"
    property var wifiNetworks: []
    property var btDevices: []

    // --- Control Center Pages & Subpages ---
    property int ccPage: 0
    property string ccSubPage: "" // "", "wifi", "bt", "audio"

    // --- Pomodoro & Focus Stats State ---
    property string pomoPhase: "focus" // "focus", "short", "long"
    property int pomoFocusMins: 25
    property int pomoShortMins: 5
    property int pomoLongMins: 15
    property int pomoSeconds: 25 * 60
    property bool pomoRunning: false
    readonly property bool pomoActive: pomoRunning || pomoSeconds < ((pomoPhase === "focus" ? pomoFocusMins : (pomoPhase === "short" ? pomoShortMins : pomoLongMins)) * 60)
    property int pomoRound: 1
    property int pomoUiTab: 0 // 0 = Timer, 1 = Stats
    property int focusSecondsToday: 0
    property int breakSecondsToday: 0
    property var focusWeekHours: [1.5, 2.0, 2.2, 2.8, 2.1, 1.8, 0.5]

    Timer {
        interval: 1000; running: barWin.pomoRunning; repeat: true
        onTriggered: {
            if (barWin.pomoSeconds > 0) {
                barWin.pomoSeconds--
                if (barWin.pomoPhase === "focus") barWin.focusSecondsToday++
                else barWin.breakSecondsToday++
            } else {
                barWin.pomoRunning = false
                barWin.focusMode = false
                Quickshell.execDetached(["sh", "-c", "pw-play /usr/share/sounds/freedesktop/stereo/complete.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/complete.oga 2>/dev/null"])
                barWin.activeNotif = {
                    uid: ++barWin.notifSeq,
                    appName: "Pomodoro",
                    summary: barWin.pomoPhase === "focus" ? "Focus session complete!" : "Break finished!",
                    body: barWin.pomoPhase === "focus" ? "Time for a short break." : "Ready for the next round.",
                    timeStr: Qt.formatTime(clock.date, "h:mm AP"),
                    notifObj: null
                }
                notifToastTimer.restart()
            }
        }
    }

    function setPomoPreset(focusM, shortM) {
        barWin.pomoFocusMins = focusM
        barWin.pomoShortMins = shortM
        barWin.pomoPhase = "focus"
        barWin.pomoRunning = false
        barWin.focusMode = false
        barWin.pomoSeconds = focusM * 60
    }

    function switchPomoPhase(phase) {
        barWin.pomoPhase = phase
        barWin.pomoRunning = false
        barWin.focusMode = false
        if (phase === "focus") barWin.pomoSeconds = barWin.pomoFocusMins * 60
        else if (phase === "short") barWin.pomoSeconds = barWin.pomoShortMins * 60
        else barWin.pomoSeconds = barWin.pomoLongMins * 60
    }

    function formatPomo(sec) {
        let m = Math.floor(sec / 60)
        let s = sec % 60
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }

    function formatHoursMins(sec) {
        let h = Math.floor(sec / 3600)
        let m = Math.floor((sec % 3600) / 60)
        return h + "h " + m + "m"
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

    // --- Calendar + Task Scheduler + Alarms State ---
    property int mediaSideTab: 0
    property int weekOffset: 0
    property int calMonthOffset: 0
    property real weekWheelAccum: 0
    property string selectedDateKey: Qt.formatDate(new Date(), "yyyy-MM-dd")
    property var scheduledTasks: ({}) // key -> [{ text, time, alarm, fired, done }]

    Timer { id: weekWheelReset; interval: 220; onTriggered: barWin.weekWheelAccum = 0 }

    Timer {
        interval: 10000; running: true; repeat: true
        onTriggered: {
            let now = new Date()
            let todayKey = Qt.formatDate(now, "yyyy-MM-dd")
            let nowHHMM = Qt.formatTime(now, "HH:mm")
            let list = barWin.scheduledTasks[todayKey]
            if (!list || list.length === 0) return
            let changed = false
            let copyList = list.slice()
            for (let i = 0; i < copyList.length; i++) {
                let t = copyList[i]
                if (t.alarm && !t.fired && !t.done && t.time === nowHHMM) {
                    copyList[i] = { text: t.text, time: t.time, alarm: t.alarm, fired: true, done: !!t.done }
                    changed = true
                    Quickshell.execDetached(["sh", "-c", "pw-play /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga 2>/dev/null"])
                    barWin.activeNotif = {
                        uid: ++barWin.notifSeq,
                        appName: "Calendar Reminder",
                        summary: t.text,
                        body: "Scheduled for " + t.time,
                        timeStr: Qt.formatTime(now, "h:mm AP"),
                        notifObj: null
                    }
                    notifToastTimer.restart()
                }
            }
            if (changed) {
                let copyMap = Object.assign({}, barWin.scheduledTasks)
                copyMap[todayKey] = copyList
                barWin.scheduledTasks = copyMap
            }
        }
    }

    function weekDaysForOffset(offset) {
        let now = clock.date ? new Date(clock.date.getTime()) : new Date()
        let dow = now.getDay()
        let diffToMon = (dow === 0 ? -6 : 1 - dow) + offset * 7
        let mon = new Date(now.getFullYear(), now.getMonth(), now.getDate() + diffToMon)
        let labels = ["M", "T", "W", "T", "F", "S", "S"]
        let days = []
        for (let i = 0; i < 7; i++) {
            let d = new Date(mon.getFullYear(), mon.getMonth(), mon.getDate() + i)
            let key = Qt.formatDate(d, "yyyy-MM-dd")
            days.push({
                label: labels[i], dayNum: d.getDate(), dateKey: key,
                isToday: key === Qt.formatDate(now, "yyyy-MM-dd"),
                isWeekend: i >= 5, dateObj: d
            })
        }
        return days
    }

    function monthGridForOffset(offset) {
        let now = clock.date ? new Date(clock.date.getTime()) : new Date()
        let first = new Date(now.getFullYear(), now.getMonth() + offset, 1)
        let pad = (first.getDay() + 6) % 7
        let gridStart = new Date(first.getFullYear(), first.getMonth(), 1 - pad)
        let todayKey = Qt.formatDate(now, "yyyy-MM-dd")
        let cells = []
        for (let i = 0; i < 42; i++) {
            let d = new Date(gridStart.getFullYear(), gridStart.getMonth(), gridStart.getDate() + i)
            let key = Qt.formatDate(d, "yyyy-MM-dd")
            cells.push({ dayNum: d.getDate(), dateKey: key, inMonth: d.getMonth() === first.getMonth(), isToday: key === todayKey, isWeekend: (i % 7) >= 5 })
        }
        return { title: Qt.formatDate(first, "MMMM yyyy"), cells: cells }
    }

    function tasksForDate(key) { return barWin.scheduledTasks[key] ? barWin.scheduledTasks[key] : [] }
    function addScheduledTask(key, text, timeStr, alarmOn) {
        if (!text || text.trim() === "") return
        let useKey = (key && /^\d{4}-\d{2}-\d{2}$/.test(key.trim())) ? key.trim() : barWin.selectedDateKey
        let copy = Object.assign({}, barWin.scheduledTasks)
        let list = copy[useKey] ? copy[useKey].slice() : []
        list.push({ text: text.trim(), time: (timeStr || "").trim(), alarm: !!alarmOn, fired: false, done: false })
        copy[useKey] = list
        barWin.scheduledTasks = copy
        barWin.selectedDateKey = useKey
    }
    function toggleScheduledTaskDone(key, idx) {
        let copy = Object.assign({}, barWin.scheduledTasks)
        if (!copy[key] || !copy[key][idx]) return
        let list = copy[key].slice()
        let item = list[idx]
        list[idx] = { text: item.text, time: item.time, alarm: item.alarm, fired: item.fired, done: !item.done }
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
        audioSinksProc.running = true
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

    // --- Audio & Mic Tracking ---
    readonly property var defaultSink: Pipewire.defaultAudioSink
    readonly property var defaultSource: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [barWin.defaultSink, barWin.defaultSource] }
    readonly property real volumeVal: defaultSink && defaultSink.audio ? defaultSink.audio.volume : 0.5
    readonly property bool volumeMuted: defaultSink && defaultSink.audio ? defaultSink.audio.muted : false
    readonly property real micVal: defaultSource && defaultSource.audio ? defaultSource.audio.volume : 0.5
    readonly property bool micMuted: defaultSource && defaultSource.audio ? defaultSource.audio.muted : false

    onDefaultSinkChanged: audioSinksProc.running = true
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
    onMicMutedChanged: {
        if (barWin.volumeReady && !barWin.drawerOpen) {
            barWin.osdMode = "mic"; barWin.osdValue = barWin.micVal; barWin.osdMuted = barWin.micMuted; osdTimer.restart()
        }
    }

    SystemClock { id: clock; precision: SystemClock.Minutes }

    // --- Live Notification Toast & Sleek Notification History ---
    property var activeNotif: null
    property var notifHistory: []
    property int notifSeq: 0
    Timer { id: notifToastTimer; interval: 5000; onTriggered: barWin.activeNotif = null }

    NotificationServer {
        id: notifServer
        bodySupported: true
        actionsSupported: false
        onNotification: notif => {
            notif.tracked = true
            let uid = ++barWin.notifSeq
            let entry = {
                uid: uid,
                appName: notif.appName || "Notification",
                summary: notif.summary || "",
                body: notif.body || "",
                timeStr: Qt.formatTime(clock.date, "h:mm AP"),
                notifObj: notif
            }
            let next = [entry].concat(barWin.notifHistory)
            if (next.length > 30) next = next.slice(0, 30)
            barWin.notifHistory = next
            if (!barWin.focusMode) {
                barWin.activeNotif = entry
                notifToastTimer.restart()
            }
        }
    }

    function dismissNotification(uid) {
        let next = []
        for (let i = 0; i < barWin.notifHistory.length; i++) {
            let item = barWin.notifHistory[i]
            if (item.uid === uid) {
                try { if (item.notifObj) item.notifObj.dismiss() } catch (e) {}
            } else next.push(item)
        }
        barWin.notifHistory = next
    }

    function clearAllNotifications() {
        for (let i = 0; i < barWin.notifHistory.length; i++) {
            try { if (barWin.notifHistory[i].notifObj) barWin.notifHistory[i].notifObj.dismiss() } catch (e) {}
        }
        barWin.notifHistory = []
    }

    FolderListModel {
        id: wallpaperModel
        folder: "file:///home/xal/Downloads/wallpapers"
        nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp"]
        showDirs: false
    }

    function applyTheme(themeObj, withWallpaper) {
        if (!themeObj) return
        let useWall = (withWallpaper === undefined) ? true : !!withWallpaper
        Quickshell.execDetached(["sh", "-c", "printf '%s' '" + JSON.stringify(themeObj).replace(/'/g, "'\\''") + "' > /home/xal/.config/quickshell/sane-niri/active-theme.json"])
        if (useWall && themeObj.wallpaper) applyWallpaper(themeObj.wallpaper, false)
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

    // --- Wi-Fi & Bluetooth Scanners ---
    Process {
        id: wifiScanProc
        command: ["sh", "-c", "nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY dev wifi list --rescan auto 2>/dev/null | head -n 25"]
        stdout: StdioCollector {
            onStreamFinished: {
                let lines = text.trim().split("\n")
                let map = ({})
                let order = []
                for (let i = 0; i < lines.length; i++) {
                    let cols = lines[i].split(":")
                    if (cols.length < 4) continue
                    let isAct = cols[0].trim() === "*"
                    let sec = cols[cols.length - 1].trim()
                    let sig = parseInt(cols[cols.length - 2]) || 0
                    let ssid = cols.slice(1, cols.length - 2).join(":").trim()
                    if (!ssid) continue
                    if (!map[ssid]) {
                        map[ssid] = { active: isAct, ssid: ssid, signal: sig, security: sec }
                        order.push(ssid)
                    } else if (isAct || (!map[ssid].active && sig > map[ssid].signal)) {
                        map[ssid].active = map[ssid].active || isAct
                        if (sig > map[ssid].signal) map[ssid].signal = sig
                        if (sec !== "") map[ssid].security = sec
                    }
                }
                let list = []
                for (let j = 0; j < order.length; j++) {
                    let item = map[order[j]]
                    if (item.active) barWin.wifiSsid = item.ssid
                    list.push(item)
                }
                list.sort((a, b) => (b.active ? 1 : 0) - (a.active ? 1 : 0) || b.signal - a.signal)
                barWin.wifiNetworks = list.slice(0, 15)
            }
        }
    }

    Process {
        id: btListProc
        command: ["sh", "-c", "for mac in $(bluetoothctl devices | awk '{print $2}'); do name=$(bluetoothctl devices | grep \"$mac\" | cut -d' ' -f3-); conn=$(bluetoothctl info \"$mac\" | grep -q 'Connected: yes' && echo 1 || echo 0); echo \"$mac|$conn|$name\"; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                let lines = text.trim().split("\n")
                let list = []
                let firstConn = ""
                for (let i = 0; i < lines.length; i++) {
                    let parts = lines[i].split("|")
                    if (parts.length < 3 || !parts[0]) continue
                    let conn = parts[1].trim() === "1"
                    let nm = parts.slice(2).join("|").trim()
                    if (conn && firstConn === "") firstConn = nm
                    list.push({ mac: parts[0].trim(), connected: conn, name: nm })
                }
                barWin.btConnectedName = firstConn
                barWin.btDevices = list
            }
        }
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

    Timer { id: osdTimer; interval: 1800; onTriggered: barWin.osdMode = "" }
    Timer { id: hoverInfoSwapTimer; interval: 750; onTriggered: if (barWin.isHovered) barWin.hoverShowNotifCount = true }
    Timer { id: wifiFailReset; interval: 3200; onTriggered: barWin.failedWifiSsid = "" }
    Timer { id: btFailReset; interval: 3200; onTriggered: barWin.failedBtMac = "" }
    Timer {
        id: mediaSingleClickTimer; interval: 230; repeat: false
        onTriggered: if (barWin.activePlayer) barWin.activePlayer.togglePlaying()
    }
    Process {
        id: wifiConnectProc
        property string targetSsid: ""
        command: ["nmcli", "dev", "wifi", "connect", targetSsid]
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                barWin.wifiSsid = targetSsid
                barWin.wifiEnabled = true
                barWin.failedWifiSsid = ""
            } else {
                barWin.failedWifiSsid = targetSsid
                wifiFailReset.restart()
            }
            barWin.connectingWifiSsid = ""
            wifiProc.running = true
            wifiScanProc.running = true
        }
    }
    Process {
        id: btConnectProc
        property string targetMac: ""
        property string targetAction: "connect"
        command: ["bluetoothctl", targetAction, targetMac]
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                barWin.failedBtMac = ""
            } else {
                barWin.failedBtMac = targetMac
                btFailReset.restart()
            }
            barWin.connectingBtMac = ""
            btListProc.running = true
        }
    }
    Timer {
        interval: 2000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: {
            if (!usbCheckProc.running) usbCheckProc.running = true
            if (!kbdCheckProc.running) kbdCheckProc.running = true
            let chg = (UPower.displayDevice.state === UPowerDeviceState.Charging) || !UPower.onBattery
            let pct = Math.round((UPower.displayDevice.percentage !== undefined ? UPower.displayDevice.percentage : 0.8) * 100)
            if (!barWin.powerWatchReady) {
                barWin.lastPowerCharging = chg
                barWin.powerWatchReady = true
            } else if (chg !== barWin.lastPowerCharging) {
                barWin.lastPowerCharging = chg
                barWin.osdIsCharging = chg
                barWin.osdMode = "power"
                barWin.osdMuted = false
                barWin.osdText = chg ? ("Charging · " + pct + "%") : ("On Battery · " + pct + "%")
                osdTimer.restart()
            }
        }
    }
    Process {
        id: usbCheckProc
        command: ["sh", "-c", "lsblk -rn -o TRAN,TYPE,NAME,LABEL 2>/dev/null | awk '$1==\"usb\" && ($2==\"part\" || $2==\"disk\"){print $3\":\"$4}'"]
        stdout: StdioCollector {
            onStreamFinished: {
                let lines = text.trim() === "" ? [] : text.trim().split("\n")
                let cur = ({})
                let added = ""
                for (let i = 0; i < lines.length; i++) {
                    let p = lines[i].split(":")
                    let key = p[0]
                    let lbl = p.slice(1).join(":").trim()
                    if (!key) continue
                    cur[key] = lbl || key
                    if (barWin.lastUsbSet !== null && !barWin.lastUsbSet[key]) added = lbl || key
                }
                if (added !== "") {
                    barWin.osdMode = "usb"; barWin.osdMuted = false
                    barWin.osdText = "USB: " + added
                    osdTimer.restart()
                }
                barWin.lastUsbSet = cur
            }
        }
    }
    Process {
        id: kbdCheckProc
        command: ["sh", "-c", "f=$(ls /sys/class/leds/*kbd*/brightness 2>/dev/null | head -n1); m=$(ls /sys/class/leds/*kbd*/max_brightness 2>/dev/null | head -n1); [ -n \"$f\" ] && [ -n \"$m\" ] && echo \"$(cat $f)|$(cat $m)\" || echo ''"]
        stdout: StdioCollector {
            onStreamFinished: {
                let s = text.trim()
                if (!s) return
                let p = s.split("|")
                let cur = parseInt(p[0])
                let max = parseInt(p[1])
                if (isNaN(cur) || isNaN(max) || max <= 0) return
                if (barWin.lastKbdBri !== -1 && cur !== barWin.lastKbdBri) {
                    barWin.osdMode = "kbd"; barWin.osdMuted = false
                    barWin.osdValue = cur / max
                    osdTimer.restart()
                }
                barWin.lastKbdBri = cur
            }
        }
    }
    Timer { id: trackSwipeCooldown; interval: 260; onTriggered: barWin.trackSwipeLocked = false }
    Timer { id: weekScrollCooldown; interval: 220; onTriggered: barWin.weekScrollLocked = false }
    Timer { interval: 350; running: true; repeat: true; triggeredOnStart: true; onTriggered: { if (!fsCheckProc.running) fsCheckProc.running = true } }
    Process {
        id: fsCheckProc
        command: ["python3", "-c", "import subprocess,json; fw=json.loads(subprocess.check_output(['niri','msg','-j','focused-window'])); outs=json.loads(subprocess.check_output(['niri','msg','-j','outputs'])); ws=json.loads(subprocess.check_output(['niri','msg','-j','workspaces'])); act=next((x for x in ws if x.get('is_focused')), next((x for x in ws if x.get('is_active')), None)); o=outs.get(act.get('output')) if act and isinstance(outs,dict) else None; lm=o.get('logical') if o else None; sz=(fw.get('layout') or {}).get('window_size') if fw else None; print('1' if (fw and fw.get('is_fullscreen')) or (lm and sz and sz[0]>=lm['width']-2 and sz[1]>=lm['height']-2) else '0')"]
        stdout: StdioCollector { onStreamFinished: barWin.isFullscreen = (text.trim() === "1") }
    }
    Timer {
        id: collapseTimer; interval: 320
        onTriggered: {
            let calTyping = (barWin.activeDrawer === "calendar") && (calDateInput.activeFocus || calTimeInput.activeFocus || calTaskInput.activeFocus)
            if (!barWin.barIsHovered && !calTyping && (barWin.activeDrawer === "control" || barWin.activeDrawer === "media" || barWin.activeDrawer === "pomodoro" || barWin.activeDrawer === "calendar")) {
                barWin.activeDrawer = ""
            }
        }
    }

    Timer {
        interval: 15000; running: true; repeat: true; triggeredOnStart: true
        onTriggered: { uptimeProc.running = true; wifiProc.running = true; btProc.running = true; btListProc.running = true; brightReadProc.running = true; tunedProc.running = true; audioSinksProc.running = true }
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
        function showMic() { barWin.osdMode = "mic"; barWin.osdValue = barWin.micVal; barWin.osdMuted = barWin.micMuted; osdTimer.restart() }
        function showBrightness() { barWin.osdMode = "brightness"; brightReadProc.running = true; barWin.osdValue = barWin.brightnessPct / 100.0; osdTimer.restart() }
        function showKbd() { kbdCheckProc.running = true }
    }
    IpcHandler {
        target: "power"
        function toggle() {
            if (barWin.activeDrawer === "power") barWin.activeDrawer = ""
            else { barWin.powerIdx = 2; barWin.activeDrawer = "power" }
        }
    }
    IpcHandler {
        target: "apps"
        function toggle() {
            if (barWin.recentApps.length === 0) return
            barWin.appNavActive = !barWin.appNavActive
            if (barWin.appNavActive) {
                barWin.selectedAppIdx = 0
                barWin.hoveredAppIdx = 0
                Qt.callLater(() => appNavFocusItem.forceActiveFocus())
            } else {
                barWin.hoveredAppIdx = -1
            }
        }
    }
    IpcHandler {
        target: "launcher"
        function toggle() {
            if (barWin.activeDrawer === "launcher") barWin.activeDrawer = ""
            else { barWin.launcherQuery = ""; barWin.launcherIndex = 0; launcherInput.text = ""; barWin.updateFilteredApps(); barWin.activeDrawer = "launcher" }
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
    // 0. FULL-SCREEN CONNECTED BEZEL & 4-CORNER CUTOUTS (Matches 2nd Pic)
    // =========================================================================
    PanelWindow {
        id: frameWin
        visible: !barWin.pillMode && !barWin.isFullscreen
        anchors.top: true; anchors.bottom: true; anchors.left: true; anchors.right: true
        exclusiveZone: -1; color: "transparent"
        WlrLayershell.namespace: "sane-frame"
        WlrLayershell.layer: WlrLayer.Top
        mask: Region {}

        // Slim connected black screen bezel (Top 6px, Left/Right 3px, Bottom 4px)
        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 6; color: "#000000" }
        Rectangle { anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.left: parent.left; width: 3; color: "#000000" }
        Rectangle { anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.right: parent.right; width: 3; color: "#000000" }
        Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 4; color: "#000000" }
        // Bottom-Left Concave Corner
        Canvas {
            anchors.bottom: parent.bottom; anchors.bottomMargin: 4; anchors.left: parent.left; anchors.leftMargin: 3
            width: 18; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
            onPaint: {
                var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                ctx.beginPath(); ctx.moveTo(0, 0); ctx.arc(18, 0, 18, Math.PI, Math.PI / 2, true)
                ctx.lineTo(18, 18); ctx.lineTo(0, 18); ctx.closePath(); ctx.fill()
            }
        }
        // Bottom-Right Concave Corner
        Canvas {
            anchors.bottom: parent.bottom; anchors.bottomMargin: 4; anchors.right: parent.right; anchors.rightMargin: 3
            width: 18; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
            onPaint: {
                var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                ctx.beginPath(); ctx.moveTo(18, 0); ctx.lineTo(18, 18); ctx.lineTo(0, 18)
                ctx.arc(0, 0, 18, Math.PI / 2, 0, true)
                ctx.closePath(); ctx.fill()
            }
        }
    }

    // =========================================================================
    // 1. TOP-LEFT ALWAYS-OPEN APPS MODULE (Click=Focus, Hover: Enter=Launch, X=Close)
    // =========================================================================
    PanelWindow {
        id: appWin
        visible: !barWin.isFullscreen
        anchors.top: true; anchors.left: true
        margins.top: 0; margins.left: barWin.pillMode ? 10 : 3
        implicitWidth: 360; implicitHeight: 108
        exclusiveZone: -1; color: "transparent"

        WlrLayershell.namespace: "sane-apps"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: barWin.appNavActive ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        mask: Region { item: appContainer }

        Item {
            id: appNavFocusItem
            focus: barWin.appNavActive
            Keys.onTabPressed: event => {
                if (barWin.recentApps.length > 0) {
                    barWin.selectedAppIdx = (barWin.selectedAppIdx + 1) % barWin.recentApps.length
                    barWin.hoveredAppIdx = barWin.selectedAppIdx
                }
                event.accepted = true
            }
            Keys.onBacktabPressed: event => {
                if (barWin.recentApps.length > 0) {
                    barWin.selectedAppIdx = (barWin.selectedAppIdx - 1 + barWin.recentApps.length) % barWin.recentApps.length
                    barWin.hoveredAppIdx = barWin.selectedAppIdx
                }
                event.accepted = true
            }
            Keys.onRightPressed: {
                if (barWin.recentApps.length > 0) {
                    barWin.selectedAppIdx = (barWin.selectedAppIdx + 1) % barWin.recentApps.length
                    barWin.hoveredAppIdx = barWin.selectedAppIdx
                }
            }
            Keys.onLeftPressed: {
                if (barWin.recentApps.length > 0) {
                    barWin.selectedAppIdx = (barWin.selectedAppIdx - 1 + barWin.recentApps.length) % barWin.recentApps.length
                    barWin.hoveredAppIdx = barWin.selectedAppIdx
                }
            }
            Keys.onReturnPressed: {
                if (barWin.recentApps[barWin.selectedAppIdx]) barWin.focusAppSession(barWin.recentApps[barWin.selectedAppIdx])
                barWin.appNavActive = false; barWin.hoveredAppIdx = -1
            }
            Keys.onEscapePressed: { barWin.appNavActive = false; barWin.hoveredAppIdx = -1 }
            Keys.onPressed: event => {
                let item = barWin.recentApps[barWin.selectedAppIdx]
                if (!item) return
                if (event.key === Qt.Key_X) {
                    barWin.closeInactiveOrSingleApp(item)
                    barWin.appNavActive = false; barWin.hoveredAppIdx = -1
                    event.accepted = true
                } else if (event.key === Qt.Key_I) {
                    barWin.launchAppInstance(item)
                    barWin.appNavActive = false; barWin.hoveredAppIdx = -1
                    event.accepted = true
                }
            }
        }

        Item {
            id: appContainer
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 4 : 0
            anchors.left: parent.left
            width: appPill.width + (!barWin.pillMode ? 18 : 0)
            height: (barWin.appNavActive || barWin.hoveredAppIdx >= 0) ? (barWin.pillMode ? 82 : 88) : (barWin.pillMode ? 38 : 62)
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

            Timer { id: appPopupHideTimer; interval: 160; onTriggered: if (!barWin.appNavActive) barWin.hoveredAppIdx = -1 }

            // Right concave ear connecting appPill to the 6px top bezel
            Canvas {
                visible: !barWin.pillMode
                anchors.left: appPill.right; anchors.leftMargin: -1; anchors.top: appPill.top; anchors.topMargin: 6
                width: 19; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(19, 0)
                    ctx.arc(19, 18, 18, -Math.PI / 2, -Math.PI, true)
                    ctx.lineTo(0, 18); ctx.closePath(); ctx.fill()
                }
            }
            // Bottom-left concave corner connecting appPill to the 6px left bezel
            Canvas {
                visible: !barWin.pillMode
                anchors.top: appPill.bottom; anchors.topMargin: -1; anchors.left: appPill.left
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(18, 0); ctx.lineTo(18, 1)
                    ctx.arc(18, 19, 18, -Math.PI / 2, -Math.PI, true)
                    ctx.lineTo(0, 19); ctx.closePath(); ctx.fill()
                }
            }

            Rectangle {
                id: appPill
                anchors.top: parent.top; anchors.left: parent.left
                width: Math.max(56, 56 + barWin.recentApps.length * 40)
                height: barWin.pillMode ? 38 : 44
                topLeftRadius: barWin.pillMode ? 19 : 0; topRightRadius: barWin.pillMode ? 19 : 0
                bottomLeftRadius: barWin.pillMode ? 19 : 0; bottomRightRadius: barWin.pillMode ? 19 : 18
                color: "#000000"
                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

                RowLayout {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left; anchors.leftMargin: 12
                    spacing: 10

                    // Main Active App (Empty placeholder when idle - replace text: "" below with your icon)
                    Item {
                        Layout.preferredWidth: 26; Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignVCenter

                        Text {
                            anchors.centerIn: parent
                            visible: NiriService.focusedAppId === ""
                            text: "\ue907" // <-- PUT YOUR IDLE ICON HERE
                            color: Theme.text
                            font.family: "Material Symbols Outlined"; font.pixelSize: 24
                        }

                        Text {
                            anchors.centerIn: parent
                            visible: NiriService.focusedAppId !== ""
                            text: barWin.appGlyph(NiriService.focusedAppId)
                            color: Theme.accent
                            font.family: Theme.monoFont; font.pixelSize: 17
                        }
                    }

                    // Always-Open Recent 4 App Icons (Matches CPU/RAM Theme.muted, click=focus, hover=Launch/Close)
                    RowLayout {
                        spacing: 6; Layout.alignment: Qt.AlignVCenter
                        Repeater {
                            model: barWin.recentApps
                            Rectangle {
                                Layout.preferredWidth: 34; Layout.preferredHeight: 26; radius: 13
                                color: ((barWin.appNavActive && barWin.selectedAppIdx === index) || barWin.hoveredAppIdx === index) ? "#27272A" : "#141416"
                                border.width: (barWin.appNavActive && barWin.selectedAppIdx === index) ? 1 : 0; border.color: Theme.accent
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData.glyph !== "" ? modelData.glyph : "󰣆"
                                    color: barWin.hoveredAppIdx === index ? Theme.text : Theme.muted
                                    font.family: Theme.monoFont; font.pixelSize: 13
                                }
                                MouseArea {
                                    anchors.fill: parent; hoverEnabled: true
                                    onEntered: { appPopupHideTimer.stop(); barWin.hoveredAppIdx = index }
                                    onExited: appPopupHideTimer.restart()
                                    onClicked: barWin.focusAppSession(modelData)
                                }
                            }
                        }
                    }
                }
            }

            // Floating 2-Option Action Pill (1: Enter = Launch App, 2: Cross X = Close Inactive / Single App)
            Rectangle {
                id: appActionPopup
                visible: barWin.hoveredAppIdx >= 0 && barWin.hoveredAppIdx < barWin.recentApps.length
                y: 48
                x: Math.max(8, 44 + barWin.hoveredAppIdx * 40 - width / 2 + 17)
                width: 72; height: 32; radius: 16
                color: "#0A0A0C"; border.width: 1; border.color: "#27272A"
                opacity: visible ? 1 : 0
                Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutExpo } }
                Behavior on opacity { NumberAnimation { duration: 120 } }

                MouseArea {
                    anchors.fill: parent; hoverEnabled: true
                    onEntered: appPopupHideTimer.stop()
                    onExited: appPopupHideTimer.restart()
                }

                RowLayout {
                    anchors.fill: parent; anchors.margins: 4; spacing: 4
                    // Option 1: Enter = Launch App
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 12; color: "#18181B"
                        Text { anchors.centerIn: parent; text: "󰌑"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 13 }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                barWin.launchAppInstance(barWin.recentApps[barWin.hoveredAppIdx])
                                barWin.hoveredAppIdx = -1
                            }
                        }
                    }
                    // Option 2: Cross = Close Inactive Instance (or Single App)
                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 12; color: "#18181B"
                        Text { anchors.centerIn: parent; text: "✕"; color: "#E07A85"; font.pixelSize: 12; font.weight: Font.Bold }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                barWin.closeInactiveOrSingleApp(barWin.recentApps[barWin.hoveredAppIdx])
                                barWin.hoveredAppIdx = -1
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 2. CENTER DYNAMIC ISLAND / NOTCH + SEPARATE POMODORO MODULE
    // =========================================================================
    PanelWindow {
        id: centerWin
        visible: !barWin.isFullscreen
        anchors.top: true; anchors.left: true; anchors.right: true
        implicitWidth: 820; implicitHeight: 560
        exclusiveZone: barWin.pillMode ? 42 : 44
        color: "transparent"

        WlrLayershell.namespace: "sane-bar"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: barWin.drawerOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
        mask: Region { item: notchContainer }

        readonly property int targetW: {
            if (barWin.activeDrawer === "calendar") return 740
            if (barWin.activeDrawer === "pomodoro") return 660
            if (barWin.activeDrawer === "themes" || barWin.activeDrawer === "wallpapers") return 660
            if (barWin.activeDrawer === "media") return 590
            if (barWin.activeDrawer === "power") return 420
            if (barWin.activeDrawer === "launcher" || barWin.activeDrawer === "clipboard") return 430
            if (barWin.activeDrawer === "control") return 460
            if (barWin.osdMode !== "") return 270
            if (barWin.activeNotif !== null) return 440
            if (barWin.isHovered) return 680
            if (barWin.focusMode) return 138
            if (barWin.hasMedia) return barWin.isMediaHovered ? (barWin.pomoActive ? 324 : 368) : (barWin.pomoActive ? 300 : 340)
            return barWin.pomoActive ? 265 : 300
        }

        readonly property int targetH: {
            if (barWin.activeDrawer === "calendar") return 420
            if (barWin.activeDrawer === "pomodoro") return 410
            if (barWin.activeDrawer === "themes" || barWin.activeDrawer === "wallpapers") return 195
            if (barWin.activeDrawer === "media") return 200
            if (barWin.activeDrawer === "power") return 125
            if (barWin.activeDrawer === "launcher" || barWin.activeDrawer === "clipboard") return 390
            if (barWin.activeDrawer === "control") return 440
            if (barWin.osdMode !== "") return barWin.pillMode ? 38 : 44
            if (barWin.activeNotif !== null) return 96
            if (barWin.isHovered) return 80
            return barWin.pillMode ? 38 : 44
        }

        Item {
            id: notchContainer
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 4 : 0
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: 0
            width: centerWin.targetW; height: centerWin.targetH
            scale: barWin.isMediaHovered ? 1.035 : 1.0

            Behavior on width { NumberAnimation { duration: barWin.isMediaHovered ? 300 : 180; easing.type: barWin.isMediaHovered ? Easing.OutBack : Easing.OutExpo; easing.overshoot: 1.55 } }
            Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }
            Behavior on scale { NumberAnimation { duration: 280; easing.type: Easing.OutBack; easing.overshoot: 2.0 } }
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }
            Behavior on anchors.horizontalCenterOffset { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

            HoverHandler {
                id: barHover
                onHoveredChanged: {
                    barWin.barIsHovered = hovered
                    if (hovered) {
                        collapseTimer.stop()
                    } else {
                        barWin.forceHoverMenu = false
                        if (barWin.activeDrawer === "control" || barWin.activeDrawer === "media" || barWin.activeDrawer === "pomodoro" || barWin.activeDrawer === "calendar") collapseTimer.restart()
                    }
                }
            }

            // Concave Ears connecting center notch to the 6px top bezel
            Canvas {
                visible: !barWin.pillMode
                anchors.right: notchBody.left; anchors.rightMargin: -1; anchors.top: notchBody.top; anchors.topMargin: 6
                width: 19; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(19, 0); ctx.lineTo(19, 18)
                    ctx.lineTo(18, 18); ctx.arc(0, 18, 18, 0, -Math.PI / 2, true)
                    ctx.closePath(); ctx.fill()
                }
            }
            Canvas {
                visible: !barWin.pillMode
                anchors.left: notchBody.right; anchors.leftMargin: -1; anchors.top: notchBody.top; anchors.topMargin: 6
                width: 19; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(19, 0)
                    ctx.arc(19, 18, 18, -Math.PI / 2, -Math.PI, true)
                    ctx.lineTo(0, 18); ctx.closePath(); ctx.fill()
                }
            }

            Rectangle {
                id: notchBody
                anchors.fill: parent; color: "#000000"; clip: true
                topLeftRadius: barWin.pillMode ? 19 : 0; topRightRadius: barWin.pillMode ? 19 : 0
                bottomLeftRadius: barWin.drawerOpen ? 26 : (barWin.activeNotif !== null ? 24 : (barWin.isHovered ? 24 : (barWin.pillMode ? 19 : 22)))
                bottomRightRadius: barWin.drawerOpen ? 26 : (barWin.activeNotif !== null ? 24 : (barWin.isHovered ? 24 : (barWin.pillMode ? 19 : 22)))
                border.width: 0

                // 1. IDLE / HOVERED / MEDIA BAR
                Item {
                    anchors.fill: parent
                    visible: !barWin.drawerOpen && barWin.osdMode === "" && barWin.activeNotif === null
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 120 } }

                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.RightButton) {
                                mediaSingleClickTimer.stop()
                                barWin.forceHoverMenu = false
                                barWin.activeDrawer = "control"
                            } else if (barWin.focusMode || barWin.pomoActive) {
                                mediaSingleClickTimer.stop()
                                barWin.forceHoverMenu = false
                                barWin.activeDrawer = "pomodoro"
                            } else if (barWin.hasMedia) {
                                if (mediaSingleClickTimer.running) {
                                    mediaSingleClickTimer.stop()
                                    barWin.activeDrawer = "media"
                                } else {
                                    mediaSingleClickTimer.restart()
                                }
                            } else {
                                barWin.activeDrawer = "control"
                            }
                        }
                    }

                    // MEDIA COMPACT VIEW (hidden when Focus Mode is on so timer takes its place)
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 24; anchors.rightMargin: 24
                        spacing: 10
                        visible: barWin.hasMedia && !barWin.focusMode && !barWin.isHovered

                        // Left slot: beat visualizer (idle) <-> Previous button (hover)
                        Item {
                            Layout.preferredWidth: 26; Layout.preferredHeight: 24
                            Layout.alignment: Qt.AlignVCenter

                            Row {
                                id: eqRow
                                anchors.centerIn: parent
                                spacing: 3; height: 18
                                opacity: barWin.isMediaHovered ? 0 : 1
                                scale: barWin.isMediaHovered ? 0.65 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                                readonly property bool isPlaying: barWin.activePlayer !== null && barWin.activePlayer.playbackState === MprisPlaybackState.Playing
                                Repeater {
                                    model: [
                                        { min: 4, max: 14, dur: 380, rest: 6 },
                                        { min: 5, max: 16, dur: 310, rest: 10 },
                                        { min: 4, max: 13, dur: 430, rest: 7 },
                                        { min: 5, max: 15, dur: 350, rest: 5 }
                                    ]
                                    Item {
                                        width: 3; height: 18
                                        Rectangle {
                                            width: 3; height: eqRow.isPlaying ? modelData.min : modelData.rest
                                            radius: 1.5; color: Theme.accent
                                            anchors.verticalCenter: parent.verticalCenter
                                            SequentialAnimation on height {
                                                running: eqRow.isPlaying; loops: Animation.Infinite
                                                NumberAnimation { to: modelData.max; duration: modelData.dur; easing.type: Easing.InOutSine }
                                                NumberAnimation { to: modelData.min; duration: modelData.dur; easing.type: Easing.InOutSine }
                                            }
                                        }
                                    }
                                }
                            }

                            Item {
                                anchors.fill: parent
                                opacity: barWin.isMediaHovered ? (prevBtnMa.containsMouse ? 0.72 : 0.34) : 0.0
                                scale: barWin.isMediaHovered ? (prevBtnMa.containsMouse ? 1.12 : 1.0) : 0.6
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒮"
                                    color: Theme.text
                                    font.family: Theme.monoFont
                                    font.pixelSize: 16
                                }
                                MouseArea {
                                    id: prevBtnMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    enabled: barWin.isMediaHovered
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: mouse => {
                                        if (mouse.button === Qt.RightButton) {
                                            mediaSingleClickTimer.stop()
                                            barWin.activeDrawer = "control"
                                        } else if (barWin.activePlayer) {
                                            mediaSingleClickTimer.stop()
                                            barWin.activePlayer.previous()
                                        }
                                    }
                                }
                            }
                        }

                        // Middle slot: scrolling track title with always-invisible play/pause hit area
                        Item {
                            id: mediaMarqueeClip
                            Layout.fillWidth: true; Layout.fillHeight: true; clip: true
                            readonly property string fullTitle: (barWin.activePlayer ? (barWin.activePlayer.trackTitle || "Playing") : "") +
                                (barWin.activePlayer && barWin.activePlayer.trackArtist ? " — " + barWin.activePlayer.trackArtist : "")
                            readonly property bool needsScroll: mediaTitleText.implicitWidth > width
                            onFullTitleChanged: { marqueeTrack.x = 0 }

                            Item {
                                id: marqueeTrack
                                height: parent.height
                                width: mediaMarqueeClip.needsScroll ? (mediaTitleText.implicitWidth * 2 + 44) : mediaMarqueeClip.width
                                x: 0
                                Text {
                                    id: mediaTitleText
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: mediaMarqueeClip.needsScroll ? 0 : Math.max(0, (mediaMarqueeClip.width - implicitWidth) / 2)
                                    text: mediaMarqueeClip.fullTitle
                                    color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; font.weight: Font.Medium
                                }
                                Text {
                                    visible: mediaMarqueeClip.needsScroll
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: mediaTitleText.implicitWidth + 44
                                    text: mediaMarqueeClip.fullTitle
                                    color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; font.weight: Font.Medium
                                }
                                SequentialAnimation on x {
                                    running: mediaMarqueeClip.needsScroll && barWin.hasMedia && !barWin.focusMode && !barWin.isHovered && !barWin.drawerOpen
                                    loops: Animation.Infinite
                                    PauseAnimation { duration: 1200 }
                                    NumberAnimation {
                                        from: 0; to: -(mediaTitleText.implicitWidth + 44)
                                        duration: Math.max(4500, (mediaTitleText.implicitWidth + 44) * 28)
                                        easing.type: Easing.Linear
                                    }
                                }
                            }

                            // Invisible play/pause button over track title (double-click opens media drawer, right-click opens CC)
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: mouse => {
                                    if (mouse.button === Qt.RightButton) {
                                        mediaSingleClickTimer.stop()
                                        barWin.activeDrawer = "control"
                                    } else if (barWin.activePlayer) {
                                        if (mediaSingleClickTimer.running) {
                                            mediaSingleClickTimer.stop()
                                            barWin.activeDrawer = "media"
                                        } else {
                                            mediaSingleClickTimer.restart()
                                        }
                                    }
                                }
                            }
                        }

                        // Right slot: app icon (idle) <-> Next button (hover)
                        Item {
                            Layout.preferredWidth: 26; Layout.preferredHeight: 24
                            Layout.alignment: Qt.AlignVCenter

                            Text {
                                anchors.centerIn: parent
                                text: barWin.mediaGlyph()
                                color: Theme.accent
                                font.family: Theme.monoFont
                                font.pixelSize: 14
                                opacity: barWin.isMediaHovered ? 0 : 1
                                scale: barWin.isMediaHovered ? 0.65 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                            }

                            Item {
                                anchors.fill: parent
                                opacity: barWin.isMediaHovered ? (nextBtnMa.containsMouse ? 0.72 : 0.34) : 0.0
                                scale: barWin.isMediaHovered ? (nextBtnMa.containsMouse ? 1.12 : 1.0) : 0.6
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒭"
                                    color: Theme.text
                                    font.family: Theme.monoFont
                                    font.pixelSize: 16
                                }
                                MouseArea {
                                    id: nextBtnMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    enabled: barWin.isMediaHovered
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: mouse => {
                                        if (mouse.button === Qt.RightButton) {
                                            mediaSingleClickTimer.stop()
                                            barWin.activeDrawer = "control"
                                        } else if (barWin.activePlayer) {
                                            mediaSingleClickTimer.stop()
                                            barWin.activePlayer.next()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // STANDARD / HOVERED VIEW (Theme-following Wi-Fi & Charging Battery Icon)
                    Item {
                        anchors.fill: parent
                        anchors.leftMargin: barWin.isHovered ? 28 : 26
                        anchors.rightMargin: barWin.isHovered ? 28 : 26
                        visible: !barWin.hasMedia || barWin.focusMode || barWin.isHovered

                        ColumnLayout {
                            visible: !barWin.focusMode || barWin.isHovered
                            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter; spacing: 5
                            RowLayout {
                                visible: barWin.isHovered; spacing: 6
                                Rectangle { Layout.preferredWidth: 5; Layout.preferredHeight: 5; radius: 2.5; color: Theme.accent; Layout.alignment: Qt.AlignVCenter }
                                Text { text: barWin.uptimeText; color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter }
                            }
                            RowLayout {
                                spacing: 5
                                Repeater {
                                    model: NiriService.workspaces.length > 0 ? NiriService.workspaces : [{ id: 1, is_active: true }, { id: 2, is_active: false }, { id: 3, is_active: false }, { id: 4, is_active: false }]
                                    Rectangle {
                                        Layout.preferredWidth: modelData.is_active ? 8 : 5
                                        Layout.preferredHeight: modelData.is_active ? (barWin.isHovered ? 16 : 14) : (barWin.isHovered ? 11 : 10)
                                        radius: 3; Layout.alignment: Qt.AlignVCenter
                                        color: modelData.is_active ? Theme.accent : "#3F3F46"
                                    }
                                }
                            }
                        }

                        RowLayout {
                            anchors.centerIn: parent; spacing: 10
                            RowLayout {
                                spacing: 6; Layout.alignment: Qt.AlignVCenter
                                visible: barWin.pomoActive && !barWin.isHovered
                                Text { text: "󱎫"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 15; Layout.alignment: Qt.AlignVCenter }
                                Text {
                                    text: barWin.formatPomo(barWin.pomoSeconds)
                                    color: Theme.text; font.family: Theme.fontFamily
                                    font.pixelSize: 19; font.weight: Font.Bold; Layout.alignment: Qt.AlignVCenter
                                }
                            }
                            Text {
                                visible: !barWin.pomoActive || barWin.isHovered
                                text: barWin.formatClock12(clock.date)
                                color: Theme.text; font.family: Theme.fontFamily
                                font.pixelSize: barWin.isHovered ? 30 : 19
                                font.weight: Font.Bold; Layout.alignment: Qt.AlignVCenter
                                Behavior on font.pixelSize { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }
                            }
                            Text {
                                visible: barWin.isHovered
                                text: Qt.formatDate(clock.date, "ddd, MMM d")
                                color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 13; Layout.alignment: Qt.AlignVCenter
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: { barWin.weekOffset = 0; barWin.selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd"); barWin.activeDrawer = "media" }
                                }
                            }
                        }

                        ColumnLayout {
                            visible: !barWin.focusMode || barWin.isHovered
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 5
                            Item {
                                visible: barWin.isHovered
                                Layout.alignment: Qt.AlignRight
                                Layout.preferredWidth: 120; Layout.preferredHeight: 16
                                RowLayout {
                                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 6
                                    opacity: barWin.hoverShowNotifCount ? 0 : 1
                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Text {
                                        text: barWin.openTodoCount() === 0 ? "All caught up" : (barWin.openTodoCount() + " todo" + (barWin.openTodoCount() > 1 ? "s" : ""))
                                        color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter
                                    }
                                    Text { text: "󰄲"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter }
                                }
                                RowLayout {
                                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 6
                                    opacity: barWin.hoverShowNotifCount ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Text {
                                        text: barWin.notifHistory.length === 0 ? "No notifications" : (barWin.notifHistory.length + " notification" + (barWin.notifHistory.length > 1 ? "s" : ""))
                                        color: Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter
                                    }
                                    Text { text: "󰂚"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter }
                                }
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignRight; spacing: 8
                                // Theme-Following Fan Wi-Fi Icon
                                Canvas {
                                    id: wifiFanIcon
                                    Layout.preferredWidth: 19; Layout.preferredHeight: 16; Layout.alignment: Qt.AlignVCenter
                                    antialiasing: true; renderStrategy: Canvas.Cooperative
                                    property bool enabledState: barWin.wifiEnabled
                                    property color accentCol: Theme.accent
                                    onEnabledStateChanged: requestPaint()
                                    onAccentColChanged: requestPaint()
                                    onPaint: {
                                        var ctx = getContext("2d"); ctx.reset()
                                        var cx = 9.5, cy = 15, a1 = -Math.PI * 0.75, a2 = -Math.PI * 0.25
                                        ctx.globalAlpha = barWin.wifiEnabled ? 0.35 : 0.25
                                        ctx.fillStyle = barWin.wifiEnabled ? Theme.accent : "#71717A"
                                        ctx.beginPath(); ctx.moveTo(cx, cy); ctx.arc(cx, cy, 14, a1, a2, false); ctx.closePath(); ctx.fill()
                                        ctx.globalAlpha = 1.0
                                        ctx.fillStyle = barWin.wifiEnabled ? Theme.accent : "#3F3F46"
                                        ctx.beginPath(); ctx.moveTo(cx, cy); ctx.arc(cx, cy, 10, a1, a2, false); ctx.closePath(); ctx.fill()
                                    }
                                }
                                // Accurate Proportional Battery Capsule (matching image_399560.png)
                                RowLayout {
                                    spacing: 1.5; Layout.alignment: Qt.AlignVCenter
                                    readonly property real rawPct: UPower.displayDevice.percentage !== undefined ? UPower.displayDevice.percentage : 0.8
                                    readonly property real batPct: Math.max(0, Math.min(1, rawPct > 1 ? rawPct / 100.0 : rawPct))
                                    readonly property bool isCharging: UPower.displayDevice.state === UPowerDeviceState.Charging
                                    readonly property bool isActuallyFull: batPct >= 0.98
                                    Canvas {
                                        Layout.preferredWidth: 23; Layout.preferredHeight: 12
                                        antialiasing: true; renderStrategy: Canvas.Cooperative
                                        property real pct: parent.batPct
                                        property bool full: parent.isActuallyFull
                                        property bool chg: parent.isCharging
                                        property color accentCol: Theme.accent
                                        onPctChanged: requestPaint()
                                        onFullChanged: requestPaint()
                                        onChgChanged: requestPaint()
                                        onAccentColChanged: requestPaint()
                                        onPaint: {
                                            var ctx = getContext("2d"); ctx.reset()
                                            var w = width, h = height, r = 4.5
                                            ctx.beginPath()
                                            ctx.moveTo(r, 0)
                                            ctx.lineTo(w - r, 0)
                                            ctx.arcTo(w, 0, w, r, r)
                                            ctx.lineTo(w, h - r)
                                            ctx.arcTo(w, h, w - r, h, r)
                                            ctx.lineTo(r, h)
                                            ctx.arcTo(0, h, 0, h - r, r)
                                            ctx.lineTo(0, r)
                                            ctx.arcTo(0, 0, r, 0, r)
                                            ctx.closePath()
                                            ctx.fillStyle = full ? accentCol : "#3F3F46"
                                            ctx.fill()
                                            if (!full) {
                                                ctx.save()
                                                ctx.clip()
                                                var fw = Math.max(4, Math.round(w * pct))
                                                ctx.fillStyle = pct <= 0.15 ? "#EF4444" : accentCol
                                                ctx.fillRect(0, 0, fw, h)
                                                ctx.restore()
                                            }
                                            if (chg) {
                                                ctx.fillStyle = "#000000"
                                                ctx.beginPath()
                                                ctx.moveTo(7.5, 6); ctx.lineTo(12, 3); ctx.lineTo(11.7, 5.8)
                                                ctx.lineTo(15.5, 6); ctx.lineTo(11, 9); ctx.lineTo(11.3, 6.2)
                                                ctx.closePath(); ctx.fill()
                                            }
                                        }
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: 2; Layout.preferredHeight: 5; radius: 1
                                        color: parent.isActuallyFull ? Theme.accent : "#52525B"
                                        Layout.alignment: Qt.AlignVCenter
                                    }
                                }
                            }
                        }
                    }
                }

                // 2. TRANSIENT OSD (Volume, Mic, Brightness, USB, Power Plug, Keyboard Backlight)
                RowLayout {
                    anchors.fill: parent; anchors.leftMargin: 20; anchors.rightMargin: 20; spacing: 10
                    visible: barWin.osdMode !== "" && !barWin.drawerOpen
                    Text {
                        text: {
                            if (barWin.osdMode === "usb") return "󱊞"
                            if (barWin.osdMode === "power") return barWin.osdIsCharging ? "󰂄" : "󰁾"
                            if (barWin.osdMode === "kbd") return "󰌌"
                            if (barWin.osdMode === "brightness") return "󰃠"
                            if (barWin.osdMode === "mic") return barWin.osdMuted ? "󰍭" : "󰍬"
                            return barWin.audioDeviceGlyph(barWin.osdMuted)
                        }
                        color: barWin.osdMuted ? "#E07A85" : Theme.accent
                        font.family: Theme.monoFont; font.pixelSize: 15; Layout.alignment: Qt.AlignVCenter
                    }
                    Text {
                        visible: barWin.osdMode === "usb" || barWin.osdMode === "power"
                        Layout.fillWidth: true
                        text: barWin.osdText
                        color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 12; font.weight: Font.DemiBold
                        horizontalAlignment: Text.AlignRight; elide: Text.ElideRight; Layout.alignment: Qt.AlignVCenter
                    }
                    Rectangle {
                        visible: barWin.osdMode !== "usb" && barWin.osdMode !== "power" && !barWin.osdMuted
                        Layout.fillWidth: true; Layout.preferredHeight: 6; radius: 3; color: "#27272A"; Layout.alignment: Qt.AlignVCenter
                        Rectangle { height: parent.height; width: parent.width * Math.max(0, Math.min(1, barWin.osdValue)); radius: 3; color: Theme.accent; Behavior on width { NumberAnimation { duration: 90 } } }
                    }
                    Text {
                        visible: barWin.osdMode !== "usb" && barWin.osdMode !== "power" && barWin.osdMuted; Layout.fillWidth: true
                        text: barWin.osdMode === "mic" ? "Mic Muted" : "Muted"
                        color: "#E07A85"; font.family: Theme.fontFamily; font.pixelSize: 12; font.weight: Font.Bold
                        horizontalAlignment: Text.AlignRight; Layout.alignment: Qt.AlignVCenter
                    }
                    Text {
                        visible: barWin.osdMode !== "usb" && barWin.osdMode !== "power" && !barWin.osdMuted
                        text: (barWin.osdMode === "kbd" && barWin.osdValue <= 0) ? "Off" : (Math.round(barWin.osdValue * 100) + "%")
                        color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 11; font.weight: Font.DemiBold; Layout.alignment: Qt.AlignVCenter
                    }
                }

                // 2.5 LIVE NOTIFICATION / ALARM TOAST
                Item {
                    anchors.fill: parent
                    visible: barWin.activeNotif !== null && barWin.osdMode === "" && !barWin.drawerOpen
                    MouseArea { anchors.fill: parent; onClicked: { barWin.activeNotif = null; notifToastTimer.stop() } }
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 18; anchors.rightMargin: 18; anchors.topMargin: 12; anchors.bottomMargin: 12; spacing: 14
                        Rectangle {
                            Layout.preferredWidth: 44; Layout.preferredHeight: 44; radius: 12; color: "#18181B"; Layout.alignment: Qt.AlignVCenter
                            Text { anchors.centerIn: parent; text: barWin.activeNotif && barWin.activeNotif.appName === "Calendar Reminder" ? "󰀠" : "󰍡"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 18 }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 2
                            Text { Layout.fillWidth: true; text: (barWin.activeNotif ? barWin.activeNotif.appName : "Notification") + " • now"; color: Theme.muted; font.pixelSize: 11; elide: Text.ElideRight }
                            Text { Layout.fillWidth: true; text: barWin.activeNotif ? barWin.activeNotif.summary : ""; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold; elide: Text.ElideRight; maximumLineCount: 1 }
                            Text { Layout.fillWidth: true; visible: text !== ""; text: barWin.activeNotif ? barWin.activeNotif.body : ""; color: Theme.muted; font.pixelSize: 12; wrapMode: Text.WordWrap; elide: Text.ElideRight; maximumLineCount: 2 }
                        }
                    }
                }

                // 3. MEDIA + WEEK CALENDAR
                RowLayout {
                    anchors.fill: parent; anchors.margins: 16; spacing: 18
                    visible: barWin.activeDrawer === "media"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    ListView {
                        id: mediaSideList
                        Layout.preferredWidth: 270; Layout.fillWidth: true; Layout.fillHeight: true
                        orientation: ListView.Horizontal; snapMode: ListView.SnapOneItem
                        highlightRangeMode: ListView.StrictlyEnforceRange; boundsBehavior: Flickable.StopAtBounds
                        clip: true; model: 2; currentIndex: barWin.mediaSideTab
                        onCurrentIndexChanged: barWin.mediaSideTab = currentIndex

                        delegate: Item {
                            width: mediaSideList.width; height: mediaSideList.height
                            ColumnLayout {
                                anchors.fill: parent; visible: index === 0; spacing: 10
                                RowLayout {
                                    Layout.fillWidth: true
                                    Text { text: "Now Playing"; color: Theme.muted; font.pixelSize: 11 }
                                    Item { Layout.fillWidth: true }
                                    Text { text: "Tasks →"; color: Theme.accent; font.pixelSize: 11; MouseArea { anchors.fill: parent; onClicked: mediaSideList.currentIndex = 1 } }
                                }
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 14
                                    ClippingRectangle {
                                        Layout.preferredWidth: 74; Layout.preferredHeight: 74; radius: 14; color: "#141416"
                                        Image { anchors.fill: parent; source: barWin.activePlayer ? barWin.activePlayer.trackArtUrl : ""; fillMode: Image.PreserveAspectCrop }
                                        Text { anchors.centerIn: parent; visible: !barWin.activePlayer || barWin.activePlayer.trackArtUrl === ""; text: "󰎈"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 22 }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 6
                                        Text { Layout.fillWidth: true; text: barWin.activePlayer ? (barWin.activePlayer.trackTitle || "Nothing playing...") : "Nothing playing..."; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold; elide: Text.ElideRight }
                                        Text { Layout.fillWidth: true; visible: text !== ""; text: barWin.activePlayer ? (barWin.activePlayer.trackArtist || "") : ""; color: Theme.muted; font.pixelSize: 11; elide: Text.ElideRight }
                                        RowLayout {
                                            spacing: 14
                                            Rectangle { width: 28; height: 24; radius: 8; color: "#141416"; Text { anchors.centerIn: parent; text: "󰒮"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.previous() } }
                                            Rectangle { width: 32; height: 24; radius: 8; color: "#1C1C20"; Text { anchors.centerIn: parent; text: barWin.activePlayer && barWin.activePlayer.playbackState === MprisPlaybackState.Playing ? "󰏤" : "󰐊"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 16 } MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.togglePlaying() } }
                                            Rectangle { width: 28; height: 24; radius: 8; color: "#141416"; Text { anchors.centerIn: parent; text: "󰒭"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.next() } }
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
                                    Layout.fillWidth: true; Layout.preferredHeight: 30; radius: 10; color: "#141416"
                                    TextInput {
                                        anchors.fill: parent; anchors.margins: 8; color: Theme.text; font.pixelSize: 11; clip: true
                                        Text { text: "Add task for " + barWin.selectedDateKey + "..."; color: "#52525B"; visible: parent.text.length === 0 }
                                        Keys.onReturnPressed: { barWin.addScheduledTask(barWin.selectedDateKey, text, "", false); text = "" }
                                    }
                                }
                                ListView {
                                    Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 4
                                    model: barWin.tasksForDate(barWin.selectedDateKey)
                                    delegate: RowLayout {
                                        width: ListView.view.width; spacing: 8
                                        Rectangle { Layout.preferredWidth: 6; Layout.preferredHeight: 6; radius: 3; color: Theme.accent }
                                        Text { Layout.fillWidth: true; text: (modelData.time ? modelData.time + " · " : "") + modelData.text; color: Theme.text; font.pixelSize: 11; elide: Text.ElideRight }
                                        Text { text: "✕"; color: "#52525B"; font.pixelSize: 10; MouseArea { anchors.fill: parent; onClicked: barWin.removeScheduledTask(barWin.selectedDateKey, index) } }
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        Layout.preferredWidth: 254; Layout.fillHeight: true
                        readonly property var weekDays: barWin.weekDaysForOffset(barWin.weekOffset)

                        MouseArea {
                            anchors.fill: parent
                            propagateComposedEvents: true
                            onWheel: wheel => {
                                let dx = Math.abs(wheel.angleDelta.x) >= Math.abs(wheel.angleDelta.y) ? wheel.angleDelta.x : wheel.angleDelta.y
                                if (dx === 0 && wheel.pixelDelta) {
                                    dx = Math.abs(wheel.pixelDelta.x) >= Math.abs(wheel.pixelDelta.y) ? wheel.pixelDelta.x : wheel.pixelDelta.y
                                }
                                if (barWin.weekScrollLocked) { wheel.accepted = true; return }
                                barWin.weekWheelAccum += dx
                                weekWheelReset.restart()
                                if (barWin.weekWheelAccum <= -55) {
                                    barWin.weekOffset += 1; barWin.weekWheelAccum = 0
                                    barWin.weekScrollLocked = true; weekScrollCooldown.restart()
                                } else if (barWin.weekWheelAccum >= 55) {
                                    barWin.weekOffset -= 1; barWin.weekWheelAccum = 0
                                    barWin.weekScrollLocked = true; weekScrollCooldown.restart()
                                }
                                wheel.accepted = true
                            }
                        }

                        ColumnLayout {
                            anchors.fill: parent; spacing: 8
                            Item { Layout.fillHeight: true }
                            Text { Layout.alignment: Qt.AlignHCenter; text: barWin.formatClock12(clock.date); color: Theme.text; font.pixelSize: 28; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: parent.parent.weekDays.length > 3 ? Qt.formatDate(parent.parent.weekDays[3].dateObj, "MMMM yyyy") : Qt.formatDate(clock.date, "MMMM yyyy"); color: Theme.muted; font.pixelSize: 11 }
                            RowLayout {
                                Layout.fillWidth: true; spacing: 4
                                Text { text: "‹"; color: Theme.muted; font.pixelSize: 16; Layout.alignment: Qt.AlignVCenter; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.weekOffset -= 1 } }
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 4
                                    Repeater {
                                        model: parent.parent.parent.parent.weekDays
                                        Rectangle {
                                            Layout.fillWidth: true; Layout.preferredHeight: 44; radius: 10
                                            property bool isSelected: modelData.dateKey === barWin.selectedDateKey
                                            property bool hasTasks: barWin.tasksForDate(modelData.dateKey).length > 0
                                            color: isSelected ? Theme.accent : (modelData.isToday ? "#1E1E22" : "transparent")
                                            Column {
                                                anchors.centerIn: parent; spacing: 2
                                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.label; color: isSelected ? "#000000" : (modelData.isWeekend ? "#E07A85" : Theme.muted); font.pixelSize: 10; font.weight: Font.Medium }
                                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.dayNum; color: isSelected ? "#000000" : (modelData.isWeekend ? "#E07A85" : Theme.text); font.pixelSize: 12; font.weight: (isSelected || modelData.isToday) ? Font.Bold : Font.Normal }
                                            }
                                            Rectangle { visible: hasTasks && !isSelected; width: 4; height: 4; radius: 2; color: Theme.accent; anchors.bottom: parent.bottom; anchors.bottomMargin: 2; anchors.horizontalCenter: parent.horizontalCenter }
                                            MouseArea { anchors.fill: parent; onClicked: { barWin.selectedDateKey = modelData.dateKey; mediaSideList.currentIndex = 1 } }
                                        }
                                    }
                                }
                                Text { text: "›"; color: Theme.muted; font.pixelSize: 16; Layout.alignment: Qt.AlignVCenter; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.weekOffset += 1 } }
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }
                }

                // 3.5 BIG macOS-STYLE CALENDAR (Direct Date+Time+Name Input, Never Auto-Exits)
                RowLayout {
                    id: calRoot
                    anchors.fill: parent; anchors.margins: 20; spacing: 22
                    visible: barWin.activeDrawer === "calendar"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }
                    Keys.onEscapePressed: barWin.activeDrawer = ""

                    ColumnLayout {
                        Layout.preferredWidth: 300; Layout.fillHeight: true; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: "Task Scheduler"; color: Theme.text; font.pixelSize: 16; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Text { text: "✕"; color: Theme.muted; font.pixelSize: 13; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.activeDrawer = "" } }
                        }

                        // Direct Date + Time + Name + Alarm Form
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 112; radius: 14; color: "#141416"
                            property bool alarmOn: true
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 10; spacing: 8
                                TextInput {
                                    id: calTaskInput
                                    Layout.fillWidth: true; color: Theme.text; font.pixelSize: 12; clip: true
                                    Text { text: "Task name..."; color: "#52525B"; visible: parent.text.length === 0 }
                                }
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 6
                                    Rectangle {
                                        Layout.preferredWidth: 102; Layout.preferredHeight: 28; radius: 8; color: "#1E1E24"
                                        TextInput {
                                            id: calDateInput
                                            anchors.centerIn: parent; width: 88; horizontalAlignment: Text.AlignHCenter
                                            text: barWin.selectedDateKey; color: Theme.text; font.pixelSize: 11; clip: true
                                            onTextEdited: if (/^\d{4}-\d{2}-\d{2}$/.test(text.trim())) barWin.selectedDateKey = text.trim()
                                        }
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: 64; Layout.preferredHeight: 28; radius: 8; color: "#1E1E24"
                                        TextInput {
                                            id: calTimeInput
                                            anchors.centerIn: parent; width: 52; horizontalAlignment: Text.AlignHCenter
                                            text: Qt.formatTime(clock.date, "HH:mm"); color: Theme.text; font.pixelSize: 11; clip: true
                                        }
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: 32; Layout.preferredHeight: 28; radius: 8
                                        color: parent.parent.parent.alarmOn ? Theme.accent : "#1E1E24"
                                        Text { anchors.centerIn: parent; text: "󰂚"; color: parent.parent.parent.parent.alarmOn ? "#000000" : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                                        MouseArea { anchors.fill: parent; onClicked: parent.parent.parent.parent.alarmOn = !parent.parent.parent.parent.alarmOn }
                                    }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        Layout.preferredWidth: 58; Layout.preferredHeight: 28; radius: 8; color: Theme.accent
                                        Text { anchors.centerIn: parent; text: "Add"; color: "#000000"; font.pixelSize: 11; font.weight: Font.Bold }
                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: {
                                                barWin.addScheduledTask(calDateInput.text, calTaskInput.text, calTimeInput.text, parent.parent.parent.parent.alarmOn)
                                                calTaskInput.text = ""
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            Text { anchors.centerIn: parent; visible: barWin.tasksForDate(barWin.selectedDateKey).length === 0; text: "No tasks for " + barWin.selectedDateKey; color: Theme.muted; font.pixelSize: 12 }
                            ListView {
                                anchors.fill: parent; clip: true; spacing: 6
                                model: barWin.tasksForDate(barWin.selectedDateKey)
                                delegate: Rectangle {
                                    width: ListView.view.width; height: 40; radius: 10; color: "#121215"
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 8
                                        Text {
                                            text: modelData.done ? "󰄲" : "󰄱"; color: modelData.done ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13
                                            MouseArea { anchors.fill: parent; onClicked: barWin.toggleScheduledTaskDone(barWin.selectedDateKey, index) }
                                        }
                                        Text { visible: modelData.alarm; text: "󰂚"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 11 }
                                        Text { visible: modelData.time !== ""; text: modelData.time; color: Theme.accent; font.pixelSize: 11; font.weight: Font.Bold }
                                        Text { Layout.fillWidth: true; text: modelData.text; color: modelData.done ? Theme.muted : Theme.text; font.strikeout: !!modelData.done; font.pixelSize: 12; elide: Text.ElideRight }
                                        Text { text: "✕"; color: "#52525B"; font.pixelSize: 11; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.removeScheduledTask(barWin.selectedDateKey, index) } }
                                    }
                                }
                            }
                        }
                    }

                    Rectangle { Layout.preferredWidth: 1; Layout.fillHeight: true; color: "#1E1E22" }

                    ColumnLayout {
                        Layout.fillWidth: true; Layout.fillHeight: true; spacing: 12
                        readonly property var monthData: barWin.monthGridForOffset(barWin.calMonthOffset)
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: parent.parent.monthData.title; color: Theme.text; font.pixelSize: 18; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Rectangle { width: 28; height: 26; radius: 8; color: "#141416"; Text { anchors.centerIn: parent; text: "‹"; color: Theme.text; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: barWin.calMonthOffset -= 1 } }
                            Rectangle { width: 54; height: 26; radius: 8; color: "#141416"; Text { anchors.centerIn: parent; text: "Today"; color: Theme.text; font.pixelSize: 11 } MouseArea { anchors.fill: parent; onClicked: { barWin.calMonthOffset = 0; barWin.selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd") } } }
                            Rectangle { width: 28; height: 26; radius: 8; color: "#141416"; Text { anchors.centerIn: parent; text: "›"; color: Theme.text; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: barWin.calMonthOffset += 1 } }
                        }
                        GridLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            columns: 7; columnSpacing: 6; rowSpacing: 6
                            Repeater {
                                model: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                                Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: modelData; color: index >= 5 ? "#E07A85" : Theme.muted; font.pixelSize: 11; font.weight: Font.Medium }
                            }
                            Repeater {
                                model: parent.parent.monthData.cells
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 10
                                    property bool isSelected: modelData.dateKey === barWin.selectedDateKey
                                    property bool hasTasks: barWin.tasksForDate(modelData.dateKey).length > 0
                                    color: isSelected ? Theme.accent : (modelData.isToday ? "#1E1E24" : "#0D0D10")
                                    opacity: modelData.inMonth ? 1.0 : 0.35
                                    Text { anchors.centerIn: parent; text: modelData.dayNum; color: isSelected ? "#000000" : (modelData.isWeekend ? "#E07A85" : Theme.text); font.pixelSize: 13; font.weight: (isSelected || modelData.isToday) ? Font.Bold : Font.Normal }
                                    Rectangle { visible: hasTasks && !isSelected; width: 5; height: 5; radius: 2.5; color: Theme.accent; anchors.bottom: parent.bottom; anchors.bottomMargin: 4; anchors.horizontalCenter: parent.horizontalCenter }
                                    MouseArea { anchors.fill: parent; onClicked: barWin.selectedDateKey = modelData.dateKey }
                                }
                            }
                        }
                    }
                }

                // 3.8 macOS-STYLE POMODORO TIMER + TODAY'S TODOS & SCHEDULED TASKS (Right Half)
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 20; spacing: 14
                    visible: barWin.activeDrawer === "pomodoro"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    RowLayout {
                        Layout.fillWidth: true
                        Text { text: "Focus Timer"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            width: 150; height: 28; radius: 14; color: "#141416"
                            RowLayout {
                                anchors.fill: parent; anchors.margins: 3; spacing: 3
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 11; color: barWin.pomoUiTab === 0 ? "#27272A" : "transparent"
                                    Text { anchors.centerIn: parent; text: "Timer"; color: Theme.text; font.pixelSize: 11; font.weight: Font.Medium }
                                    MouseArea { anchors.fill: parent; onClicked: barWin.pomoUiTab = 0 }
                                }
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 11; color: barWin.pomoUiTab === 1 ? "#27272A" : "transparent"
                                    Text { anchors.centerIn: parent; text: "Stats"; color: Theme.text; font.pixelSize: 11; font.weight: Font.Medium }
                                    MouseArea { anchors.fill: parent; onClicked: barWin.pomoUiTab = 1 }
                                }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Text { text: "✕"; color: Theme.muted; font.pixelSize: 13; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.activeDrawer = "" } }
                    }

                    // Tab 0: Split Timer (Left) + Today's Todos & Calendar Tasks (Right)
                    RowLayout {
                        Layout.fillWidth: true; Layout.fillHeight: true; spacing: 20
                        visible: barWin.pomoUiTab === 0

                        ColumnLayout {
                            Layout.preferredWidth: 300; Layout.fillHeight: true; spacing: 12
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 32; radius: 16; color: "#141416"
                                RowLayout {
                                    anchors.fill: parent; anchors.margins: 4; spacing: 4
                                    Repeater {
                                        model: [{ id: "focus", label: "Pomodoro" }, { id: "short", label: "Short Break" }, { id: "long", label: "Long Break" }]
                                        Rectangle {
                                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 12; color: barWin.pomoPhase === modelData.id ? "#27272A" : "transparent"
                                            Text { anchors.centerIn: parent; text: modelData.label; color: barWin.pomoPhase === modelData.id ? Theme.text : Theme.muted; font.pixelSize: 11; font.weight: Font.Medium }
                                            MouseArea { anchors.fill: parent; onClicked: barWin.switchPomoPhase(modelData.id) }
                                        }
                                    }
                                }
                            }
                            Item { Layout.fillHeight: true }
                            Text { Layout.alignment: Qt.AlignHCenter; text: barWin.formatPomo(barWin.pomoSeconds); color: Theme.text; font.pixelSize: 58; font.weight: Font.Bold }
                            Text { Layout.alignment: Qt.AlignHCenter; text: "Round " + barWin.pomoRound + " · Focus " + barWin.formatHoursMins(barWin.focusSecondsToday); color: Theme.muted; font.pixelSize: 11 }
                            Item { Layout.fillHeight: true }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter; spacing: 14
                                Rectangle { width: 36; height: 36; radius: 18; color: "#141416"; Text { anchors.centerIn: parent; text: "󰑐"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: barWin.switchPomoPhase(barWin.pomoPhase) } }
                                Rectangle {
                                    width: 110; height: 40; radius: 20; color: Theme.accent
                                    Text { anchors.centerIn: parent; text: barWin.pomoRunning ? "Pause" : "Start"; color: "#000000"; font.pixelSize: 13; font.weight: Font.Bold }
                                    MouseArea { anchors.fill: parent; onClicked: { barWin.pomoRunning = !barWin.pomoRunning; if (barWin.pomoRunning && barWin.pomoPhase === "focus") barWin.focusMode = true } }
                                }
                                Rectangle {
                                    width: 36; height: 36; radius: 18; color: "#141416"
                                    Text { anchors.centerIn: parent; text: "󰒭"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 }
                                    MouseArea { anchors.fill: parent; onClicked: { if (barWin.pomoPhase === "focus") barWin.switchPomoPhase("short"); else { barWin.pomoRound++; barWin.switchPomoPhase("focus") } } }
                                }
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter; spacing: 6
                                Repeater {
                                    model: [{ label: "25/5", f: 25, s: 5 }, { label: "45/15", f: 45, s: 15 }, { label: "50/10", f: 50, s: 10 }]
                                    Rectangle {
                                        width: 54; height: 24; radius: 12; color: barWin.pomoFocusMins === modelData.f ? "#27272A" : "#141416"
                                        Text { anchors.centerIn: parent; text: modelData.label; color: Theme.text; font.pixelSize: 10 }
                                        MouseArea { anchors.fill: parent; onClicked: barWin.setPomoPreset(modelData.f, modelData.s) }
                                    }
                                }
                            }
                        }

                        Rectangle { Layout.preferredWidth: 1; Layout.fillHeight: true; color: "#1E1E22" }

                        // Right Half: Today's Scheduled Tasks & Todos (Synced with Calendar & Control Center)
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 8
                            readonly property string todayKey: Qt.formatDate(clock.date, "yyyy-MM-dd")
                            Text { text: "Today's Tasks & Todos"; color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold }

                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                                model: barWin.tasksForDate(parent.todayKey)
                                delegate: Rectangle {
                                    width: ListView.view.width; height: 34; radius: 9; color: "#141416"
                                    property string tKey: Qt.formatDate(clock.date, "yyyy-MM-dd")
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 8
                                        Text {
                                            text: modelData.done ? "󰄲" : "󰄱"; color: modelData.done ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13
                                            MouseArea { anchors.fill: parent; onClicked: barWin.toggleScheduledTaskDone(tKey, index) }
                                        }
                                        Text { visible: modelData.time !== ""; text: modelData.time; color: Theme.accent; font.pixelSize: 10; font.weight: Font.Bold }
                                        Text { Layout.fillWidth: true; text: modelData.text; color: modelData.done ? Theme.muted : Theme.text; font.strikeout: !!modelData.done; font.pixelSize: 11; elide: Text.ElideRight }
                                    }
                                }
                            }

                            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: "#1E1E22" }

                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                                model: barWin.todos
                                delegate: Rectangle {
                                    width: ListView.view.width; height: 34; radius: 9; color: "#141416"
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 8
                                        Text {
                                            text: modelData.done ? "󰄲" : "󰄱"; color: modelData.done ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13
                                            MouseArea { anchors.fill: parent; onClicked: { let copy = barWin.todos.slice(); copy[index] = { text: copy[index].text, done: !copy[index].done }; barWin.todos = copy } }
                                        }
                                        Text { Layout.fillWidth: true; text: modelData.text; color: modelData.done ? Theme.muted : Theme.text; font.strikeout: modelData.done; font.pixelSize: 11; elide: Text.ElideRight }
                                    }
                                }
                            }
                        }
                    }

                    // Tab 1: Focus Over Time Stats
                    ColumnLayout {
                        Layout.fillWidth: true; Layout.fillHeight: true; spacing: 12
                        visible: barWin.pomoUiTab === 1
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 68; radius: 14; color: "#141416"
                            RowLayout {
                                anchors.fill: parent; anchors.margins: 14; spacing: 16
                                Column { Layout.fillWidth: true; Text { text: "Focus Today"; color: Theme.muted; font.pixelSize: 11 } Text { text: barWin.formatHoursMins(barWin.focusSecondsToday); color: Theme.text; font.pixelSize: 18; font.weight: Font.Bold } }
                                Column { Layout.fillWidth: true; Text { text: "Break Today"; color: Theme.muted; font.pixelSize: 11 } Text { text: barWin.formatHoursMins(barWin.breakSecondsToday); color: Theme.text; font.pixelSize: 18; font.weight: Font.Bold } }
                                Column { Layout.fillWidth: true; Text { text: "Rounds"; color: Theme.muted; font.pixelSize: 11 } Text { text: barWin.pomoRound + " / 4"; color: Theme.accent; font.pixelSize: 18; font.weight: Font.Bold } }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 14; color: "#141416"
                            ColumnLayout {
                                anchors.fill: parent; anchors.margins: 14; spacing: 8
                                Text { text: "Focus over time"; color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold }
                                Canvas {
                                    Layout.fillWidth: true; Layout.fillHeight: true; antialiasing: true
                                    onPaint: {
                                        var ctx = getContext("2d"); ctx.reset()
                                        var w = width, h = height - 18, vals = barWin.focusWeekHours, maxV = 4.0, stepX = w / (vals.length - 1)
                                        ctx.strokeStyle = "#3B82F6"; ctx.lineWidth = 2.5; ctx.beginPath()
                                        for (var i = 0; i < vals.length; i++) {
                                            var px = i * stepX, py = h - (Math.min(maxV, vals[i]) / maxV) * (h - 10) - 4
                                            if (i === 0) ctx.moveTo(px, py)
                                            else { var prevX = (i - 1) * stepX, prevY = h - (Math.min(maxV, vals[i - 1]) / maxV) * (h - 10) - 4, cx = (prevX + px) / 2; ctx.bezierCurveTo(cx, prevY, cx, py, px, py) }
                                        }
                                        ctx.stroke(); ctx.lineTo(w, h); ctx.lineTo(0, h); ctx.closePath()
                                        var grad = ctx.createLinearGradient(0, 0, 0, h); grad.addColorStop(0, "rgba(59,130,246,0.32)"); grad.addColorStop(1, "rgba(59,130,246,0.0)")
                                        ctx.fillStyle = grad; ctx.fill()
                                    }
                                }
                                RowLayout { Layout.fillWidth: true; Repeater { model: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]; Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: modelData; color: Theme.muted; font.pixelSize: 10 } } }
                            }
                        }
                    }
                }

                // 4. CONTROL CENTER (Wi-Fi/BT/Audio Output Subpages + Waybar Switch + Notch/Pill Circle)
                Item {
                    anchors.fill: parent; anchors.margins: 16
                    visible: barWin.activeDrawer === "control"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    ColumnLayout {
                        anchors.fill: parent; spacing: 12
                        visible: barWin.ccSubPage === ""

                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            ColumnLayout {
                                Layout.fillWidth: true; spacing: 6
                                ListView {
                                    id: ccTileList
                                    Layout.fillWidth: true; Layout.preferredHeight: 118; clip: true
                                    orientation: ListView.Horizontal; flickableDirection: Flickable.HorizontalFlick
                                    snapMode: ListView.SnapOneItem; highlightMoveDuration: 220
                                    highlightRangeMode: ListView.StrictlyEnforceRange; boundsBehavior: Flickable.StopAtBounds
                                    model: 2; currentIndex: barWin.ccPage
                                    onCurrentIndexChanged: barWin.ccPage = currentIndex

                                    WheelHandler {
                                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                        onWheel: event => {
                                            let dx = event.angleDelta.x
                                            let dy = event.angleDelta.y
                                            if (Math.abs(dx) <= Math.abs(dy) || Math.abs(dx) < 6) return
                                            event.accepted = true
                                            if (dx < -6) ccTileList.currentIndex = 1
                                            else if (dx > 6) ccTileList.currentIndex = 0
                                        }
                                    }

                                    delegate: Item {
                                        width: ccTileList.width; height: ccTileList.height

                                        // Page 0
                                        GridLayout {
                                            anchors.fill: parent; visible: index === 0
                                            columns: 2; columnSpacing: 10; rowSpacing: 10

                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle {
                                                        Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: barWin.wifiEnabled ? Theme.accent : "#27272A"
                                                        Text { anchors.centerIn: parent; text: "󰤨"; color: barWin.wifiEnabled ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 }
                                                        MouseArea { anchors.fill: parent; onClicked: { barWin.wifiEnabled = !barWin.wifiEnabled; Quickshell.execDetached(["nmcli", "radio", "wifi", barWin.wifiEnabled ? "on" : "off"]) } }
                                                    }
                                                    Item {
                                                        Layout.fillWidth: true; Layout.fillHeight: true
                                                        Column { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.right: parent.right; Text { text: "Wi-Fi"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.wifiSsid; color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight; width: parent.width } }
                                                        MouseArea { anchors.fill: parent; onClicked: { barWin.ccSubPage = "wifi"; wifiScanProc.running = true } }
                                                    }
                                                }
                                            }

                                            // Focus Tile: Click Icon = Play/Pause, Click Body = Open Pomodoro UI
                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle {
                                                        Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: (barWin.focusMode || barWin.pomoActive) ? Theme.accent : "#27272A"
                                                        Text { anchors.centerIn: parent; text: "󰍷"; color: (barWin.focusMode || barWin.pomoActive) ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 }
                                                        MouseArea {
                                                            anchors.fill: parent
                                                            onClicked: {
                                                                if (barWin.focusMode || barWin.pomoActive) {
                                                                    barWin.focusMode = false
                                                                    barWin.pomoRunning = false
                                                                    barWin.pomoPhase = "focus"
                                                                    barWin.pomoSeconds = barWin.pomoFocusMins * 60
                                                                } else {
                                                                    barWin.focusMode = true
                                                                    barWin.pomoPhase = "focus"
                                                                    barWin.pomoSeconds = barWin.pomoFocusMins * 60
                                                                    barWin.pomoRunning = true
                                                                }
                                                            }
                                                        }
                                                    }
                                                    Item {
                                                        Layout.fillWidth: true; Layout.fillHeight: true
                                                        Column {
                                                            anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.right: parent.right
                                                            Text { text: "Focus"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold }
                                                            Text { text: barWin.pomoActive ? barWin.formatPomo(barWin.pomoSeconds) : "Pomodoro"; color: barWin.pomoActive ? Theme.accent : Theme.muted; font.pixelSize: 10 }
                                                        }
                                                        MouseArea { anchors.fill: parent; onClicked: barWin.activeDrawer = "pomodoro" }
                                                    }
                                                }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle {
                                                        Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: barWin.btEnabled ? Theme.accent : "#27272A"
                                                        Text { anchors.centerIn: parent; text: "󰂯"; color: barWin.btEnabled ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 }
                                                        MouseArea { anchors.fill: parent; onClicked: { barWin.btEnabled = !barWin.btEnabled; Quickshell.execDetached(["sh", "-c", barWin.btEnabled ? "rfkill unblock bluetooth && bluetoothctl power on" : "bluetoothctl power off"]) } }
                                                    }
                                                    Item {
                                                        Layout.fillWidth: true; Layout.fillHeight: true
                                                        Column { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.right: parent.right; Text { text: "Bluetooth"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.btEnabled ? (barWin.btConnectedName !== "" ? barWin.btConnectedName : "On") : "Off"; color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight; width: parent.width } }
                                                        MouseArea { anchors.fill: parent; onClicked: { barWin.ccSubPage = "bt"; btListProc.running = true } }
                                                    }
                                                }
                                            }

                                            // Power (tuned-adm): Distinct Colors (Perf=Red/Accent, Balanced=Blue, Powersave=Grey)
                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                readonly property bool isPerf: barWin.tunedProfile === "throughput-performance"
                                                readonly property bool isBal: barWin.tunedProfile === "balanced"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle {
                                                        Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19
                                                        color: parent.parent.isPerf ? Theme.accent : (parent.parent.isBal ? Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.35) : "#27272A")
                                                        Behavior on color { ColorAnimation { duration: 150 } }
                                                        Text { anchors.centerIn: parent; text: "󰓅"; color: "#FFFFFF"; font.family: Theme.monoFont; font.pixelSize: 15 }
                                                    }
                                                    Column {
                                                        Layout.fillWidth: true
                                                        Text { text: "Power"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold }
                                                        Text { text: parent.parent.parent.isPerf ? "Performance" : (barWin.tunedProfile === "powersave" ? "Powersave" : "Balanced"); color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight; width: 90 }
                                                    }
                                                }
                                                MouseArea { anchors.fill: parent; onClicked: barWin.cycleTuned() }
                                            }
                                        }

                                        // Page 1 (Hotspot, Airplane, Waybar+SwayNC, Themes)
                                        GridLayout {
                                            anchors.fill: parent; visible: index === 1
                                            columns: 2; columnSpacing: 10; rowSpacing: 10

                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle { Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: barWin.hotspotEnabled ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰀂"; color: barWin.hotspotEnabled ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                    Column { Layout.fillWidth: true; Text { text: "Hotspot"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.hotspotEnabled ? "On" : "Off"; color: barWin.hotspotEnabled ? Theme.accent : Theme.muted; font.pixelSize: 10 } }
                                                }
                                                MouseArea {
                                                    anchors.fill: parent
                                                    onClicked: {
                                                        barWin.hotspotEnabled = !barWin.hotspotEnabled
                                                        Quickshell.execDetached(["sh", "-c", barWin.hotspotEnabled ? "nmcli device wifi hotspot ifname $(nmcli -t -f DEVICE,TYPE dev | awk -F: '$2==\"wifi\"{print $1; exit}') ssid FedoraHotspot password quickshell123" : "nmcli con down Hotspot"])
                                                    }
                                                }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle { Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: barWin.airplaneMode ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰀝"; color: barWin.airplaneMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                    Column { Layout.fillWidth: true; Text { text: "Airplane"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.airplaneMode ? "On" : "Off"; color: Theme.muted; font.pixelSize: 10 } }
                                                }
                                                MouseArea { anchors.fill: parent; onClicked: { barWin.airplaneMode = !barWin.airplaneMode; Quickshell.execDetached(["nmcli", "radio", "all", barWin.airplaneMode ? "off" : "on"]); if (barWin.airplaneMode) { barWin.wifiEnabled = false; barWin.btEnabled = false } } }
                                            }

                                            // Kill Quickshell & Launch Waybar + SwayNC
                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle { Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: "#27272A"; Text { anchors.centerIn: parent; text: "󰍜"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                    Column { Layout.fillWidth: true; Text { text: "Waybar"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: "Switch shell"; color: Theme.muted; font.pixelSize: 10 } }
                                                }
                                                MouseArea { anchors.fill: parent; onClicked: { Quickshell.execDetached(["sh", "-c", "nohup waybar >/dev/null 2>&1 & nohup swaync >/dev/null 2>&1 & sleep 0.15; pkill -x qs; pkill -x quickshell"]); Qt.quit() } }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                                RowLayout {
                                                    anchors.fill: parent; anchors.margins: 8; spacing: 10
                                                    Rectangle { Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: "#27272A"; Text { anchors.centerIn: parent; text: "󰏘"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                                    Column { Layout.fillWidth: true; Text { text: "Themes"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: "Pick style"; color: Theme.muted; font.pixelSize: 10 } }
                                                }
                                                MouseArea { anchors.fill: parent; onClicked: { barWin.themeQuery = ""; barWin.pickerIndex = 0; barWin.updateFilteredThemes(); barWin.activeDrawer = "themes" } }
                                            }
                                        }
                                    }
                                }

                                Row {
                                    Layout.alignment: Qt.AlignHCenter; spacing: 6; height: 10
                                    Item {
                                        width: 18; height: 10
                                        Rectangle {
                                            anchors.centerIn: parent; height: 6; radius: 3
                                            width: barWin.ccPage === 0 ? 16 : 6
                                            color: barWin.ccPage === 0 ? Theme.accent : "#3F3F46"
                                            Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                        }
                                        MouseArea { anchors.fill: parent; onClicked: ccTileList.currentIndex = 0 }
                                    }
                                    Item {
                                        width: 18; height: 10
                                        Rectangle {
                                            anchors.centerIn: parent; height: 6; radius: 3
                                            width: barWin.ccPage === 1 ? 16 : 6
                                            color: barWin.ccPage === 1 ? Theme.accent : "#3F3F46"
                                            Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                        }
                                        MouseArea { anchors.fill: parent; onClicked: ccTileList.currentIndex = 1 }
                                    }
                                }
                            }

                            ColumnLayout {
                                spacing: 10; Layout.alignment: Qt.AlignTop
                                Rectangle {
                                    Layout.preferredWidth: 54; Layout.preferredHeight: 54; radius: 27; color: "#141416"
                                    Text { anchors.centerIn: parent; text: "󰌾"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 16 }
                                    MouseArea { anchors.fill: parent; onClicked: barWin.activeDrawer = "power" }
                                }
                                // Notch <-> Pill Switcher (Replaced LocalSend)
                                Rectangle {
                                    Layout.preferredWidth: 54; Layout.preferredHeight: 54; radius: 27; color: barWin.pillMode ? Theme.accent : "#141416"
                                    Text { anchors.centerIn: parent; text: "󰘖"; color: barWin.pillMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 17 }
                                    MouseArea { anchors.fill: parent; onClicked: barWin.pillMode = !barWin.pillMode }
                                }
                            }
                        }

                        // Draggable Sound Slider + Audio Output Switcher Trigger
                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 4
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: "Sound"; color: Theme.text; font.pixelSize: 11; font.weight: Font.Medium }
                                Item { Layout.fillWidth: true }
                                Text {
                                    text: ""; color: Theme.muted; font.pixelSize: 10
                                    MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: { barWin.ccSubPage = "audio"; audioSinksProc.running = true } }
                                }
                            }
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 24; radius: 12; color: "#18181B"; clip: true
                                readonly property real ratio: soundSliderDrag.pressed ? soundSliderDrag.dragRatio : Math.max(0, Math.min(1, barWin.volumeVal))
                                Rectangle {
                                    height: parent.height; radius: 12; color: Theme.accent
                                    width: Math.max(24, Math.min(parent.width, parent.width * parent.ratio))
                                    Behavior on width { enabled: !soundSliderDrag.pressed; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
                                }
                                Text { anchors.left: parent.left; anchors.leftMargin: 9; anchors.verticalCenter: parent.verticalCenter; text: barWin.audioDeviceGlyph(barWin.volumeMuted); color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 12 }
                                Text { anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter; text: Math.round(parent.ratio * 100) + "%"; color: parent.ratio > 0.85 ? "#000000" : Theme.text; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Timer {
                                    id: volApplyTimer; interval: 55; repeat: false
                                    onTriggered: {
                                        let p = soundSliderDrag.dragRatio
                                        if (barWin.defaultSink && barWin.defaultSink.audio) barWin.defaultSink.audio.volume = p
                                        Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", Math.round(p * 100) + "%"])
                                    }
                                }
                                MouseArea {
                                    id: soundSliderDrag
                                    property real dragRatio: 0
                                    anchors.fill: parent; preventStealing: true; cursorShape: Qt.PointingHandCursor
                                    onPressed: mouse => { dragRatio = Math.max(0, Math.min(1, mouse.x / width)); volApplyTimer.restart() }
                                    onPositionChanged: mouse => { if (pressed) { dragRatio = Math.max(0, Math.min(1, mouse.x / width)); if (!volApplyTimer.running) volApplyTimer.start() } }
                                    onReleased: { volApplyTimer.stop(); if (barWin.defaultSink && barWin.defaultSink.audio) barWin.defaultSink.audio.volume = dragRatio; Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", Math.round(dragRatio * 100) + "%"]) }
                                }
                            }
                        }

                        // Draggable Display Slider
                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 4
                            Text { text: "Display"; color: Theme.text; font.pixelSize: 11; font.weight: Font.Medium }
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 24; radius: 12; color: "#18181B"; clip: true
                                readonly property real ratio: briSliderDrag.pressed ? briSliderDrag.dragRatio : Math.max(0.05, Math.min(1, barWin.brightnessPct / 100.0))
                                Rectangle {
                                    height: parent.height; radius: 12; color: Theme.accent
                                    width: Math.max(24, Math.min(parent.width, parent.width * parent.ratio))
                                    Behavior on width { enabled: !briSliderDrag.pressed; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
                                }
                                Text { anchors.left: parent.left; anchors.leftMargin: 9; anchors.verticalCenter: parent.verticalCenter; text: "󰃠"; color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 12 }
                                Text { anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter; text: Math.round(parent.ratio * 100) + "%"; color: parent.ratio > 0.85 ? "#000000" : Theme.text; font.pixelSize: 10; font.weight: Font.DemiBold }
                                Timer {
                                    id: briApplyTimer; interval: 60; repeat: false
                                    onTriggered: {
                                        let p = Math.round(Math.max(5, Math.min(100, briSliderDrag.dragRatio * 100)))
                                        barWin.brightnessPct = p
                                        Quickshell.execDetached(["brightnessctl", "set", p + "%"])
                                    }
                                }
                                MouseArea {
                                    id: briSliderDrag
                                    property real dragRatio: 0.5
                                    anchors.fill: parent; preventStealing: true; cursorShape: Qt.PointingHandCursor
                                    onPressed: mouse => { dragRatio = Math.max(0.05, Math.min(1, mouse.x / width)); briApplyTimer.restart() }
                                    onPositionChanged: mouse => { if (pressed) { dragRatio = Math.max(0.05, Math.min(1, mouse.x / width)); if (!briApplyTimer.running) briApplyTimer.start() } }
                                    onReleased: { briApplyTimer.stop(); let p = Math.round(Math.max(5, Math.min(100, dragRatio * 100))); barWin.brightnessPct = p; Quickshell.execDetached(["brightnessctl", "set", p + "%"]) }
                                }
                            }
                        }

                        // Swipeable Todos <-> Sleek Notifications Card
                        Rectangle {
                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 18; color: "#0E0E10"; clip: true

                            Row {
                                anchors.top: parent.top; anchors.right: parent.right; anchors.margins: 12; spacing: 6; height: 10; z: 5
                                Item {
                                    width: 18; height: 10
                                    Rectangle {
                                        anchors.centerIn: parent; height: 6; radius: 3
                                        width: barWin.ccTab === 0 ? 16 : 6
                                        color: barWin.ccTab === 0 ? Theme.accent : "#3F3F46"
                                        Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: ccBottomList.currentIndex = 0 }
                                }
                                Item {
                                    width: 18; height: 10
                                    Rectangle {
                                        anchors.centerIn: parent; height: 6; radius: 3
                                        width: barWin.ccTab === 1 ? 16 : 6
                                        color: barWin.ccTab === 1 ? Theme.accent : "#3F3F46"
                                        Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: ccBottomList.currentIndex = 1 }
                                }
                            }

                            ListView {
                                id: ccBottomList
                                anchors.fill: parent; anchors.margins: 12
                                orientation: ListView.Horizontal; flickableDirection: Flickable.HorizontalFlick
                                snapMode: ListView.SnapOneItem; highlightMoveDuration: 220
                                highlightRangeMode: ListView.StrictlyEnforceRange; boundsBehavior: Flickable.StopAtBounds
                                clip: true; model: 2; currentIndex: barWin.ccTab
                                onCurrentIndexChanged: barWin.ccTab = currentIndex

                                WheelHandler {
                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                    onWheel: event => {
                                        let dx = event.angleDelta.x
                                        let dy = event.angleDelta.y
                                        if (Math.abs(dx) <= Math.abs(dy) || Math.abs(dx) < 6) return
                                        event.accepted = true
                                        if (dx < -6) ccBottomList.currentIndex = 1
                                        else if (dx > 6) ccBottomList.currentIndex = 0
                                    }
                                }

                                delegate: Item {
                                    width: ccBottomList.width; height: ccBottomList.height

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
                                        RowLayout {
                                            Layout.fillWidth: true; Layout.rightMargin: 42
                                            Text { text: "Notifications"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold }
                                            Item { Layout.fillWidth: true }
                                            Text {
                                                visible: barWin.notifHistory.length > 0
                                                text: "Clear"; color: Theme.muted; font.pixelSize: 11
                                                MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.clearAllNotifications() }
                                            }
                                        }
                                        Item {
                                            Layout.fillWidth: true; Layout.fillHeight: true
                                            Text { anchors.centerIn: parent; visible: barWin.notifHistory.length === 0; text: "No notifications"; color: Theme.muted; font.pixelSize: 11 }
                                            ListView {
                                                anchors.fill: parent; clip: true; spacing: 6; model: barWin.notifHistory
                                                delegate: ColumnLayout {
                                                    width: ListView.view.width; spacing: 6
                                                    RowLayout {
                                                        Layout.fillWidth: true; spacing: 10
                                                        Rectangle { Layout.preferredWidth: 26; Layout.preferredHeight: 26; radius: 8; color: "#18181B"; Layout.alignment: Qt.AlignTop; Text { anchors.centerIn: parent; text: "󰍡"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 12 } }
                                                        ColumnLayout {
                                                            Layout.fillWidth: true; spacing: 1
                                                            Text { Layout.fillWidth: true; text: modelData.appName + " · " + modelData.timeStr; color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight }
                                                            Text { Layout.fillWidth: true; text: modelData.summary; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold; elide: Text.ElideRight }
                                                            Text { Layout.fillWidth: true; visible: modelData.body !== ""; text: modelData.body; color: Theme.muted; font.pixelSize: 11; elide: Text.ElideRight }
                                                        }
                                                        Text { text: "✕"; color: "#52525B"; font.pixelSize: 11; Layout.alignment: Qt.AlignTop; MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.dismissNotification(modelData.uid) } }
                                                    }
                                                    Rectangle { visible: index < barWin.notifHistory.length - 1; Layout.fillWidth: true; Layout.preferredHeight: 1; color: "#1A1A1E" }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Wi-Fi Subpage
                    ColumnLayout {
                        anchors.fill: parent; visible: barWin.ccSubPage === "wifi"; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Text { text: "←"; color: Theme.text; font.pixelSize: 16; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.ccSubPage = "" } }
                            Text { text: "Wi-Fi Networks"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Text { text: "↻"; color: Theme.accent; font.pixelSize: 15; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: wifiScanProc.running = true } }
                        }
                        ListView {
                            Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                            model: barWin.wifiNetworks
                            delegate: Rectangle {
                                property bool isActiveWifi: modelData.active || (barWin.wifiSsid !== "" && barWin.wifiSsid !== "Disconnected" && modelData.ssid === barWin.wifiSsid)
                                width: ListView.view.width; height: 44; radius: 14; color: isActiveWifi ? "#222226" : "#141416"; border.width: 0
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 10
                                    Text { text: "󰤨"; color: parent.parent.isActiveWifi ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 14 }
                                    Text { Layout.fillWidth: true; text: modelData.ssid; color: Theme.text; font.pixelSize: 12; font.weight: parent.parent.isActiveWifi ? Font.Bold : Font.Normal; elide: Text.ElideRight }
                                    Text { visible: modelData.security !== ""; text: "󰌾"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 11 }
                                    Text { text: modelData.signal + "%"; color: Theme.muted; font.pixelSize: 10 }
                                    Rectangle {
                                        Layout.preferredWidth: 88; Layout.preferredHeight: 26; radius: 13
                                        property bool isAct: parent.parent.isActiveWifi
                                        property bool isConn: barWin.connectingWifiSsid === modelData.ssid
                                        property bool isFail: barWin.failedWifiSsid === modelData.ssid
                                        color: isAct ? Theme.accent : (isFail ? "#3B181C" : (isConn ? Theme.accent : (wifiBtnMa.containsMouse ? "#323236" : "#27272A")))
                                        border.width: 0
                                        Text {
                                            anchors.centerIn: parent
                                            text: parent.isAct ? "Connected" : (parent.isFail ? "Failed" : (parent.isConn ? "Connecting…" : "Connect"))
                                            color: (parent.isAct || parent.isConn) ? "#000000" : (parent.isFail ? "#EF4444" : Theme.text)
                                            font.pixelSize: 10; font.weight: Font.DemiBold
                                        }
                                        MouseArea {
                                            id: wifiBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (wifiConnectProc.running) return
                                                barWin.failedWifiSsid = ""
                                                barWin.connectingWifiSsid = modelData.ssid
                                                wifiConnectProc.targetSsid = modelData.ssid
                                                wifiConnectProc.command = ["nmcli", "dev", "wifi", "connect", modelData.ssid]
                                                wifiConnectProc.running = true
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Bluetooth Subpage
                    ColumnLayout {
                        anchors.fill: parent; visible: barWin.ccSubPage === "bt"; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Text { text: "←"; color: Theme.text; font.pixelSize: 16; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.ccSubPage = "" } }
                            Text { text: "Bluetooth Devices"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Text { text: "Blueman"; color: Theme.muted; font.pixelSize: 11; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: { Quickshell.execDetached(["blueman-manager"]); barWin.activeDrawer = "" } } }
                            Text { text: "↻"; color: Theme.accent; font.pixelSize: 15; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: { Quickshell.execDetached(["sh", "-c", "bluetoothctl --timeout 5 scan on"]); btListProc.running = true } } }
                        }
                        ListView {
                            Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                            model: barWin.btDevices
                            delegate: Rectangle {
                                width: ListView.view.width; height: 44; radius: 14; color: modelData.connected ? "#222226" : "#141416"; border.width: 0
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 10
                                    Text { text: "󰂯"; color: modelData.connected ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 14 }
                                    Text { Layout.fillWidth: true; text: modelData.name; color: Theme.text; font.pixelSize: 12; font.weight: modelData.connected ? Font.Bold : Font.Normal; elide: Text.ElideRight }
                                    Rectangle {
                                        Layout.preferredWidth: 88; Layout.preferredHeight: 26; radius: 13
                                        property bool isConn: barWin.connectingBtMac === modelData.mac
                                        property bool isFail: barWin.failedBtMac === modelData.mac
                                        color: modelData.connected ? Theme.accent : (isFail ? "#3B181C" : (isConn ? Theme.accent : (btBtnMa.containsMouse ? "#323236" : "#27272A")))
                                        border.width: 0
                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.connected ? "Connected" : (parent.isFail ? "Failed" : (parent.isConn ? "Connecting…" : "Connect"))
                                            color: (modelData.connected || parent.isConn) ? "#000000" : (parent.isFail ? "#EF4444" : Theme.text)
                                            font.pixelSize: 10; font.weight: Font.DemiBold
                                        }
                                        MouseArea {
                                            id: btBtnMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (btConnectProc.running) return
                                                barWin.failedBtMac = ""
                                                barWin.connectingBtMac = modelData.mac
                                                btConnectProc.targetMac = modelData.mac
                                                btConnectProc.targetAction = modelData.connected ? "disconnect" : "connect"
                                                btConnectProc.command = ["bluetoothctl", btConnectProc.targetAction, modelData.mac]
                                                btConnectProc.running = true
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Audio Output Device Switcher Subpage
                    ColumnLayout {
                        anchors.fill: parent; visible: barWin.ccSubPage === "audio"; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Text { text: "←"; color: Theme.text; font.pixelSize: 16; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: barWin.ccSubPage = "" } }
                            Text { text: "Audio Output"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Text { text: "↻"; color: Theme.accent; font.pixelSize: 15; MouseArea { anchors.fill: parent; anchors.margins: -4; onClicked: audioSinksProc.running = true } }
                        }
                        ListView {
                            Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                            model: barWin.audioSinks
                            delegate: Rectangle {
                                width: ListView.view.width; height: 46; radius: 12; color: modelData.active ? "#1C1C22" : "#121215"
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 10
                                    Text {
                                        text: modelData.type === "bluetooth" ? "󰂰" : (modelData.type === "headphones" ? "󰋋" : "󰕾")
                                        color: modelData.active ? Theme.accent : Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15
                                    }
                                    Text { Layout.fillWidth: true; text: modelData.desc; color: Theme.text; font.pixelSize: 12; font.weight: modelData.active ? Font.Bold : Font.Normal; elide: Text.ElideRight }
                                    Text { visible: modelData.active; text: "Active"; color: Theme.accent; font.pixelSize: 11 }
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        Quickshell.execDetached(["pactl", "set-default-sink", modelData.name])
                                        barWin.audioOutputType = modelData.type
                                        audioSinksProc.running = true
                                        barWin.ccSubPage = ""
                                    }
                                }
                            }
                        }
                    }
                }

                // 5. LOCK / POWER MENU (Mod+E)
                ColumnLayout {
                    id: powerRoot
                    anchors.fill: parent; anchors.margins: 14; spacing: 8
                    visible: barWin.activeDrawer === "power"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }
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
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 140 } }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 38; radius: 12; color: "#141416"
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                Text { text: "󰍉"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                                TextInput {
                                    id: launcherInput; Layout.fillWidth: true; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; clip: true
                                    onTextChanged: { barWin.launcherQuery = text; barWin.launcherIndex = 0; barWin.updateFilteredApps() }
                                    Text { text: "Search..."; color: Theme.muted; visible: parent.text.length === 0 }
                                    Keys.onUpPressed: { barWin.launcherIndex = Math.max(0, barWin.launcherIndex - 1); launcherList.positionViewAtIndex(barWin.launcherIndex, ListView.Contain) }
                                    Keys.onDownPressed: { barWin.launcherIndex = Math.min(barWin.filteredApps.length - 1, barWin.launcherIndex + 1); launcherList.positionViewAtIndex(barWin.launcherIndex, ListView.Contain) }
                                    Keys.onReturnPressed: { if (barWin.filteredApps[barWin.launcherIndex]) { barWin.filteredApps[barWin.launcherIndex].execute(); launcherInput.text = ""; barWin.activeDrawer = "" } }
                                    Keys.onEscapePressed: { launcherInput.text = ""; barWin.activeDrawer = "" }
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
                                MouseArea { anchors.fill: parent; onClicked: { modelData.execute(); launcherInput.text = ""; barWin.activeDrawer = "" } }
                            }
                        }
                    }
                }

                // 7. CLIPBOARD HISTORY
                Item {
                    anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "clipboard"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 140 } }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 38; radius: 12; color: "#141416"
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
                                        ClippingRectangle { visible: modelData.isImage; Layout.preferredWidth: 44; Layout.preferredHeight: 44; radius: 8; color: "#111113"; Image { anchors.fill: parent; source: modelData.thumb; fillMode: Image.PreserveAspectCrop; asynchronous: true } }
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
                    id: themeRoot; property bool applyPairedWallpaper: true
                    anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "themes"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 140 } }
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
                                Keys.onReturnPressed: { barWin.applyTheme(barWin.filteredThemes[barWin.pickerIndex], themeRoot.applyPairedWallpaper); barWin.activeDrawer = "" }
                                Keys.onEscapePressed: barWin.activeDrawer = ""
                            }
                            Rectangle {
                                width: 88; height: 22; radius: 11
                                color: themeRoot.applyPairedWallpaper ? Theme.accent : "#1C1C20"
                                Text {
                                    anchors.centerIn: parent
                                    text: themeRoot.applyPairedWallpaper ? "Pair Wall" : "Keep Wall"
                                    color: themeRoot.applyPairedWallpaper ? "#000000" : Theme.muted
                                    font.pixelSize: 10; font.weight: Font.DemiBold
                                }
                                MouseArea { anchors.fill: parent; onClicked: themeRoot.applyPairedWallpaper = !themeRoot.applyPairedWallpaper }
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
                                MouseArea { anchors.fill: parent; onClicked: { barWin.pickerIndex = index; barWin.applyTheme(modelData, themeRoot.applyPairedWallpaper); barWin.activeDrawer = "" } }
                            }
                        }
                        Text { Layout.alignment: Qt.AlignRight; text: "Enter to apply"; color: Theme.muted; font.pixelSize: 10 }
                    }
                }

                // 9. WALLPAPER PICKER
                Item {
                    id: wallRoot; anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "wallpapers"
                    property bool matchThemeOnWallpaper: false
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 140 } }
                    Keys.onLeftPressed: { barWin.pickerIndex = Math.max(0, barWin.pickerIndex - 1); wallList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    Keys.onRightPressed: { barWin.pickerIndex = Math.min(wallpaperModel.count - 1, barWin.pickerIndex + 1); wallList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    Keys.onReturnPressed: { barWin.applyWallpaper(wallpaperModel.get(barWin.pickerIndex, "filePath"), wallRoot.matchThemeOnWallpaper); barWin.activeDrawer = "" }
                    Keys.onEscapePressed: barWin.activeDrawer = ""
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Text { text: "Wallpaper"; color: Theme.text; font.pixelSize: 14; font.weight: Font.DemiBold }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                width: 98; height: 22; radius: 11
                                color: wallRoot.matchThemeOnWallpaper ? Theme.accent : "#1C1C20"
                                Text {
                                    anchors.centerIn: parent
                                    text: wallRoot.matchThemeOnWallpaper ? "Match Theme" : "Keep Theme"
                                    color: wallRoot.matchThemeOnWallpaper ? "#000000" : Theme.muted
                                    font.pixelSize: 10; font.weight: Font.DemiBold
                                }
                                MouseArea { anchors.fill: parent; onClicked: wallRoot.matchThemeOnWallpaper = !wallRoot.matchThemeOnWallpaper }
                            }
                            Text { text: "swaybg"; color: Theme.muted; font.pixelSize: 11 }
                        }
                        ListView {
                            id: wallList; Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: wallpaperModel; currentIndex: barWin.pickerIndex
                            delegate: ClippingRectangle {
                                width: 170; height: 98; radius: 12; border.width: index === barWin.pickerIndex ? 2 : 0; border.color: Theme.accent
                                Image { anchors.fill: parent; source: fileUrl; fillMode: Image.PreserveAspectCrop; asynchronous: true }
                                MouseArea { anchors.fill: parent; onClicked: { barWin.pickerIndex = index; barWin.applyWallpaper(filePath, wallRoot.matchThemeOnWallpaper); barWin.activeDrawer = "" } }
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
    // 3. TOP-RIGHT DYNAMIC AUDIO + CPU + RAM MODULE
    // =========================================================================
    PanelWindow {
        id: sysWin
        visible: !barWin.isFullscreen
        anchors.top: true; anchors.right: true
        margins.top: 0; margins.right: barWin.pillMode ? 10 : 3
        implicitWidth: 360; implicitHeight: 210
        exclusiveZone: -1; color: "transparent"

        WlrLayershell.namespace: "sane-sysmon"
        WlrLayershell.layer: WlrLayer.Overlay
        mask: Region { item: sysContainer }

        property int totalCpuPct: 0
        property int ramPct: 0
        property var topCpuApps: []
        property var topMemApps: []
        property var audioStreams: []
        property var prevCpuStats: ({})
        property string sysHoverTab: "" // "", "vol", "cpu", "ram"

        Timer {
            id: sysCollapseTimer; interval: 220
            onTriggered: if (!sysContainerHover.hovered) sysWin.sysHoverTab = ""
        }

        Timer {
            interval: sysWin.sysHoverTab !== "" ? 1400 : 3000
            running: true; repeat: true; triggeredOnStart: true
            onTriggered: {
                sysStatProc.running = true
                if (sysWin.sysHoverTab === "vol") audioStreamsProc.running = true
            }
        }

        onSysHoverTabChanged: {
            if (sysHoverTab === "vol") audioStreamsProc.running = true
            else if (sysHoverTab !== "") sysStatProc.running = true
        }

        Process {
            id: sysStatProc
            command: ["sh", "-c", "head -n 1 /proc/stat; echo '---RAM---'; free -m | awk '/Mem:/ {printf \"%d\", $3*100/$2}'; echo ''; echo '---CPUAPPS---'; ps -eo comm,%cpu --sort=-%cpu --no-headers | head -n 5; echo '---MEMAPPS---'; ps -eo comm,rss --sort=-rss --no-headers | head -n 5"]
            stdout: StdioCollector {
                onStreamFinished: {
                    let parts = text.split("---RAM---")
                    if (parts.length < 2) return
                    let cols = parts[0].trim().split(/\s+/)
                    if (cols.length >= 8) {
                        let total = (parseInt(cols[1])||0) + (parseInt(cols[2])||0) + (parseInt(cols[3])||0) + (parseInt(cols[4])||0) + (parseInt(cols[5])||0) + (parseInt(cols[6])||0) + (parseInt(cols[7])||0)
                        let active = total - (parseInt(cols[4])||0) - (parseInt(cols[5])||0)
                        if (sysWin.prevCpuStats.cpu) {
                            let dt = total - sysWin.prevCpuStats.cpu.t
                            let da = active - sysWin.prevCpuStats.cpu.a
                            if (dt > 0) sysWin.totalCpuPct = Math.round((da * 100) / dt)
                        }
                        sysWin.prevCpuStats = { cpu: { t: total, a: active } }
                    }
                    let rest = parts[1].split("---CPUAPPS---")
                    sysWin.ramPct = parseInt(rest[0].trim()) || 0
                    if (rest.length > 1) {
                        let appParts = rest[1].split("---MEMAPPS---")
                        let cLines = appParts[0].trim().split("\n")
                        let cList = []
                        for (let i = 0; i < cLines.length; i++) {
                            let c = cLines[i].trim().split(/\s+/)
                            if (c.length >= 2) cList.push({ name: c[0], pct: parseFloat(c[1]) || 0 })
                        }
                        sysWin.topCpuApps = cList
                        if (appParts.length > 1) {
                            let mLines = appParts[1].trim().split("\n")
                            let mList = []
                            for (let j = 0; j < mLines.length; j++) {
                                let m = mLines[j].trim().split(/\s+/)
                                if (m.length >= 2) mList.push({ name: m[0], mb: Math.round((parseInt(m[1]) || 0) / 1024) })
                            }
                            sysWin.topMemApps = mList
                        }
                    }
                }
            }
        }

        Process {
            id: audioStreamsProc
            command: ["python3", "-c", "import subprocess, json\ntry:\n data = json.loads(subprocess.check_output(['pactl', '-f', 'json', 'list', 'sink-inputs']))\n for s in data:\n  props = s.get('properties', {})\n  name = props.get('application.name') or props.get('media.name') or 'Audio'\n  vol = 100\n  vmap = s.get('volume', {})\n  for k, v in vmap.items():\n   vp = v.get('value_percent', '100%').replace('%', '')\n   vol = int(vp) if vp.isdigit() else 100\n   break\n  print(f\"{s['index']}|{1 if s.get('mute') else 0}|{min(100,max(0,vol))}|{name}\")\nexcept Exception:\n pass"]
            stdout: StdioCollector {
                onStreamFinished: {
                    let lines = text.trim().split("\n")
                    let list = []
                    for (let i = 0; i < lines.length; i++) {
                        let p = lines[i].split("|")
                        if (p.length < 4 || !p[0]) continue
                        list.push({ id: p[0].trim(), muted: p[1].trim() === "1", vol: parseInt(p[2]) || 0, name: p[3].trim() })
                    }
                    sysWin.audioStreams = list
                }
            }
        }

        Item {
            id: sysContainer
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 4 : 0
            anchors.right: parent.right
            width: sysPill.width + (!barWin.pillMode ? 18 : 0)
            height: sysPill.height + (!barWin.pillMode ? 18 : 0)
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

            HoverHandler {
                id: sysContainerHover
                onHoveredChanged: if (!hovered) sysCollapseTimer.restart()
            }

            // Left concave ear connecting sysPill to the 6px top bezel
            Canvas {
                visible: !barWin.pillMode
                anchors.right: sysPill.left; anchors.rightMargin: -1; anchors.top: sysPill.top; anchors.topMargin: 6
                width: 19; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(19, 0); ctx.lineTo(19, 18)
                    ctx.lineTo(18, 18); ctx.arc(0, 18, 18, 0, -Math.PI / 2, true)
                    ctx.closePath(); ctx.fill()
                }
            }
            // Bottom-right concave corner connecting sysPill to the 6px right bezel
            Canvas {
                visible: !barWin.pillMode
                anchors.top: sysPill.bottom; anchors.topMargin: -1; anchors.right: sysPill.right
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = "#000000"
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(18, 0); ctx.lineTo(18, 19)
                    ctx.lineTo(17, 19); ctx.arc(0, 19, 18, 0, -Math.PI / 2, true)
                    ctx.closePath(); ctx.fill()
                }
            }

            Rectangle {
                id: sysPill
                anchors.top: parent.top; anchors.right: parent.right
                width: sysWin.sysHoverTab !== "" ? 300 : 254
                height: sysWin.sysHoverTab !== "" ? 184 : (barWin.pillMode ? 38 : 44)
                topLeftRadius: barWin.pillMode ? 19 : 0; topRightRadius: barWin.pillMode ? 19 : 0
                bottomLeftRadius: barWin.pillMode ? 19 : 18
                bottomRightRadius: barWin.pillMode ? 19 : 0
                color: "#000000"
                clip: true
                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }
                Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

                RowLayout {
                    id: topSegBar
                    anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                    anchors.leftMargin: 12; anchors.rightMargin: 12
                    height: barWin.pillMode ? 38 : 44; spacing: 10

                    // VOL Segment (Click = Open Audio Output Switcher, Right-Click = Mute)
                    Item {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        RowLayout {
                            anchors.centerIn: parent; spacing: 6
                            Text { text: barWin.audioDeviceGlyph(barWin.volumeMuted); color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 12; Layout.alignment: Qt.AlignVCenter }
                            Text { text: Math.round(barWin.volumeVal * 100) + "%"; color: sysWin.sysHoverTab === "vol" ? Theme.accent : Theme.text; font.pixelSize: 12; font.weight: Font.Bold; Layout.alignment: Qt.AlignVCenter }
                        }
                        MouseArea {
                            anchors.fill: parent; hoverEnabled: true; acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onEntered: { sysCollapseTimer.stop(); sysWin.sysHoverTab = "vol" }
                            onClicked: mouse => {
                                if (mouse.button === Qt.RightButton) Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"])
                                else { barWin.activeDrawer = "control"; barWin.ccSubPage = "audio"; audioSinksProc.running = true }
                            }
                        }
                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                let step = event.angleDelta.y > 0 ? "5%+" : "5%-"
                                Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", step])
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        RowLayout {
                            anchors.centerIn: parent; spacing: 4
                            Text { text: "CPU"; color: Theme.muted; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter }
                            Text { text: sysWin.totalCpuPct + "%"; color: sysWin.sysHoverTab === "cpu" ? Theme.accent : Theme.text; font.pixelSize: 12; font.weight: Font.Bold; Layout.alignment: Qt.AlignVCenter }
                        }
                        MouseArea { anchors.fill: parent; hoverEnabled: true; onEntered: { sysCollapseTimer.stop(); sysWin.sysHoverTab = "cpu" } }
                    }

                    Item {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        RowLayout {
                            anchors.centerIn: parent; spacing: 4
                            Text { text: "RAM"; color: Theme.muted; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter }
                            Text { text: sysWin.ramPct + "%"; color: sysWin.sysHoverTab === "ram" ? Theme.accent : Theme.text; font.pixelSize: 12; font.weight: Font.Bold; Layout.alignment: Qt.AlignVCenter }
                        }
                        MouseArea { anchors.fill: parent; hoverEnabled: true; onEntered: { sysCollapseTimer.stop(); sysWin.sysHoverTab = "ram" } }
                    }
                }

                Item {
                    anchors.top: topSegBar.bottom; anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                    anchors.leftMargin: 14; anchors.rightMargin: 14; anchors.bottomMargin: 12
                    visible: sysWin.sysHoverTab !== ""

                    ColumnLayout {
                        anchors.fill: parent; spacing: 6; visible: sysWin.sysHoverTab === "vol"
                        Text { text: "Audio Apps"; color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            Text { anchors.centerIn: parent; visible: sysWin.audioStreams.length === 0; text: "No active audio streams"; color: Theme.muted; font.pixelSize: 11 }
                            ListView {
                                anchors.fill: parent; clip: true; spacing: 6; model: sysWin.audioStreams
                                delegate: RowLayout {
                                    width: ListView.view.width; spacing: 8
                                    Text { Layout.preferredWidth: 80; text: modelData.name; color: Theme.text; font.pixelSize: 11; elide: Text.ElideRight }
                                    Rectangle {
                                        Layout.fillWidth: true; Layout.preferredHeight: 14; radius: 7; color: "#18181B"
                                        Rectangle { height: parent.height; radius: 7; color: modelData.muted ? "#52525B" : Theme.accent; width: parent.width * (modelData.vol / 100.0) }
                                        MouseArea {
                                            anchors.fill: parent; preventStealing: true
                                            function setAppVol(mx) {
                                                let p = Math.round(Math.max(0, Math.min(100, (mx / width) * 100)))
                                                Quickshell.execDetached(["pactl", "set-sink-input-volume", modelData.id, p + "%"])
                                                audioStreamsProc.running = true
                                            }
                                            onPressed: mouse => setAppVol(mouse.x)
                                            onPositionChanged: mouse => { if (pressed) setAppVol(mouse.x) }
                                        }
                                    }
                                    Text { Layout.preferredWidth: 32; text: modelData.vol + "%"; color: Theme.muted; font.pixelSize: 10; horizontalAlignment: Text.AlignRight }
                                }
                            }
                        }
                    }

                    ColumnLayout {
                        anchors.fill: parent; spacing: 5; visible: sysWin.sysHoverTab === "cpu"
                        Text { text: "Top CPU Apps"; color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold }
                        Repeater {
                            model: sysWin.topCpuApps
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
                                Text { Layout.fillWidth: true; text: modelData.name; color: Theme.text; font.pixelSize: 11; elide: Text.ElideRight }
                                Rectangle { Layout.preferredWidth: 70; Layout.preferredHeight: 5; radius: 2.5; color: "#1E1E22"; Rectangle { height: parent.height; radius: 2.5; color: Theme.accent; width: parent.width * Math.min(1, modelData.pct / 100.0) } }
                                Text { Layout.preferredWidth: 38; text: modelData.pct.toFixed(1) + "%"; color: Theme.muted; font.pixelSize: 10; horizontalAlignment: Text.AlignRight }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }

                    ColumnLayout {
                        anchors.fill: parent; spacing: 5; visible: sysWin.sysHoverTab === "ram"
                        Text { text: "Top Memory Apps"; color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold }
                        Repeater {
                            model: sysWin.topMemApps
                            RowLayout {
                                Layout.fillWidth: true; spacing: 8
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
