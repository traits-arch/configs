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
    readonly property bool isHovered: ((barIsHovered && (!barWin.hasMedia || barWin.focusMode)) || forceHoverMenu) && !drawerOpen && osdMode === "" && activeNotif === null && ringingReminder === null
    readonly property bool isMediaHovered: barIsHovered && barWin.hasMedia && !barWin.focusMode && !drawerOpen && osdMode === "" && activeNotif === null && ringingReminder === null && !forceHoverMenu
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
        else if (activeDrawer === "themes") { themeStep = "categories"; Qt.callLater(() => themeRoot.forceActiveFocus()) }
        else if (activeDrawer === "wallpapers") { wallStep = "categories"; Qt.callLater(() => wallRoot.forceActiveFocus()) }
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
        barWin.pomoSeconds = focusM * 60
    }

    function switchPomoPhase(phase) {
        barWin.pomoPhase = phase
        barWin.pomoRunning = false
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

    function triggerReminderRing(taskObj, dateKey, idx, nowObj) {
        Quickshell.execDetached(["sh", "-c", "pw-play /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga 2>/dev/null || paplay /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga 2>/dev/null"])
        barWin.ringingReminder = {
            dateKey: dateKey,
            idx: idx,
            title: taskObj.text,
            time: taskObj.time,
            recurring: !!taskObj.recurring,
            remindBefore: taskObj.remindBefore || 0,
            subtitle: (taskObj.remindBefore > 0 ? ("In " + taskObj.remindBefore + " min · ") : "Now · ") + taskObj.time + (taskObj.recurring ? " · Daily" : "")
        }
    }
    function snoozeRingingReminder(minutes) {
        if (!barWin.ringingReminder) return
        let now = new Date()
        now.setMinutes(now.getMinutes() + minutes)
        let newHHMM = Qt.formatTime(now, "HH:mm")
        let todayKey = Qt.formatDate(now, "yyyy-MM-dd")
        let r = barWin.ringingReminder
        barWin.addScheduledTask(todayKey, r.title, newHHMM, true, false, 0)
        barWin.ringingReminder = null
    }
    Timer {
        interval: 10000; running: true; repeat: true
        onTriggered: {
            let now = new Date()
            let todayKey = Qt.formatDate(now, "yyyy-MM-dd")
            let nowMins = now.getHours() * 60 + now.getMinutes()
            let keys = Object.keys(barWin.scheduledTasks)
            let changed = false
            let copyMap = Object.assign({}, barWin.scheduledTasks)
            for (let k = 0; k < keys.length; k++) {
                let key = keys[k]
                let list = copyMap[key]
                if (!list || list.length === 0) continue
                let copyList = list.slice()
                let listChanged = false
                for (let i = 0; i < copyList.length; i++) {
                    let t = copyList[i]
                    if (!t.alarm || t.done || !t.time) continue
                    let isToday = (key === todayKey)
                    let isRecurring = !!t.recurring
                    if (!isToday && !isRecurring) continue
                    if (isRecurring && t.lastFiredDate === todayKey) continue
                    if (!isRecurring && t.fired) continue
                    let parts = t.time.split(":")
                    if (parts.length !== 2) continue
                    let targetMins = parseInt(parts[0]) * 60 + parseInt(parts[1]) - (t.remindBefore || 0)
                    if (targetMins < 0) targetMins += 1440
                    if (nowMins === targetMins) {
                        copyList[i] = Object.assign({}, t, { fired: !isRecurring, lastFiredDate: todayKey })
                        listChanged = true; changed = true
                        barWin.triggerReminderRing(t, key, i, now)
                    }
                }
                if (listChanged) copyMap[key] = copyList
            }
            if (changed) barWin.scheduledTasks = copyMap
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
    function addScheduledTask(key, text, timeStr, alarmOn, recurring, remindBefore) {
        if (!text || text.trim() === "") return
        let useKey = (key && /^\d{4}-\d{2}-\d{2}$/.test(key.trim())) ? key.trim() : barWin.selectedDateKey
        let copy = Object.assign({}, barWin.scheduledTasks)
        let list = copy[useKey] ? copy[useKey].slice() : []
        list.push({
            text: text.trim(),
            time: (timeStr || "").trim(),
            alarm: !!alarmOn,
            recurring: !!recurring,
            remindBefore: remindBefore ? parseInt(remindBefore) : 0,
            fired: false,
            lastFiredDate: "",
            done: false
        })
        copy[useKey] = list
        barWin.scheduledTasks = copy
        barWin.selectedDateKey = useKey
    }
    function toggleScheduledTaskDone(key, idx) {
        let copy = Object.assign({}, barWin.scheduledTasks)
        if (!copy[key] || !copy[key][idx]) return
        let list = copy[key].slice()
        let item = list[idx]
        list[idx] = Object.assign({}, item, { done: !item.done })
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
    property string themeCategory: "Manga"
    property bool lightMode: false
    property var baseThemeObj: null
    property string themeStep: "categories"
    property int themeCatIndex: 0
    property string wallStep: "categories"
    property int wallCatIndex: 0
    property string wallCategory: "Manga"
    property var filteredWallpapers: []
    property var ringingReminder: null
    property bool sideCalRecurring: false
    property int sideCalRemindBefore: 0
    readonly property var themeCategories: ["Manga", "Mono", "Blue", "Green", "Red", "Colourful", "Golden"]
    readonly property var wallCategories: ["Manga", "Anime", "Colourful", "Abstract", "Art", "Background", "Games"]
    function updateFilteredWallpapers() {
        let out = []
        let cat = barWin.wallCategory
        for (let i = 0; i < barWin.allThemes.length; i++) {
            let t = barWin.allThemes[i]
            if (t.wallpaper && t.wallCat === cat) out.push(t)
        }
        out.sort(function(a, b) { return (a.wallOrder || 999) - (b.wallOrder || 999) })
        barWin.filteredWallpapers = out
        if (barWin.pickerIndex >= out.length) barWin.pickerIndex = Math.max(0, out.length - 1)
    }
    property var allThemes: [
        { "id": "pure-bw-mono", "name": "Pure Black & White", "category": "Mono", "wallpaper": "/home/xal/Downloads/wallpapers/a_screen_shot_of_a_computer_01.jpg", "bg": "#0A0A0C", "surface": "#18181C", "border": "#4DFFFFFF", "accent": "#F4F4F5", "text": "#FFFFFF", "muted": "#9CA3AF" },
        { "id": "moonlit-beach", "name": "Moonlit Beach", "category": "Greenish", "wallpaper": "/home/xal/Downloads/wallpapers/a_beach_with_palm_trees_and_a_moon.png", "bg": "#112640", "surface": "#1A375C", "border": "#665EB8FF", "accent": "#63C5FF", "text": "#F0F7FF", "muted": "#8EB4DB" }
    ]
    property var filteredThemes: []

    function updateFilteredThemes() {
        let out = []
        let q = barWin.themeQuery.toLowerCase()
        let cat = barWin.themeCategory
        for (let i = 0; i < barWin.allThemes.length; i++) {
            let t = barWin.allThemes[i]
            let tc = t.themeCat || t.category || ""
            let catOk = (cat === "All" || tc === cat)
            let qOk = (q === "" || t.name.toLowerCase().indexOf(q) !== -1 || tc.toLowerCase().indexOf(q) !== -1)
            if (catOk && qOk) out.push(t)
        }
        out.sort(function(a, b) { return (a.themeOrder || 999) - (b.themeOrder || 999) })
        barWin.filteredThemes = out
        if (barWin.pickerIndex >= out.length) barWin.pickerIndex = Math.max(0, out.length - 1)
    }

    Component.onCompleted: {
        updateFilteredApps()
        updateFilteredThemes()
        themesLoadProc.running = true
        audioSinksProc.running = true
        Quickshell.execDetached(["pkill", "swaybg"])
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

    // --- Side Floating Drawers (Left: Weather + Calendar, Right: Todos) ---
    property bool rightTodoOpen: false
    property bool leftWeatherOpen: false
    property bool leftCalOpen: false
    property int sideCalOffset: 0
    onLeftCalOpenChanged: {
        if (!leftCalOpen) {
            sideCalOffset = 0
            selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd")
        }
    }
    property bool workspaceIsEmpty: false
    property real weatherSunProgress: 0.5 // 0=sunrise, 1=sunset

    // --- Digital Wellbeing (daily per-app screen time) ---
    property var appUsageMap: ({})
    property var appUsageList: []
    property int totalScreenSec: 0
    property string wellbeingDayKey: Qt.formatDate(new Date(), "yyyy-MM-dd")

    function formatScreenTime(sec) {
        let s = Math.max(0, Math.floor(sec))
        let h = Math.floor(s / 3600)
        let m = Math.floor((s % 3600) / 60)
        if (h > 0) return h + "h " + m + "m"
        if (m > 0) return m + "m"
        return s + "s"
    }

    function parseTimeToMins(t12) {
        if (!t12 || t12.indexOf(":") === -1) return -1
        let m = t12.trim().match(/^(\d+):(\d+)\s*(AM|PM)$/i)
        if (!m) return -1
        let h = parseInt(m[1]) % 12
        if (m[3].toUpperCase() === "PM") h += 12
        return h * 60 + parseInt(m[2])
    }

    function updateSunProgress() {
        let sr = barWin.parseTimeToMins(barWin.weatherSunrise)
        let ss = barWin.parseTimeToMins(barWin.weatherSunset)
        if (sr < 0 || ss <= sr) { barWin.weatherSunProgress = -1; return }
        let now = new Date()
        let cur = now.getHours() * 60 + now.getMinutes()
        if (cur < sr || cur > ss) { barWin.weatherSunProgress = -1; return }
        barWin.weatherSunProgress = Math.max(0, Math.min(1, (cur - sr) / (ss - sr)))
    }

    // --- Idle & Lock state (pauses Digital Wellbeing when locked or idle >= 10m) ---
    property bool userLocked: false
    property bool userIdle: false
    readonly property bool isIdleOrLocked: barWin.userLocked || barWin.userIdle

    Timer {
        id: wellbeingTimer
        interval: 1000; running: true; repeat: true
        onTriggered: {
            if ((new Date()).getSeconds() === 0) barWin.updateSunProgress()
            if (barWin.isIdleOrLocked) return
            let today = Qt.formatDate(new Date(), "yyyy-MM-dd")
            if (today !== barWin.wellbeingDayKey) {
                barWin.wellbeingDayKey = today
                barWin.appUsageMap = ({})
                barWin.appUsageList = []
                barWin.totalScreenSec = 0
            }
            let fid = (NiriService.focusedAppId || "").trim()
            let fidLow = fid.toLowerCase()
            let ignoredSys = (
                fidLow === "" ||
                fidLow.indexOf("quickshell") !== -1 ||
                fidLow.indexOf("portal") !== -1 ||
                fidLow.indexOf("polkit") !== -1 ||
                fidLow.indexOf("pavucontrol") !== -1 ||
                fidLow.indexOf("nm-connection") !== -1 ||
                fidLow.indexOf("blueman") !== -1 ||
                fidLow.indexOf("lxappearance") !== -1 ||
                fidLow.indexOf("sane-niri") !== -1 ||
                fidLow.indexOf("hyprlock") !== -1 ||
                fidLow.indexOf("swaylock") !== -1 ||
                fidLow === "niri" || fidLow === "qs"
            )
            if (!ignoredSys) {
                let name = fid.split(".").pop()
                if (!name) name = fid
                let map = barWin.appUsageMap
                map[name] = (map[name] || 0) + 1
                barWin.appUsageMap = map
                barWin.totalScreenSec += 1
                if (barWin.totalScreenSec % 3 === 0 || barWin.appUsageList.length === 0) {
                    let arr = []
                    for (let k in map) arr.push({ name: k, sec: map[k] })
                    arr.sort((a, b) => b.sec - a.sec)
                    barWin.appUsageList = arr.slice(0, 6)
                }
            }
        }
    }

    Process {
        id: wsEmptyCheckProc
        command: ["sh", "-c", "niri msg --json workspaces 2>/dev/null; echo '---WINS---'; niri msg --json windows 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    let parts = text.split("---WINS---")
                    if (parts.length < 2) return
                    let wsArr = JSON.parse(parts[0].trim() || "[]")
                    let winArr = JSON.parse(parts[1].trim() || "[]")
                    let activeWsId = -1
                    for (let i = 0; i < wsArr.length; i++) {
                        if (wsArr[i].is_focused) { activeWsId = wsArr[i].id; break }
                    }
                    if (activeWsId === -1 && wsArr.length > 0) {
                        for (let j = 0; j < wsArr.length; j++) {
                            if (wsArr[j].is_active) { activeWsId = wsArr[j].id; break }
                        }
                    }
                    let count = 0
                    for (let k = 0; k < winArr.length; k++) {
                        if (winArr[k].workspace_id === activeWsId) count++
                    }
                    let empty = (activeWsId !== -1 && count === 0)
                    if (empty !== barWin.workspaceIsEmpty) {
                        barWin.workspaceIsEmpty = empty
                        if (empty) {
                            barWin.leftWeatherOpen = true
                            barWin.leftCalOpen = true
                            barWin.rightTodoOpen = true
                            weatherFetchProc.running = true
                        } else {
                            barWin.leftWeatherOpen = false
                            barWin.leftCalOpen = false
                            barWin.rightTodoOpen = false
                        }
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 1200; running: true; repeat: true
        onTriggered: wsEmptyCheckProc.running = true
    }

    // --- Weather (Ludhiana, Punjab via Open-Meteo) ---
    property string weatherTemp: "--°"
    property string weatherFeelsLike: "--°"
    property string weatherHumidity: "--%"
    property string weatherWind: "-- km/h"
    property string weatherDesc: "Loading..."
    property int weatherCode: 0
    property string weatherSunrise: "--:--"
    property string weatherSunset: "--:--"
    property var weatherHourly: []

    function weatherGlyph(code, isNight) {
        if (code === 0) return isNight ? "󰖔" : "󰖙"
        if (code <= 3) return isNight ? "󰼱" : "󰖕"
        if (code <= 48) return "󰖑"
        if (code <= 67) return "󰖗"
        if (code <= 77) return "󰖘"
        if (code <= 82) return "󰖖"
        if (code <= 86) return "󰼶"
        return "󰖓"
    }

    function weatherLabel(code) {
        if (code === 0) return "Clear Sky"
        if (code === 1) return "Mainly Clear"
        if (code === 2) return "Partly Cloudy"
        if (code === 3) return "Overcast"
        if (code <= 48) return "Foggy"
        if (code <= 55) return "Drizzle"
        if (code <= 65) return "Rain"
        if (code <= 77) return "Snow"
        if (code <= 82) return "Showers"
        return "Thunderstorm"
    }

    function formatIsoTime12(isoStr) {
        if (!isoStr || isoStr.indexOf("T") === -1) return "--:--"
        let hm = isoStr.split("T")[1].slice(0, 5).split(":")
        let h = parseInt(hm[0]) || 0
        let m = hm[1] || "00"
        let ap = h >= 12 ? "PM" : "AM"
        let h12 = h % 12 === 0 ? 12 : (h % 12)
        return h12 + ":" + m + " " + ap
    }

    function formatHourLabel(isoStr) {
        if (!isoStr || isoStr.indexOf("T") === -1) return ""
        let h = parseInt(isoStr.split("T")[1].slice(0, 2)) || 0
        let ap = h >= 12 ? "p" : "a"
        let h12 = h % 12 === 0 ? 12 : (h % 12)
        return h12 + ap
    }

    function sideCalCells(monthOffset) {
        let base = new Date()
        let first = new Date(base.getFullYear(), base.getMonth() + monthOffset, 1)
        let startDay = first.getDay()
        let daysInMonth = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate()
        let prevMonthDays = new Date(first.getFullYear(), first.getMonth(), 0).getDate()
        let todayKey = Qt.formatDate(new Date(), "yyyy-MM-dd")
        let cells = []
        for (let i = startDay - 1; i >= 0; i--) {
            let d = new Date(first.getFullYear(), first.getMonth() - 1, prevMonthDays - i)
            cells.push({ day: d.getDate(), inMonth: false, isToday: false, dateKey: Qt.formatDate(d, "yyyy-MM-dd") })
        }
        for (let dNum = 1; dNum <= daysInMonth; dNum++) {
            let d = new Date(first.getFullYear(), first.getMonth(), dNum)
            let k = Qt.formatDate(d, "yyyy-MM-dd")
            cells.push({ day: dNum, inMonth: true, isToday: k === todayKey, dateKey: k })
        }
        let rem = (7 - (cells.length % 7)) % 7
        for (let n = 1; n <= rem; n++) {
            let d = new Date(first.getFullYear(), first.getMonth() + 1, n)
            cells.push({ day: n, inMonth: false, isToday: false, dateKey: Qt.formatDate(d, "yyyy-MM-dd") })
        }
        return cells
    }

    Process {
        id: weatherFetchProc
        running: true
        command: ["curl", "-s", "--max-time", "10", "https://api.open-meteo.com/v1/forecast?latitude=30.9010&longitude=75.8573&current=temperature_2m,relative_humidity_2m,apparent_temperature,wind_speed_10m,weather_code&hourly=temperature_2m,weather_code&daily=sunrise,sunset&timezone=Asia%2FKolkata&forecast_days=2"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    let raw = text.trim()
                    if (!raw) return
                    let data = JSON.parse(raw)
                    if (data.current) {
                        barWin.weatherTemp = Math.round(data.current.temperature_2m) + "°"
                        barWin.weatherFeelsLike = data.current.apparent_temperature !== undefined ? (Math.round(data.current.apparent_temperature) + "°") : "--°"
                        barWin.weatherHumidity = data.current.relative_humidity_2m !== undefined ? (Math.round(data.current.relative_humidity_2m) + "%") : "--%"
                        barWin.weatherWind = data.current.wind_speed_10m !== undefined ? (Math.round(data.current.wind_speed_10m) + " km/h") : "-- km/h"
                        barWin.weatherCode = data.current.weather_code || 0
                        barWin.weatherDesc = barWin.weatherLabel(barWin.weatherCode)
                    }
                    if (data.daily && data.daily.sunrise && data.daily.sunrise.length > 0) {
                        barWin.weatherSunrise = barWin.formatIsoTime12(data.daily.sunrise[0])
                        barWin.weatherSunset = barWin.formatIsoTime12(data.daily.sunset[0])
                        barWin.updateSunProgress()
                    }
                    if (data.hourly && data.hourly.time) {
                        let out = []
                        let times = data.hourly.time
                        let temps = data.hourly.temperature_2m
                        let codes = data.hourly.weather_code
                        let nowDt = new Date()
                        let nowStamp = Qt.formatDate(nowDt, "yyyy-MM-dd") + "T" + (nowDt.getHours() < 10 ? "0" : "") + nowDt.getHours() + ":00"
                        let startIdx = 0
                        for (let k = 0; k < times.length; k++) {
                            if (times[k] >= nowStamp) { startIdx = k; break }
                        }
                        let srM = barWin.parseTimeToMins(barWin.weatherSunrise)
                        let ssM = barWin.parseTimeToMins(barWin.weatherSunset)
                        if (srM < 0) srM = 440
                        if (ssM < 0) ssM = 1050
                        for (let i = startIdx; i < times.length && out.length < 8; i += 2) {
                            let hNum = parseInt(times[i].split("T")[1].slice(0, 2)) || 0
                            let hMins = hNum * 60
                            let hrNight = (hMins < srM || hMins > ssM)
                            out.push({
                                hour: (i === startIdx) ? "Now" : barWin.formatHourLabel(times[i]),
                                temp: Math.round(temps[i]) + "°",
                                code: codes ? (codes[i] || 0) : 0,
                                isNight: hrNight
                            })
                        }
                        barWin.weatherHourly = out
                    }
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 1800000; running: true; repeat: true
        onTriggered: weatherFetchProc.running = true
    }

    // --- Live Notification Toast & Sleek Notification History ---
    property var activeNotif: null
    property var notifHistory: []
    property bool notifMuted: false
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
            if (!barWin.focusMode && !barWin.notifMuted) {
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

    // (Removed unused FolderListModel — wallRoot reads directly from themes.json)

    function shiftHex(hex, amt) {
        if (!hex || typeof hex !== "string" || hex[0] !== "#" || hex.length < 7) return hex
        let s = hex.length === 9 ? hex.slice(3) : hex.slice(1)
        let r = Math.max(0, Math.min(255, parseInt(s.slice(0, 2), 16) + amt))
        let g = Math.max(0, Math.min(255, parseInt(s.slice(2, 4), 16) + amt))
        let b = Math.max(0, Math.min(255, parseInt(s.slice(4, 6), 16) + amt))
        let h = function(n) { let x = n.toString(16); return x.length === 1 ? "0" + x : x }
        return "#" + h(r) + h(g) + h(b)
    }

    function hexLuma(hex) {
        if (!hex || typeof hex !== "string" || hex[0] !== "#") return 0.2
        let s = hex.length === 9 ? hex.slice(3) : hex.slice(1)
        if (s.length < 6) return 0.2
        let r = parseInt(s.slice(0, 2), 16), g = parseInt(s.slice(2, 4), 16), b = parseInt(s.slice(4, 6), 16)
        return (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
    }

    function mixHex(hexA, hexB, t) {
        function parse(h) {
            if (!h || typeof h !== "string" || h[0] !== "#") return [128, 128, 128]
            let s = h.length === 9 ? h.slice(3) : h.slice(1)
            if (s.length < 6) return [128, 128, 128]
            return [parseInt(s.slice(0, 2), 16), parseInt(s.slice(2, 4), 16), parseInt(s.slice(4, 6), 16)]
        }
        let a = parse(hexA), b = parse(hexB)
        let k = Math.max(0, Math.min(1, t))
        let h = function(n) { let x = Math.round(Math.max(0, Math.min(255, n))).toString(16); return x.length === 1 ? "0" + x : x }
        return "#" + h(a[0] + (b[0] - a[0]) * k) + h(a[1] + (b[1] - a[1]) * k) + h(a[2] + (b[2] - a[2]) * k)
    }

    function toggleLightMode() {
        barWin.lightMode = !barWin.lightMode
        let base = barWin.baseThemeObj || {
            bg: Theme.bg.toString(),
            surface: Theme.surface.toString(),
            border: Theme.border.toString(),
            accent: Theme.accent.toString(),
            text: Theme.text.toString(),
            muted: Theme.muted.toString(),
            category: Theme.category,
            wallpaper: Theme.wallpaper
        }
        applyTheme(base, false)
    }

    function applyTheme(themeObj, withWallpaper) {
        if (!themeObj) return
        barWin.baseThemeObj = Object.assign({}, themeObj)
        let useWall = (withWallpaper === undefined) ? true : !!withWallpaper
        let effBg = themeObj.bg || Theme.bg.toString()
        let effSurf = themeObj.surface || Theme.surface.toString()
        let effAcc = themeObj.accent || Theme.accent.toString()
        let effTxt = themeObj.text || Theme.text.toString()
        let effMut = themeObj.muted || Theme.muted.toString()
        let effBor = themeObj.border || Theme.border.toString()
        if (barWin.lightMode) {
            if (themeObj.light) {
                effBg = themeObj.light.bg || effBg
                effSurf = themeObj.light.surface || effSurf
                effAcc = themeObj.light.accent || effAcc
                effTxt = themeObj.light.text || "#14161A"
                effMut = themeObj.light.muted || "#5C616B"
                effBor = themeObj.light.border || "#38000000"
            } else {
                effBg = "#F4F5F7"
                effSurf = "#E5E7EB"
                effTxt = "#14161A"
                effMut = "#5C616B"
                effBor = "#38000000"
            }
        }
        Theme.bg = effBg
        Theme.surface = effSurf
        Theme.border = effBor
        Theme.accent = effAcc
        Theme.text = effTxt
        Theme.muted = effMut
        if (themeObj.category) Theme.category = themeObj.category
        if (useWall && themeObj.wallpaper) Theme.wallpaper = themeObj.wallpaper
        let payload = {
            id: themeObj.id || "",
            name: themeObj.name || "",
            category: themeObj.category || Theme.category,
            bg: effBg,
            surface: effSurf,
            border: effBor,
            accent: effAcc,
            text: effTxt,
            muted: effMut,
            lightMode: barWin.lightMode,
            wallpaper: useWall && themeObj.wallpaper ? themeObj.wallpaper : Theme.wallpaper
        }
        // Derive a rich 16-color Alacritty palette strictly from the wallpaper's own colors
        let isLight = hexLuma(effBg) > 0.5
        let cBlack   = isLight ? mixHex(effBg, effTxt, 0.08) : effBg
        let cRed     = effAcc
        let cGreen   = mixHex(effAcc, effTxt, 0.32)
        let cYellow  = mixHex(effAcc, effMut, 0.45)
        let cBlue    = mixHex(effAcc, effSurf, isLight ? 0.25 : 0.35)
        let cMagenta = mixHex(effAcc, effTxt, 0.55)
        let cCyan    = mixHex(effMut, effAcc, 0.50)
        let cWhite   = isLight ? mixHex(effTxt, effBg, 0.12) : effTxt
        let bShift   = isLight ? -24 : 26
        let cBBlack   = shiftHex(effSurf, isLight ? -18 : 22)
        let cBRed     = shiftHex(cRed, bShift)
        let cBGreen   = shiftHex(cGreen, bShift)
        let cBYellow  = shiftHex(cYellow, bShift)
        let cBBlue    = shiftHex(cBlue, bShift)
        let cBMagenta = shiftHex(cMagenta, bShift)
        let cBCyan    = shiftHex(cCyan, bShift)
        let cBWhite   = isLight ? effTxt : shiftHex(effTxt, 18)

        let alacrittyToml =
            "# Auto-generated by Quickshell — wallpaper-derived colors only\n" +
            "[colors.primary]\n" +
            "background = \"" + effBg + "\"\n" +
            "foreground = \"" + effTxt + "\"\n" +
            "dim_foreground = \"" + effMut + "\"\n\n" +
            "[colors.cursor]\n" +
            "text = \"" + effBg + "\"\n" +
            "cursor = \"" + effAcc + "\"\n\n" +
            "[colors.selection]\n" +
            "text = \"" + effBg + "\"\n" +
            "background = \"" + effAcc + "\"\n\n" +
            "[colors.normal]\n" +
            "black   = \"" + cBlack + "\"\n" +
            "red     = \"" + cRed + "\"\n" +
            "green   = \"" + cGreen + "\"\n" +
            "yellow  = \"" + cYellow + "\"\n" +
            "blue    = \"" + cBlue + "\"\n" +
            "magenta = \"" + cMagenta + "\"\n" +
            "cyan    = \"" + cCyan + "\"\n" +
            "white   = \"" + cWhite + "\"\n\n" +
            "[colors.bright]\n" +
            "black   = \"" + cBBlack + "\"\n" +
            "red     = \"" + cBRed + "\"\n" +
            "green   = \"" + cBGreen + "\"\n" +
            "yellow  = \"" + cBYellow + "\"\n" +
            "blue    = \"" + cBBlue + "\"\n" +
            "magenta = \"" + cBMagenta + "\"\n" +
            "cyan    = \"" + cBCyan + "\"\n" +
            "white   = \"" + cBWhite + "\"\n"

        let gtkCss =
            "/* Auto-generated by Quickshell — Thunar & GTK3/GTK4 theme */\n" +
            "@define-color theme_bg_color " + effBg + ";\n" +
            "@define-color theme_fg_color " + effTxt + ";\n" +
            "@define-color theme_base_color " + effBg + ";\n" +
            "@define-color theme_text_color " + effTxt + ";\n" +
            "@define-color theme_selected_bg_color " + effAcc + ";\n" +
            "@define-color theme_selected_fg_color " + effBg + ";\n" +
            "@define-color borders " + effSurf + ";\n" +
            "@define-color insensitive_fg_color " + effMut + ";\n" +
            "@define-color window_bg_color " + effBg + ";\n" +
            "@define-color window_fg_color " + effTxt + ";\n" +
            "@define-color view_bg_color " + effBg + ";\n" +
            "@define-color view_fg_color " + effTxt + ";\n" +
            "@define-color headerbar_bg_color " + effSurf + ";\n" +
            "@define-color headerbar_fg_color " + effTxt + ";\n" +
            "@define-color sidebar_bg_color " + effSurf + ";\n" +
            "@define-color sidebar_fg_color " + effTxt + ";\n" +
            "@define-color card_bg_color " + effSurf + ";\n" +
            "@define-color accent_bg_color " + effAcc + ";\n" +
            "@define-color accent_fg_color " + effBg + ";\n" +
            "window, dialog, filechooser, .background, thunar, .thunar { background-color: " + effBg + "; color: " + effTxt + "; }\n" +
            "headerbar, toolbar, .sidebar, .view.sidebar, placessidebar, list.sidebar { background-color: " + effSurf + "; color: " + effTxt + "; border-color: " + effSurf + "; }\n" +
            "treeview, iconview, .view, listview, columnview { background-color: " + effBg + "; color: " + effTxt + "; }\n" +
            "row:selected, treeview:selected, iconview:selected, .view:selected, listview > row:selected { background-color: " + effAcc + "; color: " + effBg + "; }\n" +
            "button.suggested-action { background-color: " + effAcc + "; color: " + effBg + "; }\n" +
            "entry { background-color: " + effSurf + "; color: " + effTxt + "; border-color: " + effMut + "; }\n" +
            "scrollbar slider { background-color: " + effMut + "; border-radius: 6px; min-width: 6px; }\n"

        // Yazi (~/.config/yazi/theme.toml)
        let yaziToml =
            "# Auto-generated by Quickshell — push-only sync\n" +
            "[manager]\n" +
            "cwd = { fg = \"" + effAcc + "\" }\n" +
            "hovered = { bg = \"" + effAcc + "\", fg = \"" + effBg + "\", bold = true }\n" +
            "preview_hovered = { underline = true }\n" +
            "tab_active = { bg = \"" + effAcc + "\", fg = \"" + effBg + "\", bold = true }\n" +
            "tab_inactive = { bg = \"" + effSurf + "\", fg = \"" + effMut + "\" }\n" +
            "border_style = { fg = \"" + effMut + "\" }\n" +
            "syntect_theme = \"\"\n\n" +
            "[status]\n" +
            "sep_left = { open = \"\", close = \"\" }\n" +
            "sep_right = { open = \"\", close = \"\" }\n" +
            "mode_normal = { bg = \"" + effAcc + "\", fg = \"" + effBg + "\", bold = true }\n" +
            "mode_select = { bg = \"" + cGreen + "\", fg = \"" + effBg + "\", bold = true }\n" +
            "mode_unset  = { bg = \"" + cYellow + "\", fg = \"" + effBg + "\", bold = true }\n\n" +
            "[input]\n" +
            "border = { fg = \"" + effAcc + "\" }\n" +
            "title = { fg = \"" + effTxt + "\" }\n" +
            "value = { fg = \"" + effTxt + "\" }\n"

        // Starship (~/.config/starship.toml) — preserves exact curved capsule frame
        let starshipToml =
            "# Auto-generated by Quickshell — push-only sync\n" +
            "format = \"\"\"\n" +
            "╭─$directory$git_branch$git_status\n" +
            "╰─$character\"\"\"\n\n" +
            "right_format = \"\"\"$cmd_duration \"\"\"\n\n" +
            "[directory]\n" +
            "format = \"[](fg:" + effSurf + ")[$path](bg:" + effSurf + " fg:" + effTxt + ")[](fg:" + effSurf + ") \"\n" +
            "truncation_length = 3\n" +
            "truncate_to_repo = false\n\n" +
            "[git_branch]\n" +
            "format = \"[](fg:" + cBBlack + ")[ $branch](bg:" + cBBlack + " fg:" + effTxt + ")\"\n\n" +
            "[git_status]\n" +
            "format = \"[[ $all_status$ahead_behind](bg:" + cBBlack + " fg:" + effAcc + ")[](fg:" + cBBlack + ")]($style)\"\n" +
            "style = \"bg:" + cBBlack + "\"\n" +
            "modified = \"!\"\n" +
            "untracked = \"?\"\n" +
            "staged = \"+\"\n\n" +
            "[cmd_duration]\n" +
            "min_time = 500\n" +
            "format = \"[](fg:" + effAcc + ")[   $duration](bg:" + effAcc + " fg:" + effBg + ")[](fg:" + effAcc + ")\"\n" +
            "show_milliseconds = false\n\n" +
            "[character]\n" +
            "success_symbol = \"[ ❯ ](bold fg:" + effTxt + ")\"\n" +
            "error_symbol = \"[ ❯ ](bold fg:" + effAcc + ")\"\n"

        // Obsidian CSS snippet (symlink into <vault>/.obsidian/snippets/)
        let obsidianCss =
            "/* Auto-generated by Quickshell — push-only sync */\n" +
            "body {\n" +
            "  --background-primary: " + effBg + ";\n" +
            "  --background-primary-alt: " + effSurf + ";\n" +
            "  --background-secondary: " + effSurf + ";\n" +
            "  --background-secondary-alt: " + effBg + ";\n" +
            "  --text-normal: " + effTxt + ";\n" +
            "  --text-muted: " + effMut + ";\n" +
            "  --text-accent: " + effAcc + ";\n" +
            "  --interactive-accent: " + effAcc + ";\n" +
            "  --interactive-accent-hover: " + cBRed + ";\n" +
            "  --color-accent: " + effAcc + ";\n" +
            "}\n"

        // Firefox userChrome colors (keep unchanged on Mono & Manga themes)
        let tCatLow = (themeObj.themeCat || themeObj.category || "").toLowerCase()
        let skipFirefox = (tCatLow === "mono" || tCatLow === "manga")
        let firefoxCss =
            "/* Auto-generated by Quickshell — import in userChrome.css */\n" +
            ":root {\n" +
            "  --qs-bg: " + effBg + ";\n" +
            "  --qs-surface: " + effSurf + ";\n" +
            "  --qs-accent: " + effAcc + ";\n" +
            "  --qs-text: " + effTxt + ";\n" +
            "  --qs-muted: " + effMut + ";\n" +
            "  --lwt-accent-color: " + effBg + " !important;\n" +
            "  --toolbar-bgcolor: " + effBg + " !important;\n" +
            "  --toolbar-color: " + effTxt + " !important;\n" +
            "  --toolbar-field-background-color: " + effSurf + " !important;\n" +
            "  --toolbar-field-color: " + effTxt + " !important;\n" +
            "  --toolbar-field-focus-background-color: " + effSurf + " !important;\n" +
            "  --tab-selected-bgcolor: " + effSurf + " !important;\n" +
            "  --tab-selected-textcolor: " + effTxt + " !important;\n" +
            "}\n"

        let esc = function(s) { return s.replace(/'/g, "'\\''") }
        let ffWrite = skipFirefox ? "" : (" && printf '%s' '" + esc(firefoxCss) + "' > /home/xal/.config/quickshell/sane-niri/firefox-colors.css")
        let syncCmd =
            "mkdir -p /home/xal/.config/alacritty /home/xal/.config/gtk-3.0 /home/xal/.config/gtk-4.0 /home/xal/.config/yazi && " +
            "printf '%s' '" + esc(JSON.stringify(payload)) + "' > /home/xal/.config/quickshell/sane-niri/active-theme.json && " +
            "printf '%s' '" + esc(alacrittyToml) + "' > /home/xal/.config/alacritty/colors.toml && " +
            "printf '%s' '" + esc(gtkCss) + "' > /home/xal/.config/gtk-3.0/gtk.css && " +
            "printf '%s' '" + esc(gtkCss) + "' > /home/xal/.config/gtk-4.0/gtk.css && " +
            "printf '%s' '" + esc(yaziToml) + "' > /home/xal/.config/yazi/theme.toml && " +
            "printf '%s' '" + esc(starshipToml) + "' > /home/xal/.config/starship.toml && " +
            "printf '%s' '" + esc(obsidianCss) + "' > /home/xal/.config/quickshell/sane-niri/obsidian-theme.css" +
            ffWrite +
            " && gsettings set org.gnome.desktop.interface color-scheme '" + (isLight ? "prefer-light" : "prefer-dark") + "' 2>/dev/null || true" +
            " ; systemctl --user restart xdg-desktop-portal-gtk 2>/dev/null || true"
        Quickshell.execDetached(["sh", "-c", syncCmd])
    }

    function applyWallpaper(path, matchTheme) {
        if (!path) return
        Theme.wallpaper = path
        if (matchTheme) {
            for (let i = 0; i < barWin.allThemes.length; i++) {
                let t = barWin.allThemes[i]
                if (t.wallpaper === path || (t.wallpapers && t.wallpapers.indexOf(path) !== -1)) {
                    applyTheme(t, false)
                    return
                }
            }
        }
        let payload = {
            bg: Theme.bg.toString(),
            surface: Theme.surface.toString(),
            border: Theme.border.toString(),
            accent: Theme.accent.toString(),
            text: Theme.text.toString(),
            muted: Theme.muted.toString(),
            category: Theme.category,
            wallpaper: path
        }
        Quickshell.execDetached(["sh", "-c", "printf '%s' '" + JSON.stringify(payload).replace(/'/g, "'\\''") + "' > /home/xal/.config/quickshell/sane-niri/active-theme.json"])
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
    Timer { interval: 900; running: true; repeat: true; triggeredOnStart: true; onTriggered: { if (!fsCheckProc.running) fsCheckProc.running = true } }
    Process {
        id: fsCheckProc
        command: ["python3", "-c", "import subprocess,json; fw=json.loads(subprocess.check_output(['niri','msg','-j','focused-window'])); outs=json.loads(subprocess.check_output(['niri','msg','-j','outputs'])); ws=json.loads(subprocess.check_output(['niri','msg','-j','workspaces'])); act=next((x for x in ws if x.get('is_focused')), next((x for x in ws if x.get('is_active')), None)); o=outs.get(act.get('output')) if act and isinstance(outs,dict) else None; lm=o.get('logical') if o else None; sz=(fw.get('layout') or {}).get('window_size') if fw else None; print('1' if (fw and fw.get('is_fullscreen')) or (lm and sz and sz[0]>=lm['width']-2 and sz[1]>=lm['height']-2) else '0')"]
        stdout: StdioCollector { onStreamFinished: barWin.isFullscreen = (text.trim() === "1") }
    }
    Timer {
        id: drawerGraceTimer; interval: 1200; repeat: false
        onTriggered: {
            if (!barWin.barIsHovered && (barWin.activeDrawer === "notifications" || barWin.activeDrawer === "wellbeing")) {
                collapseTimer.restart()
            }
        }
    }
    Timer {
        id: collapseTimer; interval: 320
        onTriggered: {
            let calTyping = (barWin.activeDrawer === "calendar") && (calDateInput.activeFocus || calTimeInput.activeFocus || calTaskInput.activeFocus)
            if (!barWin.barIsHovered && !drawerGraceTimer.running && !calTyping && (barWin.activeDrawer === "control" || barWin.activeDrawer === "media" || barWin.activeDrawer === "pomodoro" || barWin.activeDrawer === "calendar" || barWin.activeDrawer === "notifications" || barWin.activeDrawer === "wellbeing")) {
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
    // --- Quick Add Popup state (triggered by Mod+N via IPC) ---
    property bool quickAddOpen: false
    property string quickAddTab: "events" // "events" | "todos"
    property bool quickAddAllDay: false
    property bool quickAddSound: true
    property string quickAddRepeat: "Once" // "Once" | "Daily" | "Weekly"
    property int quickAddRemindBefore: 0 // 0 | 5 | 10 | 15
    property bool quickAddTodoFlag: false
    property bool quickAddTodoHasTime: true

    function openQuickAdd(tab) {
        barWin.quickAddTab = (tab === "todos") ? "todos" : "events"
        barWin.quickAddOpen = true
        Qt.callLater(() => {
            if (barWin.quickAddTab === "events") qaEventTitle.forceActiveFocus()
            else qaTodoTitle.forceActiveFocus()
        })
    }

    IpcHandler {
        target: "idle"
        function setLocked(val) { barWin.userLocked = (val === "true" || val === "1") }
        function setIdle(val) { barWin.userIdle = (val === "true" || val === "1") }
    }
    IpcHandler {
        target: "quickadd"
        function toggle() {
            if (barWin.quickAddOpen) barWin.quickAddOpen = false
            else barWin.openQuickAdd("events")
        }
        function openEvents() { barWin.openQuickAdd("events") }
        function openTodos() { barWin.openQuickAdd("todos") }
        function close() { barWin.quickAddOpen = false }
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
        Rectangle { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; height: 6; color: Theme.bg }
        Rectangle { anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.left: parent.left; width: 3; color: Theme.bg }
        Rectangle { anchors.top: parent.top; anchors.bottom: parent.bottom; anchors.right: parent.right; width: 3; color: Theme.bg }
        Rectangle { anchors.bottom: parent.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 4; color: Theme.bg }
        // Bottom-Left Concave Corner (repaints on Theme.bg change)
        Canvas {
            anchors.bottom: parent.bottom; anchors.bottomMargin: 4; anchors.left: parent.left; anchors.leftMargin: 3
            width: 22; height: 22; antialiasing: true; renderStrategy: Canvas.Cooperative
            property color bgCol: Theme.bg
            onBgColChanged: requestPaint()
            onPaint: {
                var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                ctx.fillRect(0, 0, 22, 22)
                ctx.globalCompositeOperation = "destination-out"
                ctx.beginPath(); ctx.arc(22, 0, 22, 0, Math.PI * 2); ctx.fill()
            }
        }
        // Bottom-Right Concave Corner (repaints on Theme.bg change)
        Canvas {
            anchors.bottom: parent.bottom; anchors.bottomMargin: 4; anchors.right: parent.right; anchors.rightMargin: 3
            width: 22; height: 22; antialiasing: true; renderStrategy: Canvas.Cooperative
            property color bgCol: Theme.bg
            onBgColChanged: requestPaint()
            onPaint: {
                var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                ctx.fillRect(0, 0, 22, 22)
                ctx.globalCompositeOperation = "destination-out"
                ctx.beginPath(); ctx.arc(0, 0, 22, 0, Math.PI * 2); ctx.fill()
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
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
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
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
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
                color: Theme.bg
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
                                color: ((barWin.appNavActive && barWin.selectedAppIdx === index) || barWin.hoveredAppIdx === index) ? "#27272A" : Theme.surface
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
                color: Theme.bg; border.width: 1; border.color: "#27272A"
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
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 12; color: Theme.surface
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
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 12; color: Theme.surface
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
            if (barWin.activeDrawer === "wellbeing") return 480
            if (barWin.activeDrawer === "notifications") return 440
            if (barWin.activeDrawer === "control") return 496
            if (barWin.ringingReminder !== null) return 440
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
            if (barWin.activeDrawer === "themes") return 236
            if (barWin.activeDrawer === "wallpapers") return 195
            if (barWin.activeDrawer === "media") return 200
            if (barWin.activeDrawer === "power") return 125
            if (barWin.activeDrawer === "launcher" || barWin.activeDrawer === "clipboard") return 390
            if (barWin.activeDrawer === "wellbeing") return 300
            if (barWin.activeDrawer === "notifications") return 410
            if (barWin.activeDrawer === "control") return 286
            if (barWin.ringingReminder !== null) return 92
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

            Behavior on width { NumberAnimation { duration: (barWin.isMediaHovered || barWin.ringingReminder !== null) ? 360 : 180; easing.type: (barWin.isMediaHovered || barWin.ringingReminder !== null) ? Easing.OutBack : Easing.OutExpo; easing.overshoot: barWin.ringingReminder !== null ? 1.85 : 1.55 } }
            Behavior on height { NumberAnimation { duration: barWin.ringingReminder !== null ? 320 : 160; easing.type: barWin.ringingReminder !== null ? Easing.OutBack : Easing.OutExpo; easing.overshoot: 1.4 } }
            Behavior on scale { NumberAnimation { duration: 280; easing.type: Easing.OutBack; easing.overshoot: 2.0 } }
            Behavior on anchors.topMargin { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }
            Behavior on anchors.horizontalCenterOffset { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

            HoverHandler {
                id: barHover
                onHoveredChanged: {
                    barWin.barIsHovered = hovered
                    if (hovered) {
                        collapseTimer.stop()
                        drawerGraceTimer.stop()
                    } else {
                        barWin.forceHoverMenu = false
                        if (!drawerGraceTimer.running && (barWin.activeDrawer === "control" || barWin.activeDrawer === "media" || barWin.activeDrawer === "pomodoro" || barWin.activeDrawer === "calendar" || barWin.activeDrawer === "notifications" || barWin.activeDrawer === "wellbeing")) collapseTimer.restart()
                    }
                }
            }

            // Concave Ears connecting center notch to the 6px top bezel
            Canvas {
                visible: !barWin.pillMode
                anchors.right: notchBody.left; anchors.rightMargin: -1; anchors.top: notchBody.top; anchors.topMargin: 6
                width: 19; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(19, 0); ctx.lineTo(19, 18)
                    ctx.lineTo(18, 18); ctx.arc(0, 18, 18, 0, -Math.PI / 2, true)
                    ctx.closePath(); ctx.fill()
                }
            }
            Canvas {
                visible: !barWin.pillMode
                anchors.left: notchBody.right; anchors.leftMargin: -1; anchors.top: notchBody.top; anchors.topMargin: 6
                width: 19; height: 18; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(19, 0)
                    ctx.arc(19, 18, 18, -Math.PI / 2, -Math.PI, true)
                    ctx.lineTo(0, 18); ctx.closePath(); ctx.fill()
                }
            }

            Rectangle {
                id: notchBody
                anchors.fill: parent; color: Theme.bg; clip: true
                topLeftRadius: barWin.pillMode ? 19 : 0; topRightRadius: barWin.pillMode ? 19 : 0
                bottomLeftRadius: barWin.drawerOpen ? 26 : ((barWin.activeNotif !== null || barWin.ringingReminder !== null) ? 28 : (barWin.isHovered ? 24 : (barWin.pillMode ? 19 : 22)))
                bottomRightRadius: barWin.drawerOpen ? 26 : ((barWin.activeNotif !== null || barWin.ringingReminder !== null) ? 28 : (barWin.isHovered ? 24 : (barWin.pillMode ? 19 : 22)))
                border.width: 0

                // 1. IDLE / HOVERED / MEDIA BAR
                Item {
                    anchors.fill: parent
                    visible: !barWin.drawerOpen && barWin.osdMode === "" && barWin.activeNotif === null && barWin.ringingReminder === null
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
                        anchors.leftMargin: barWin.isMediaHovered ? 12 : 22
                        anchors.rightMargin: barWin.isMediaHovered ? 12 : 22
                        spacing: 8
                        visible: barWin.hasMedia && !barWin.focusMode && !barWin.isHovered
                        Behavior on anchors.leftMargin { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }
                        Behavior on anchors.rightMargin { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

                        // Left slot: beat visualizer (idle) <-> wide circular Previous button (hover)
                        Item {
                            Layout.preferredWidth: barWin.isMediaHovered ? 36 : 26
                            Layout.preferredHeight: barWin.isMediaHovered ? 36 : 24
                            Layout.alignment: Qt.AlignVCenter
                            Behavior on Layout.preferredWidth { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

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

                            Rectangle {
                                width: 34; height: 34; radius: 17
                                anchors.centerIn: parent
                                color: prevBtnMa.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                                opacity: barWin.isMediaHovered ? 1.0 : 0.0
                                scale: barWin.isMediaHovered ? (prevBtnMa.containsMouse ? 1.08 : 1.0) : 0.6
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack } }
                                Behavior on color { ColorAnimation { duration: 140 } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒮"
                                    color: Theme.text
                                    opacity: prevBtnMa.containsMouse ? 0.92 : 0.36
                                    font.family: Theme.monoFont
                                    font.pixelSize: 16
                                    Behavior on opacity { NumberAnimation { duration: 140 } }
                                }
                                MouseArea {
                                    id: prevBtnMa
                                    anchors.fill: parent
                                    anchors.margins: -3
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

                        // Right slot: track art rounded square (or app icon fallback) <-> wide circular Next button (hover)
                        Item {
                            Layout.preferredWidth: barWin.isMediaHovered ? 36 : 26
                            Layout.preferredHeight: barWin.isMediaHovered ? 36 : 24
                            Layout.alignment: Qt.AlignVCenter
                            Behavior on Layout.preferredWidth { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

                            Item {
                                anchors.centerIn: parent
                                width: 22; height: 22
                                opacity: barWin.isMediaHovered ? 0 : 1
                                scale: barWin.isMediaHovered ? 0.65 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

                                ClippingRectangle {
                                    anchors.fill: parent; radius: 6; color: "transparent"
                                    visible: miniArtImg.status === Image.Ready
                                    Image {
                                        id: miniArtImg
                                        anchors.fill: parent
                                        source: (barWin.activePlayer && barWin.activePlayer.trackArtUrl) ? barWin.activePlayer.trackArtUrl : ""
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                    }
                                }
                                Text {
                                    anchors.centerIn: parent
                                    visible: miniArtImg.status !== Image.Ready
                                    text: barWin.mediaGlyph()
                                    color: Theme.accent
                                    font.family: Theme.monoFont
                                    font.pixelSize: 14
                                }
                            }

                            Rectangle {
                                width: 34; height: 34; radius: 17
                                anchors.centerIn: parent
                                color: nextBtnMa.containsMouse ? Qt.rgba(1, 1, 1, 0.14) : "transparent"
                                opacity: barWin.isMediaHovered ? 1.0 : 0.0
                                scale: barWin.isMediaHovered ? (nextBtnMa.containsMouse ? 1.08 : 1.0) : 0.6
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutBack } }
                                Behavior on color { ColorAnimation { duration: 140 } }
                                Text {
                                    anchors.centerIn: parent
                                    text: "󰒭"
                                    color: Theme.text
                                    opacity: nextBtnMa.containsMouse ? 0.92 : 0.36
                                    font.family: Theme.monoFont
                                    font.pixelSize: 16
                                    Behavior on opacity { NumberAnimation { duration: 140 } }
                                }
                                MouseArea {
                                    id: nextBtnMa
                                    anchors.fill: parent
                                    anchors.margins: -3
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
                            Rectangle {
                                visible: barWin.isHovered
                                Layout.preferredWidth: uptimeRowInner.implicitWidth + 14
                                Layout.preferredHeight: 22; radius: 11
                                color: uptimeMa.containsMouse ? Theme.surface : "transparent"
                                Behavior on color { ColorAnimation { duration: 140 } }
                                RowLayout {
                                    id: uptimeRowInner; anchors.centerIn: parent; spacing: 6
                                    Rectangle { Layout.preferredWidth: 5; Layout.preferredHeight: 5; radius: 2.5; color: Theme.accent; Layout.alignment: Qt.AlignVCenter }
                                    Text { text: barWin.uptimeText; color: uptimeMa.containsMouse ? Theme.text : Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 11; Layout.alignment: Qt.AlignVCenter }
                                }
                                MouseArea {
                                    id: uptimeMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: { barWin.forceHoverMenu = false; drawerGraceTimer.restart(); barWin.activeDrawer = "wellbeing" }
                                }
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
                                spacing: 9; Layout.alignment: Qt.AlignVCenter
                                visible: barWin.pomoActive && !barWin.isHovered
                                Text {
                                    text: "󱎫"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 16
                                    Layout.alignment: Qt.AlignVCenter
                                    transform: Translate { y: -1.5 }
                                }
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
                            Rectangle {
                                visible: barWin.isHovered
                                Layout.alignment: Qt.AlignRight
                                Layout.preferredWidth: Math.max(barWin.hoverShowNotifCount ? hoverNotifRow.implicitWidth : hoverTodoRow.implicitWidth, 64) + 18
                                Layout.preferredHeight: 24
                                radius: 12
                                color: hoverNotifMa.containsMouse ? Theme.surface : "transparent"
                                Behavior on color { ColorAnimation { duration: 140 } }
                                Behavior on Layout.preferredWidth { NumberAnimation { duration: 160; easing.type: Easing.OutExpo } }

                                RowLayout {
                                    id: hoverTodoRow
                                    anchors.right: parent.right; anchors.rightMargin: 9; anchors.verticalCenter: parent.verticalCenter; spacing: 6
                                    opacity: barWin.hoverShowNotifCount ? 0 : 1
                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Text {
                                        text: barWin.openTodoCount() === 0 ? "All caught up" : (barWin.openTodoCount() + " todo" + (barWin.openTodoCount() > 1 ? "s" : ""))
                                        color: hoverNotifMa.containsMouse ? Theme.text : Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 12; Layout.alignment: Qt.AlignVCenter
                                    }
                                    Text { text: "󰄲"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 12; Layout.alignment: Qt.AlignVCenter }
                                }
                                RowLayout {
                                    id: hoverNotifRow
                                    anchors.right: parent.right; anchors.rightMargin: 9; anchors.verticalCenter: parent.verticalCenter; spacing: 6
                                    opacity: barWin.hoverShowNotifCount ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                    Text {
                                        text: barWin.notifHistory.length === 0 ? "No notifications" : (barWin.notifHistory.length + " notification" + (barWin.notifHistory.length > 1 ? "s" : ""))
                                        color: hoverNotifMa.containsMouse ? Theme.text : Theme.muted; font.family: Theme.fontFamily; font.pixelSize: 12; Layout.alignment: Qt.AlignVCenter
                                    }
                                    Text { text: "󰂚"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 12; Layout.alignment: Qt.AlignVCenter }
                                }
                                MouseArea {
                                    id: hoverNotifMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        barWin.forceHoverMenu = false
                                        drawerGraceTimer.restart()
                                        barWin.activeDrawer = "notifications"
                                    }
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
                // 2.5. DYNAMIC ISLAND REMINDER / ALARM RINGING
                Item {
                    anchors.fill: parent
                    visible: barWin.ringingReminder !== null && !barWin.drawerOpen
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 180 } }
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 18; anchors.rightMargin: 16; spacing: 12
                        Rectangle {
                            id: ringBellBadge
                            Layout.preferredWidth: 46; Layout.preferredHeight: 46; radius: 23
                            color: Theme.accent
                            Layout.alignment: Qt.AlignVCenter
                            SequentialAnimation on scale {
                                running: barWin.ringingReminder !== null
                                loops: Animation.Infinite
                                NumberAnimation { to: 1.12; duration: 360; easing.type: Easing.OutCubic }
                                NumberAnimation { to: 0.96; duration: 360; easing.type: Easing.InCubic }
                            }
                            Text { anchors.centerIn: parent; text: "󰀠"; color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 20 }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.alignment: Qt.AlignVCenter; spacing: 2
                            Text { text: barWin.ringingReminder ? barWin.ringingReminder.subtitle : ""; color: Theme.accent; font.pixelSize: 10; font.weight: Font.Bold }
                            Text { Layout.fillWidth: true; text: barWin.ringingReminder ? barWin.ringingReminder.title : ""; color: Theme.text; font.pixelSize: 15; font.weight: Font.Bold; elide: Text.ElideRight }
                        }
                        Rectangle {
                            Layout.preferredWidth: 68; Layout.preferredHeight: 30; radius: 15
                            color: Theme.surface; border.width: 1; border.color: Theme.border
                            Text { anchors.centerIn: parent; text: "Snooze"; color: Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.snoozeRingingReminder(5) }
                        }
                        Rectangle {
                            Layout.preferredWidth: 68; Layout.preferredHeight: 30; radius: 15
                            color: Theme.accent
                            Text { anchors.centerIn: parent; text: "Stop"; color: "#000000"; font.pixelSize: 11; font.weight: Font.Bold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.ringingReminder = null }
                        }
                    }
                }

                Item {
                    anchors.fill: parent
                    visible: barWin.activeNotif !== null && barWin.osdMode === "" && !barWin.drawerOpen && barWin.ringingReminder === null
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { barWin.activeNotif = null; notifToastTimer.stop(); barWin.activeDrawer = "notifications" } }
                    RowLayout {
                        anchors.fill: parent; anchors.leftMargin: 18; anchors.rightMargin: 18; anchors.topMargin: 12; anchors.bottomMargin: 12; spacing: 14
                        Rectangle {
                            Layout.preferredWidth: 44; Layout.preferredHeight: 44; radius: 12; color: Theme.surface; Layout.alignment: Qt.AlignVCenter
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
                                        Layout.preferredWidth: 74; Layout.preferredHeight: 74; radius: 14; color: Theme.surface
                                        Image { anchors.fill: parent; source: barWin.activePlayer ? barWin.activePlayer.trackArtUrl : ""; fillMode: Image.PreserveAspectCrop }
                                        Text { anchors.centerIn: parent; visible: !barWin.activePlayer || barWin.activePlayer.trackArtUrl === ""; text: "󰎈"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 22 }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true; spacing: 6
                                        Text { Layout.fillWidth: true; text: barWin.activePlayer ? (barWin.activePlayer.trackTitle || "Nothing playing...") : "Nothing playing..."; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold; elide: Text.ElideRight }
                                        Text { Layout.fillWidth: true; visible: text !== ""; text: barWin.activePlayer ? (barWin.activePlayer.trackArtist || "") : ""; color: Theme.muted; font.pixelSize: 11; elide: Text.ElideRight }
                                        RowLayout {
                                            spacing: 14
                                            Rectangle { width: 28; height: 24; radius: 8; color: Theme.surface; Text { anchors.centerIn: parent; text: "󰒮"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.previous() } }
                                            Rectangle { width: 32; height: 24; radius: 8; color: Theme.surface; Text { anchors.centerIn: parent; text: barWin.activePlayer && barWin.activePlayer.playbackState === MprisPlaybackState.Playing ? "󰏤" : "󰐊"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 16 } MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.togglePlaying() } }
                                            Rectangle { width: 28; height: 24; radius: 8; color: Theme.surface; Text { anchors.centerIn: parent; text: "󰒭"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: if (barWin.activePlayer) barWin.activePlayer.next() } }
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
                                    Layout.fillWidth: true; Layout.preferredHeight: 30; radius: 10; color: Theme.surface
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
                                            color: isSelected ? Theme.accent : (modelData.isToday ? Theme.surface : "transparent")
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
                            Layout.fillWidth: true; Layout.preferredHeight: 112; radius: 14; color: Theme.surface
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
                                        Layout.preferredWidth: 102; Layout.preferredHeight: 28; radius: 8; color: Theme.surface
                                        TextInput {
                                            id: calDateInput
                                            anchors.centerIn: parent; width: 88; horizontalAlignment: Text.AlignHCenter
                                            text: barWin.selectedDateKey; color: Theme.text; font.pixelSize: 11; clip: true
                                            onTextEdited: if (/^\d{4}-\d{2}-\d{2}$/.test(text.trim())) barWin.selectedDateKey = text.trim()
                                        }
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: 64; Layout.preferredHeight: 28; radius: 8; color: Theme.surface
                                        TextInput {
                                            id: calTimeInput
                                            anchors.centerIn: parent; width: 52; horizontalAlignment: Text.AlignHCenter
                                            text: Qt.formatTime(clock.date, "HH:mm"); color: Theme.text; font.pixelSize: 11; clip: true
                                        }
                                    }
                                    Rectangle {
                                        Layout.preferredWidth: 32; Layout.preferredHeight: 28; radius: 8
                                        color: parent.parent.parent.alarmOn ? Theme.accent : Theme.surface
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
                                    width: ListView.view.width; height: 40; radius: 10; color: Theme.surface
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

                    Rectangle { Layout.preferredWidth: 1; Layout.fillHeight: true; color: Theme.surface }

                    ColumnLayout {
                        Layout.fillWidth: true; Layout.fillHeight: true; spacing: 12
                        readonly property var monthData: barWin.monthGridForOffset(barWin.calMonthOffset)
                        RowLayout {
                            Layout.fillWidth: true
                            Text { text: parent.parent.monthData.title; color: Theme.text; font.pixelSize: 18; font.weight: Font.Bold }
                            Item { Layout.fillWidth: true }
                            Rectangle { width: 28; height: 26; radius: 8; color: Theme.surface; Text { anchors.centerIn: parent; text: "‹"; color: Theme.text; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: barWin.calMonthOffset -= 1 } }
                            Rectangle { width: 54; height: 26; radius: 8; color: Theme.surface; Text { anchors.centerIn: parent; text: "Today"; color: Theme.text; font.pixelSize: 11 } MouseArea { anchors.fill: parent; onClicked: { barWin.calMonthOffset = 0; barWin.selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd") } } }
                            Rectangle { width: 28; height: 26; radius: 8; color: Theme.surface; Text { anchors.centerIn: parent; text: "›"; color: Theme.text; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: barWin.calMonthOffset += 1 } }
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
                                    color: isSelected ? Theme.accent : (modelData.isToday ? Theme.surface : Theme.bg)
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
                            width: 150; height: 28; radius: 14; color: Theme.surface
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
                                Layout.fillWidth: true; Layout.preferredHeight: 32; radius: 16; color: Theme.surface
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
                                Rectangle { width: 36; height: 36; radius: 18; color: Theme.surface; Text { anchors.centerIn: parent; text: "󰑐"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 } MouseArea { anchors.fill: parent; onClicked: barWin.switchPomoPhase(barWin.pomoPhase) } }
                                Rectangle {
                                    width: 110; height: 40; radius: 20; color: Theme.accent
                                    Text { anchors.centerIn: parent; text: barWin.pomoRunning ? "Pause" : "Start"; color: "#000000"; font.pixelSize: 13; font.weight: Font.Bold }
                                    MouseArea { anchors.fill: parent; onClicked: { barWin.pomoRunning = !barWin.pomoRunning; if (barWin.pomoRunning && barWin.pomoPhase === "focus") barWin.focusMode = true } }
                                }
                                Rectangle {
                                    width: 36; height: 36; radius: 18; color: Theme.surface
                                    Text { anchors.centerIn: parent; text: "󰒭"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 15 }
                                    MouseArea { anchors.fill: parent; onClicked: { if (barWin.pomoPhase === "focus") barWin.switchPomoPhase("short"); else { barWin.pomoRound++; barWin.switchPomoPhase("focus") } } }
                                }
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter; spacing: 6
                                Repeater {
                                    model: [{ label: "25/5", f: 25, s: 5 }, { label: "45/15", f: 45, s: 15 }, { label: "50/10", f: 50, s: 10 }]
                                    Rectangle {
                                        width: 54; height: 24; radius: 12; color: barWin.pomoFocusMins === modelData.f ? "#27272A" : Theme.surface
                                        Text { anchors.centerIn: parent; text: modelData.label; color: Theme.text; font.pixelSize: 10 }
                                        MouseArea { anchors.fill: parent; onClicked: barWin.setPomoPreset(modelData.f, modelData.s) }
                                    }
                                }
                            }
                        }

                        Rectangle { Layout.preferredWidth: 1; Layout.fillHeight: true; color: Theme.surface }

                        // Right Half: Today's Scheduled Tasks & Todos (Synced with Calendar & Control Center)
                        ColumnLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 8
                            readonly property string todayKey: Qt.formatDate(clock.date, "yyyy-MM-dd")
                            Text { text: "Today's Tasks & Todos"; color: Theme.text; font.pixelSize: 13; font.weight: Font.DemiBold }

                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                                model: barWin.tasksForDate(parent.todayKey)
                                delegate: Rectangle {
                                    width: ListView.view.width; height: 34; radius: 9; color: Theme.surface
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

                            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.surface }

                            ListView {
                                Layout.fillWidth: true; Layout.fillHeight: true; clip: true; spacing: 6
                                model: barWin.todos
                                delegate: Rectangle {
                                    width: ListView.view.width; height: 34; radius: 9; color: Theme.surface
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
                            Layout.fillWidth: true; Layout.preferredHeight: 68; radius: 14; color: Theme.surface
                            RowLayout {
                                anchors.fill: parent; anchors.margins: 14; spacing: 16
                                Column { Layout.fillWidth: true; Text { text: "Focus Today"; color: Theme.muted; font.pixelSize: 11 } Text { text: barWin.formatHoursMins(barWin.focusSecondsToday); color: Theme.text; font.pixelSize: 18; font.weight: Font.Bold } }
                                Column { Layout.fillWidth: true; Text { text: "Break Today"; color: Theme.muted; font.pixelSize: 11 } Text { text: barWin.formatHoursMins(barWin.breakSecondsToday); color: Theme.text; font.pixelSize: 18; font.weight: Font.Bold } }
                                Column { Layout.fillWidth: true; Text { text: "Rounds"; color: Theme.muted; font.pixelSize: 11 } Text { text: barWin.pomoRound + " / 4"; color: Theme.accent; font.pixelSize: 18; font.weight: Font.Bold } }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 14; color: Theme.surface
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

                        // Hand-drawn symmetric Control Center layout:
                        // [Lock]    [Wi-Fi]    [Focus]     [Notch/Pill]
                        // [Sound]   [BT]       [Airplane]  [Display]
                        // [  |  ]   [Waybar]   [Power]     [   |   ]
                        // [ (v) ]   [Hotspot]  [Themes]    [  (s)  ]
                        RowLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 10

                            // LEFT COLUMN: Lock circle + vertical Sound slider
                            ColumnLayout {
                                Layout.preferredWidth: 48; Layout.fillHeight: true; spacing: 10
                                Rectangle {
                                    Layout.preferredWidth: 48; Layout.preferredHeight: 48; radius: 24; color: Theme.surface
                                    Text { anchors.centerIn: parent; text: "󰌾"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 16 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.activeDrawer = "power" }
                                }
                                Rectangle {
                                    Layout.preferredWidth: 48; Layout.fillHeight: true; radius: 24; color: Theme.surface; clip: true
                                    readonly property real ratio: soundSliderDrag.pressed ? soundSliderDrag.dragRatio : Math.max(0, Math.min(1, barWin.volumeVal))
                                    Rectangle {
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                        radius: 24; color: Theme.accent
                                        height: Math.max(48, Math.min(parent.height, parent.height * parent.ratio))
                                        Behavior on height { enabled: !soundSliderDrag.pressed; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
                                    }
                                    Text {
                                        anchors.top: parent.top; anchors.topMargin: 10; anchors.horizontalCenter: parent.horizontalCenter
                                        text: Math.round(parent.ratio * 100) + "%"
                                        color: parent.ratio > 0.88 ? "#000000" : Theme.text
                                        font.pixelSize: 10; font.weight: Font.DemiBold
                                    }
                                    Text {
                                        anchors.bottom: parent.bottom; anchors.bottomMargin: 15; anchors.horizontalCenter: parent.horizontalCenter
                                        text: barWin.audioDeviceGlyph(barWin.volumeMuted)
                                        color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 16
                                    }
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
                                        onPressed: mouse => { dragRatio = Math.max(0, Math.min(1, 1.0 - (mouse.y / height))); volApplyTimer.restart() }
                                        onPositionChanged: mouse => { if (pressed) { dragRatio = Math.max(0, Math.min(1, 1.0 - (mouse.y / height))); if (!volApplyTimer.running) volApplyTimer.start() } }
                                        onReleased: { volApplyTimer.stop(); if (barWin.defaultSink && barWin.defaultSink.audio) barWin.defaultSink.audio.volume = dragRatio; Quickshell.execDetached(["wpctl", "set-volume", "@DEFAULT_AUDIO_SINK@", Math.round(dragRatio * 100) + "%"]) }
                                    }
                                }
                            }

                            // CENTER 2x4 GRID
                            GridLayout {
                                Layout.fillWidth: true; Layout.fillHeight: true
                                columns: 2; columnSpacing: 10; rowSpacing: 10

                                // Row 1 Col 1: Wi-Fi
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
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

                                // Row 1 Col 2: Focus
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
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

                                // Row 2 Col 1: Bluetooth
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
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

                                // Row 2 Col 2: Airplane
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
                                    RowLayout {
                                        anchors.fill: parent; anchors.margins: 8; spacing: 10
                                        Rectangle { Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: barWin.airplaneMode ? Theme.accent : "#27272A"; Text { anchors.centerIn: parent; text: "󰀝"; color: barWin.airplaneMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                        Column { Layout.fillWidth: true; Text { text: "Airplane"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: barWin.airplaneMode ? "On" : "Off"; color: Theme.muted; font.pixelSize: 10 } }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: { barWin.airplaneMode = !barWin.airplaneMode; Quickshell.execDetached(["nmcli", "radio", "all", barWin.airplaneMode ? "off" : "on"]); if (barWin.airplaneMode) { barWin.wifiEnabled = false; barWin.btEnabled = false } } }
                                }

                                // Row 3 Col 1: Waybar
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
                                    RowLayout {
                                        anchors.fill: parent; anchors.margins: 8; spacing: 10
                                        Rectangle { Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19; color: "#27272A"; Text { anchors.centerIn: parent; text: "󰍜"; color: Theme.text; font.family: Theme.monoFont; font.pixelSize: 15 } }
                                        Column { Layout.fillWidth: true; Text { text: "Waybar"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold } Text { text: "Switch shell"; color: Theme.muted; font.pixelSize: 10 } }
                                    }
                                    MouseArea { anchors.fill: parent; onClicked: { Quickshell.execDetached(["sh", "-c", "nohup waybar >/dev/null 2>&1 & nohup swaync >/dev/null 2>&1 & sleep 0.15; pkill -x qs; pkill -x quickshell"]); Qt.quit() } }
                                }

                                // Row 3 Col 2: Power
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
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

                                // Row 4 Col 1: Hotspot
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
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

                                // Row 4 Col 2: Dark / Light Mode
                                Rectangle {
                                    Layout.fillWidth: true; Layout.fillHeight: true; radius: 27; color: Theme.surface
                                    RowLayout {
                                        anchors.fill: parent; anchors.margins: 8; spacing: 10
                                        Rectangle {
                                            Layout.preferredWidth: 38; Layout.preferredHeight: 38; radius: 19
                                            color: barWin.lightMode ? Theme.accent : Theme.bg
                                            Text {
                                                anchors.centerIn: parent
                                                text: barWin.lightMode ? "󰖨" : "󰖔"
                                                color: barWin.lightMode ? Theme.bg : Theme.accent
                                                font.family: Theme.monoFont; font.pixelSize: 16
                                            }
                                        }
                                        Column {
                                            Layout.fillWidth: true
                                            Text { text: barWin.lightMode ? "Light Mode" : "Dark Mode"; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold }
                                            Text { text: barWin.lightMode ? "Soft palette" : "Default theme"; color: Theme.muted; font.pixelSize: 10 }
                                        }
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.toggleLightMode() }
                                }
                            }

                            // RIGHT COLUMN: Notch/Pill toggle circle + vertical Display slider
                            ColumnLayout {
                                Layout.preferredWidth: 48; Layout.fillHeight: true; spacing: 10
                                Rectangle {
                                    Layout.preferredWidth: 48; Layout.preferredHeight: 48; radius: 24; color: barWin.pillMode ? Theme.accent : Theme.surface
                                    Text { anchors.centerIn: parent; text: "󰘖"; color: barWin.pillMode ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 17 }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.pillMode = !barWin.pillMode }
                                }
                                Rectangle {
                                    Layout.preferredWidth: 48; Layout.fillHeight: true; radius: 24; color: Theme.surface; clip: true
                                    readonly property real ratio: briSliderDrag.pressed ? briSliderDrag.dragRatio : Math.max(0.05, Math.min(1, barWin.brightnessPct / 100.0))
                                    Rectangle {
                                        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                        radius: 24; color: Theme.accent
                                        height: Math.max(48, Math.min(parent.height, parent.height * parent.ratio))
                                        Behavior on height { enabled: !briSliderDrag.pressed; NumberAnimation { duration: 100; easing.type: Easing.OutCubic } }
                                    }
                                    Text {
                                        anchors.top: parent.top; anchors.topMargin: 10; anchors.horizontalCenter: parent.horizontalCenter
                                        text: Math.round(parent.ratio * 100) + "%"
                                        color: parent.ratio > 0.88 ? "#000000" : Theme.text
                                        font.pixelSize: 10; font.weight: Font.DemiBold
                                    }
                                    Text {
                                        anchors.bottom: parent.bottom; anchors.bottomMargin: 15; anchors.horizontalCenter: parent.horizontalCenter
                                        text: "󰃠"; color: "#000000"; font.family: Theme.monoFont; font.pixelSize: 16
                                    }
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
                                        onPressed: mouse => { dragRatio = Math.max(0.05, Math.min(1, 1.0 - (mouse.y / height))); briApplyTimer.restart() }
                                        onPositionChanged: mouse => { if (pressed) { dragRatio = Math.max(0.05, Math.min(1, 1.0 - (mouse.y / height))); if (!briApplyTimer.running) briApplyTimer.start() } }
                                        onReleased: { briApplyTimer.stop(); let p = Math.round(Math.max(5, Math.min(100, dragRatio * 100))); barWin.brightnessPct = p; Quickshell.execDetached(["brightnessctl", "set", p + "%"]) }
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
                                width: ListView.view.width; height: 44; radius: 14; color: isActiveWifi ? Theme.surface : Theme.surface; border.width: 0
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
                                width: ListView.view.width; height: 44; radius: 14; color: modelData.connected ? Theme.surface : Theme.surface; border.width: 0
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
                                width: ListView.view.width; height: 46; radius: 12; color: modelData.active ? Theme.surface : Theme.surface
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
                                    width: 44; height: 44; radius: 22; color: index === barWin.powerIdx ? Theme.accent : Theme.surface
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
                            Layout.fillWidth: true; Layout.preferredHeight: 38; radius: 12; color: Theme.surface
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
                                width: ListView.view.width; height: 42; radius: 10; color: index === barWin.launcherIndex ? Theme.surface : "transparent"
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
                            Layout.fillWidth: true; Layout.preferredHeight: 38; radius: 12; color: Theme.surface
                            RowLayout {
                                anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 8
                                Text { text: "󰅌"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                                TextInput {
                                    id: clipInput; Layout.fillWidth: true; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; clip: true
                                    onTextChanged: { barWin.clipQuery = text; barWin.clipIndex = 0; barWin.updateFilteredClips() }
                                    Text { text: "Search clipboard..."; color: Theme.muted; visible: parent.text.length === 0 }
                                    Keys.onUpPressed: { barWin.clipIndex = Math.max(0, barWin.clipIndex - 1); clipList.positionViewAtIndex(barWin.clipIndex, ListView.Contain) }
                                    Keys.onDownPressed: { barWin.clipIndex = Math.min(barWin.filteredClips.length - 1, barWin.clipIndex + 1); clipList.positionViewAtIndex(barWin.clipIndex, ListView.Contain) }
                                    Keys.onReturnPressed: { let item = barWin.filteredClips[barWin.clipIndex]; if (item) { barWin.activeDrawer = ""; Quickshell.execDetached(["sh", "-c", "cliphist decode " + item.id + " | wl-copy && sleep 0.14 && (command -v wtype >/dev/null && wtype -M ctrl v -m ctrl || (command -v ydotool >/dev/null && ydotool key 29:1 47:1 47:0 29:0) || true)"]) } }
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
                                    width: ListView.view.width; height: modelData.isImage ? 56 : 38; radius: 10; color: index === barWin.clipIndex ? Theme.surface : "transparent"
                                    RowLayout {
                                        anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 10
                                        ClippingRectangle { visible: modelData.isImage; Layout.preferredWidth: 44; Layout.preferredHeight: 44; radius: 8; color: Theme.surface; Image { anchors.fill: parent; source: modelData.thumb; fillMode: Image.PreserveAspectCrop; asynchronous: true } }
                                        Text { Layout.fillWidth: true; text: modelData.isImage ? "Image (" + modelData.id + ")" : modelData.text; color: Theme.text; font.pixelSize: 12; elide: Text.ElideRight }
                                    }
                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { barWin.activeDrawer = ""; Quickshell.execDetached(["sh", "-c", "cliphist decode " + modelData.id + " | wl-copy && sleep 0.14 && (command -v wtype >/dev/null && wtype -M ctrl v -m ctrl || (command -v ydotool >/dev/null && ydotool key 29:1 47:1 47:0 29:0) || true)"]) } }
                                }
                            }
                        }
                    }
                }

                // 8. THEME PICKER (2-step: Category -> Themes)
                Item {
                    id: themeRoot; property bool applyPairedWallpaper: true
                    anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "themes"
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 140 } }
                    Keys.onLeftPressed: {
                        if (barWin.themeStep === "categories") { barWin.themeCatIndex = Math.max(0, barWin.themeCatIndex - 1); themeCatList.positionViewAtIndex(barWin.themeCatIndex, ListView.Contain) }
                        else { barWin.pickerIndex = Math.max(0, barWin.pickerIndex - 1); themeList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    }
                    Keys.onRightPressed: {
                        if (barWin.themeStep === "categories") { barWin.themeCatIndex = Math.min(barWin.themeCategories.length - 1, barWin.themeCatIndex + 1); themeCatList.positionViewAtIndex(barWin.themeCatIndex, ListView.Contain) }
                        else { barWin.pickerIndex = Math.min(barWin.filteredThemes.length - 1, barWin.pickerIndex + 1); themeList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    }
                    Keys.onReturnPressed: {
                        if (barWin.themeStep === "categories") {
                            barWin.themeCategory = barWin.themeCategories[barWin.themeCatIndex]
                            barWin.themeQuery = ""; barWin.pickerIndex = 0
                            barWin.updateFilteredThemes()
                            barWin.themeStep = "themes"
                            Qt.callLater(() => themeInput.forceActiveFocus())
                        } else if (barWin.filteredThemes[barWin.pickerIndex]) {
                            barWin.applyTheme(barWin.filteredThemes[barWin.pickerIndex], themeRoot.applyPairedWallpaper)
                            barWin.activeDrawer = ""
                        }
                    }
                    Keys.onEscapePressed: {
                        if (barWin.themeStep === "themes") { barWin.themeStep = "categories"; Qt.callLater(() => themeRoot.forceActiveFocus()) }
                        else barWin.activeDrawer = ""
                    }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 12
                        RowLayout {
                            Layout.fillWidth: true; spacing: 8
                            Rectangle {
                                visible: barWin.themeStep === "themes"
                                width: 78; height: 24; radius: 12; color: Theme.surface
                                border.width: 1; border.color: Theme.border
                                Text { anchors.centerIn: parent; text: "‹ Back"; color: Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { barWin.themeStep = "categories"; Qt.callLater(() => themeRoot.forceActiveFocus()) } }
                            }
                            Text {
                                visible: barWin.themeStep === "categories"
                                text: "Choose Theme Category"
                                color: Theme.text; font.pixelSize: 14; font.weight: Font.DemiBold
                                Layout.fillWidth: true
                            }
                            Text { visible: barWin.themeStep === "themes"; text: "󰍉"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 13 }
                            TextInput {
                                id: themeInput; visible: barWin.themeStep === "themes"
                                Layout.fillWidth: true; color: Theme.text; font.family: Theme.fontFamily; font.pixelSize: 13; clip: true
                                onTextChanged: { barWin.themeQuery = text; barWin.pickerIndex = 0; barWin.updateFilteredThemes() }
                                Text { text: "Search " + barWin.themeCategory + "..."; color: Theme.muted; visible: parent.text.length === 0 }
                                Keys.onLeftPressed: { barWin.pickerIndex = Math.max(0, barWin.pickerIndex - 1); themeList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                                Keys.onRightPressed: { barWin.pickerIndex = Math.min(barWin.filteredThemes.length - 1, barWin.pickerIndex + 1); themeList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                                Keys.onReturnPressed: { if (barWin.filteredThemes[barWin.pickerIndex]) { barWin.applyTheme(barWin.filteredThemes[barWin.pickerIndex], themeRoot.applyPairedWallpaper); barWin.activeDrawer = "" } }
                                Keys.onEscapePressed: { barWin.themeStep = "categories"; Qt.callLater(() => themeRoot.forceActiveFocus()) }
                            }
                            Rectangle {
                                width: 88; height: 22; radius: 11
                                color: themeRoot.applyPairedWallpaper ? Theme.accent : Theme.surface
                                border.width: 1; border.color: themeRoot.applyPairedWallpaper ? Theme.accent : Theme.border
                                Text {
                                    anchors.centerIn: parent
                                    text: themeRoot.applyPairedWallpaper ? "Pair Wall" : "Keep Wall"
                                    color: themeRoot.applyPairedWallpaper ? "#000000" : Theme.muted
                                    font.pixelSize: 10; font.weight: Font.DemiBold
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: themeRoot.applyPairedWallpaper = !themeRoot.applyPairedWallpaper }
                            }
                            Text {
                                text: barWin.themeStep === "categories" ? ((barWin.themeCatIndex + 1) + "/" + barWin.themeCategories.length) : (barWin.filteredThemes.length > 0 ? ((barWin.pickerIndex + 1) + "/" + barWin.filteredThemes.length) : "0/0")
                                color: Theme.muted; font.pixelSize: 11
                            }
                        }
                        // Step 1: Category cards (horizontal strip matching wallpaper preview dimensions)
                        ListView {
                            id: themeCatList; visible: barWin.themeStep === "categories"
                            Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: barWin.themeCategories; currentIndex: barWin.themeCatIndex
                            delegate: Rectangle {
                                width: 170; height: 108; radius: 12
                                color: Theme.surface
                                border.width: index === barWin.themeCatIndex ? 2 : 1
                                border.color: index === barWin.themeCatIndex ? Theme.accent : Theme.border
                                Column {
                                    anchors.centerIn: parent; spacing: 7
                                    Row {
                                        anchors.horizontalCenter: parent.horizontalCenter; spacing: 5
                                        Repeater {
                                            model: modelData === "Manga" ? ["#0C0D0F", "#FFFFFF", "#FF4252"] : (modelData === "Mono" ? ["#000000", "#FFFFFF", "#9CA3AF"] : (modelData === "Blue" ? ["#122238", "#3DE0CB", "#63C5FF"] : (modelData === "Green" ? ["#10221C", "#3ADE72", "#82E09A"] : (modelData === "Red" ? ["#24090B", "#FF3B4E", "#E35847"] : (modelData === "Colourful" ? ["#1B1424", "#FF4F87", "#FF7AA8"] : ["#241F15", "#E8C97E", "#D9A773"])))))
                                            Rectangle { width: 11; height: 11; radius: 5.5; color: modelData; border.width: 0.5; border.color: "#44FFFFFF" }
                                        }
                                    }
                                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: {
                                            let cnt = 0
                                            for (let i = 0; i < barWin.allThemes.length; i++) if ((barWin.allThemes[i].themeCat || "") === modelData) cnt++
                                            return cnt + " theme" + (cnt === 1 ? "" : "s")
                                        }
                                        color: Theme.muted; font.pixelSize: 10
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        barWin.themeCatIndex = index
                                        barWin.themeCategory = modelData
                                        barWin.themeQuery = ""; barWin.pickerIndex = 0
                                        barWin.updateFilteredThemes()
                                        barWin.themeStep = "themes"
                                        Qt.callLater(() => themeInput.forceActiveFocus())
                                    }
                                }
                            }
                        }
                        // Step 2: Themes inside chosen category
                        ListView {
                            id: themeList; visible: barWin.themeStep === "themes"
                            Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: barWin.filteredThemes; currentIndex: barWin.pickerIndex
                            delegate: Rectangle {
                                width: 148; height: 112; radius: 12; color: modelData.bg || Theme.bg
                                border.width: index === barWin.pickerIndex ? 2 : 1; border.color: index === barWin.pickerIndex ? modelData.accent : modelData.surface
                                Column {
                                    anchors.centerIn: parent; spacing: 7
                                    Row { anchors.horizontalCenter: parent.horizontalCenter; spacing: 5; Repeater { model: [modelData.bg || modelData.surface, modelData.surface, modelData.accent, modelData.text, modelData.muted]; Rectangle { width: 12; height: 12; radius: 6; color: modelData; border.width: 0.5; border.color: "#33FFFFFF" } } }
                                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.name; color: modelData.text || Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { barWin.pickerIndex = index; barWin.applyTheme(modelData, themeRoot.applyPairedWallpaper); barWin.activeDrawer = "" } }
                            }
                        }
                        Text {
                            Layout.alignment: Qt.AlignRight
                            text: barWin.themeStep === "categories" ? "Enter to open category   ·   Esc to close" : "Enter to apply   ·   Esc for categories"
                            color: Theme.muted; font.pixelSize: 10
                        }
                    }
                }

                // 9. WALLPAPER PICKER (2-step: Category -> Previews only, low-RAM thumbnails)
                Item {
                    id: wallRoot; anchors.fill: parent; anchors.margins: 16; visible: barWin.activeDrawer === "wallpapers"
                    property bool matchThemeOnWallpaper: true
                    opacity: visible ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 140 } }
                    Keys.onLeftPressed: {
                        if (barWin.wallStep === "categories") { barWin.wallCatIndex = Math.max(0, barWin.wallCatIndex - 1); wallCatList.positionViewAtIndex(barWin.wallCatIndex, ListView.Contain) }
                        else { barWin.pickerIndex = Math.max(0, barWin.pickerIndex - 1); wallList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    }
                    Keys.onRightPressed: {
                        if (barWin.wallStep === "categories") { barWin.wallCatIndex = Math.min(barWin.wallCategories.length - 1, barWin.wallCatIndex + 1); wallCatList.positionViewAtIndex(barWin.wallCatIndex, ListView.Contain) }
                        else { barWin.pickerIndex = Math.min(barWin.filteredWallpapers.length - 1, barWin.pickerIndex + 1); wallList.positionViewAtIndex(barWin.pickerIndex, ListView.Contain) }
                    }
                    Keys.onReturnPressed: {
                        if (barWin.wallStep === "categories") {
                            barWin.wallCategory = barWin.wallCategories[barWin.wallCatIndex]
                            barWin.pickerIndex = 0
                            barWin.updateFilteredWallpapers()
                            barWin.wallStep = "wallpapers"
                        } else if (barWin.filteredWallpapers[barWin.pickerIndex]) {
                            barWin.applyWallpaper(barWin.filteredWallpapers[barWin.pickerIndex].wallpaper, wallRoot.matchThemeOnWallpaper)
                            barWin.activeDrawer = ""
                        }
                    }
                    Keys.onEscapePressed: {
                        if (barWin.wallStep === "wallpapers") barWin.wallStep = "categories"
                        else barWin.activeDrawer = ""
                    }
                    ColumnLayout {
                        anchors.fill: parent; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true; spacing: 10
                            Rectangle {
                                visible: barWin.wallStep === "wallpapers"
                                width: 78; height: 24; radius: 12; color: Theme.surface
                                border.width: 1; border.color: Theme.border
                                Text { anchors.centerIn: parent; text: "‹ Back"; color: Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.wallStep = "categories" }
                            }
                            Text { text: barWin.wallStep === "categories" ? "Choose Wallpaper Category" : barWin.wallCategory; color: Theme.text; font.pixelSize: 14; font.weight: Font.DemiBold }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                width: 98; height: 22; radius: 11
                                color: wallRoot.matchThemeOnWallpaper ? Theme.accent : Theme.surface
                                border.width: 1; border.color: wallRoot.matchThemeOnWallpaper ? Theme.accent : Theme.border
                                Text {
                                    anchors.centerIn: parent
                                    text: wallRoot.matchThemeOnWallpaper ? "Match Theme" : "Keep Theme"
                                    color: wallRoot.matchThemeOnWallpaper ? "#000000" : Theme.muted
                                    font.pixelSize: 10; font.weight: Font.DemiBold
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: wallRoot.matchThemeOnWallpaper = !wallRoot.matchThemeOnWallpaper }
                            }
                            Text {
                                text: barWin.wallStep === "categories" ? ((barWin.wallCatIndex + 1) + "/" + barWin.wallCategories.length) : (barWin.filteredWallpapers.length > 0 ? ((barWin.pickerIndex + 1) + "/" + barWin.filteredWallpapers.length) : "0/0")
                                color: Theme.muted; font.pixelSize: 11
                            }
                        }
                        // Step 1: Category cards (horizontal strip matching wallpaper preview dimensions)
                        ListView {
                            id: wallCatList; visible: barWin.wallStep === "categories"
                            Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: barWin.wallCategories; currentIndex: barWin.wallCatIndex
                            delegate: Rectangle {
                                width: 170; height: 108; radius: 12
                                color: Theme.surface
                                border.width: index === barWin.wallCatIndex ? 2 : 1
                                border.color: index === barWin.wallCatIndex ? Theme.accent : Theme.border
                                Column {
                                    anchors.centerIn: parent; spacing: 7
                                    Row {
                                        anchors.horizontalCenter: parent.horizontalCenter; spacing: 5
                                        Repeater {
                                            model: modelData === "Manga" ? ["#0C0D0F", "#FFFFFF", "#FF4252"] : (modelData === "Anime" ? ["#241F15", "#E8C97E", "#FF3B4E"] : (modelData === "Colourful" ? ["#1B1424", "#FF4F87", "#EF4D4D"] : (modelData === "Abstract" ? ["#000000", "#FFFFFF", "#5AD1A4"] : (modelData === "Art" ? ["#181715", "#84C2DB", "#E5C158"] : (modelData === "Background" ? ["#112426", "#63C5FF", "#82E09A"] : ["#17181B", "#D4D6DC", "#FF3824"])))))
                                            Rectangle { width: 11; height: 11; radius: 5.5; color: modelData; border.width: 0.5; border.color: "#44FFFFFF" }
                                        }
                                    }
                                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: {
                                            let cnt = 0
                                            for (let i = 0; i < barWin.allThemes.length; i++) if ((barWin.allThemes[i].wallCat || "") === modelData) cnt++
                                            return cnt + " wall" + (cnt === 1 ? "" : "s")
                                        }
                                        color: Theme.muted; font.pixelSize: 10
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        barWin.wallCatIndex = index
                                        barWin.wallCategory = modelData
                                        barWin.pickerIndex = 0
                                        barWin.updateFilteredWallpapers()
                                        barWin.wallStep = "wallpapers"
                                    }
                                }
                            }
                        }
                        // Step 2: Previews only (zero filenames)
                        ListView {
                            id: wallList; visible: barWin.wallStep === "wallpapers"
                            Layout.fillWidth: true; Layout.fillHeight: true; orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: barWin.filteredWallpapers; currentIndex: barWin.pickerIndex
                            cacheBuffer: 360
                            delegate: ClippingRectangle {
                                width: 170; height: 108; radius: 12
                                color: Theme.surface
                                border.width: index === barWin.pickerIndex ? 2 : 1
                                border.color: index === barWin.pickerIndex ? modelData.accent : Theme.border
                                Image {
                                    anchors.fill: parent
                                    source: modelData.wallpaper ? (modelData.wallpaper.indexOf("file://") === 0 ? modelData.wallpaper : ("file://" + modelData.wallpaper)) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true; cache: false
                                    sourceSize: Qt.size(340, 200)
                                }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: { barWin.pickerIndex = index; barWin.applyWallpaper(modelData.wallpaper, wallRoot.matchThemeOnWallpaper); barWin.activeDrawer = "" }
                                }
                            }
                        }
                    }
                }

                // 11. DIGITAL WELLBEING DRAWER (bubble circles style)
                Item {
                    anchors.fill: parent; anchors.margins: 22
                    visible: barWin.activeDrawer === "wellbeing"
                    opacity: visible ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    // Top bar
                    RowLayout {
                        anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
                        Text { text: "Screen time"; color: Theme.text; font.pixelSize: 16; font.weight: Font.DemiBold }
                        Item { Layout.fillWidth: true }
                        Text {
                            text: "↻"; color: Theme.muted; font.pixelSize: 17; Layout.rightMargin: 10
                            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: { let arr = []; for (let k in barWin.appUsageMap) arr.push({ name: k, sec: barWin.appUsageMap[k] }); arr.sort(function(a, b) { return b.sec - a.sec }); barWin.appUsageList = arr.slice(0, 6) } }
                        }
                        Text { text: "✕"; color: Theme.muted; font.pixelSize: 14; MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.activeDrawer = "" } }
                    }

                    // Left: Big total + top 3 dot legend
                    ColumnLayout {
                        anchors.left: parent.left; anchors.top: parent.top; anchors.topMargin: 52; anchors.bottom: parent.bottom
                        width: parent.width * 0.52; spacing: 18
                        Text {
                            text: barWin.formatScreenTime(barWin.totalScreenSec)
                            color: Theme.text; font.pixelSize: 40; font.weight: Font.Bold
                        }
                        Item { Layout.fillHeight: true }
                        ColumnLayout {
                            Layout.fillWidth: true; spacing: 10
                            Repeater {
                                model: barWin.appUsageList.slice(0, 3).reverse()
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 10
                                    Rectangle {
                                        width: 14; height: 14; radius: 7
                                        color: index === 0 ? "#D8D8DE" : (index === 1 ? Theme.muted : Theme.accent)
                                    }
                                    Text {
                                        Layout.fillWidth: true; text: modelData.name
                                        color: Theme.text; font.pixelSize: 13; font.weight: Font.Medium; elide: Text.ElideRight
                                    }
                                }
                            }
                            Text {
                                visible: barWin.appUsageList.length === 0
                                text: "Start using apps to track time"
                                color: Theme.muted; font.pixelSize: 12
                            }
                        }
                    }

                    // Right: 3 proportional stacked/overlapping circles (official Digital Wellbeing style)
                    Item {
                        anchors.right: parent.right; anchors.rightMargin: 4; anchors.top: parent.top; anchors.topMargin: 42; anchors.bottom: parent.bottom
                        width: 168

                        // Circle 1 (largest, bottom — top #1 app)
                        Rectangle {
                            visible: barWin.appUsageList.length >= 1
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom; anchors.bottomMargin: -6
                            width: 124; height: 124; radius: 62
                            color: Theme.accent
                            Text {
                                anchors.centerIn: parent
                                text: barWin.appUsageList.length >= 1 ? barWin.formatScreenTime(barWin.appUsageList[0].sec) : ""
                                color: "#0B0B0D"; font.pixelSize: 17; font.weight: Font.Bold
                            }
                        }

                        // Circle 2 (medium, middle-left — #2 app)
                        Rectangle {
                            visible: barWin.appUsageList.length >= 2
                            anchors.left: parent.left; anchors.leftMargin: 6
                            anchors.bottom: parent.bottom; anchors.bottomMargin: 96
                            width: 82; height: 82; radius: 41
                            color: Theme.muted
                            z: 2
                            Text {
                                anchors.centerIn: parent
                                text: barWin.appUsageList.length >= 2 ? barWin.formatScreenTime(barWin.appUsageList[1].sec) : ""
                                color: "#0B0B0D"; font.pixelSize: 14; font.weight: Font.Bold
                            }
                        }

                        // Circle 3 (smallest, top-left — #3 app)
                        Rectangle {
                            visible: barWin.appUsageList.length >= 3
                            anchors.left: parent.left; anchors.leftMargin: 12
                            anchors.top: parent.top; anchors.topMargin: 0
                            width: 56; height: 56; radius: 28
                            color: "#D8D8DE"
                            z: 3
                            Text {
                                anchors.centerIn: parent
                                text: barWin.appUsageList.length >= 3 ? barWin.formatScreenTime(barWin.appUsageList[2].sec) : ""
                                color: "#0B0B0D"; font.pixelSize: 12; font.weight: Font.Bold
                            }
                        }
                    }
                }

                // 10. NOTIFICATIONS DRAWER (inside pill, opened by clicking notification count on hover menu)
                ColumnLayout {
                    anchors.fill: parent; anchors.margins: 18
                    visible: barWin.activeDrawer === "notifications"
                    opacity: visible ? 1 : 0; spacing: 12
                    Behavior on opacity { NumberAnimation { duration: 140 } }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 8
                        ColumnLayout {
                            spacing: 1
                            Text { text: "Notifications"; color: Theme.text; font.pixelSize: 16; font.weight: Font.Bold }
                            Text { text: barWin.notifHistory.length === 0 ? "All caught up" : (barWin.notifHistory.length + " notification" + (barWin.notifHistory.length > 1 ? "s" : "")); color: Theme.muted; font.pixelSize: 11 }
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            Layout.preferredWidth: 74; Layout.preferredHeight: 30; radius: 15
                            color: barWin.notifMuted ? Theme.accent : Theme.surface
                            RowLayout {
                                anchors.centerIn: parent; spacing: 5
                                Text { text: barWin.notifMuted ? "󰂛" : "󰂚"; color: barWin.notifMuted ? "#000000" : Theme.text; font.family: Theme.monoFont; font.pixelSize: 12 }
                                Text { text: barWin.notifMuted ? "Muted" : "Mute"; color: barWin.notifMuted ? "#000000" : Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.notifMuted = !barWin.notifMuted }
                        }
                        Rectangle {
                            Layout.preferredWidth: 80; Layout.preferredHeight: 30; radius: 15
                            color: barWin.notifHistory.length > 0 ? Theme.surface : Theme.surface
                            Text { anchors.centerIn: parent; text: "Clear All"; color: barWin.notifHistory.length > 0 ? Theme.text : "#52525B"; font.pixelSize: 11; font.weight: Font.Medium }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; enabled: barWin.notifHistory.length > 0; onClicked: barWin.clearAllNotifications() }
                        }
                        Text { text: "✕"; color: Theme.muted; font.pixelSize: 14; Layout.leftMargin: 4; MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.activeDrawer = "" } }
                    }

                    Item {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        Column {
                            anchors.centerIn: parent; spacing: 8
                            visible: barWin.notifHistory.length === 0
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "󰂚"; color: "#52525B"; font.family: Theme.monoFont; font.pixelSize: 38 }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "All caught up!"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "No new notifications at the moment."; color: Theme.muted; font.pixelSize: 11 }
                        }
                        ListView {
                            anchors.fill: parent; clip: true; spacing: 8
                            visible: barWin.notifHistory.length > 0
                            model: barWin.notifHistory
                            delegate: Rectangle {
                                width: ListView.view.width; height: notifInnerCol.implicitHeight + 20; radius: 14; color: Theme.surface
                                RowLayout {
                                    anchors.fill: parent; anchors.margins: 10; spacing: 10
                                    Rectangle {
                                        Layout.preferredWidth: 32; Layout.preferredHeight: 32; radius: 10; color: Theme.surface; Layout.alignment: Qt.AlignTop
                                        Text { anchors.centerIn: parent; text: "󰍡"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 14 }
                                    }
                                    ColumnLayout {
                                        id: notifInnerCol; Layout.fillWidth: true; spacing: 2
                                        Text { Layout.fillWidth: true; text: modelData.appName + " · " + modelData.timeStr; color: Theme.muted; font.pixelSize: 10; elide: Text.ElideRight }
                                        Text { Layout.fillWidth: true; text: modelData.summary; color: Theme.text; font.pixelSize: 12; font.weight: Font.DemiBold; elide: Text.ElideRight }
                                        Text { Layout.fillWidth: true; visible: modelData.body !== ""; text: modelData.body; color: Theme.muted; font.pixelSize: 11; wrapMode: Text.WordWrap; maximumLineCount: 2; elide: Text.ElideRight }
                                    }
                                    Text { text: "✕"; color: "#52525B"; font.pixelSize: 11; Layout.alignment: Qt.AlignTop; MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.dismissNotification(modelData.uid) } }
                                }
                            }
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
            command: ["sh", "-c", "head -n 1 /proc/stat; echo '---RAM---'; free -m | awk '/Mem:/ {printf \"%d\", $3*100/$2}'; echo ''; echo '---CPUAPPS---'; ps -eo %cpu,comm --sort=-%cpu --no-headers | head -n 6; echo '---MEMAPPS---'; ps -eo rss,comm --no-headers | awk '{k=$2; for(i=3;i<=NF;i++) k=k\" \"$i; sum[k]+=$1} END {for(k in sum) if(sum[k]>0) printf \"%d %s\\n\", sum[k], k}' | sort -rn | head -n 6"]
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
                            if (c.length >= 2) cList.push({ name: c.slice(1).join(" "), pct: parseFloat(c[0]) || 0 })
                        }
                        sysWin.topCpuApps = cList.slice(0, 5)
                        if (appParts.length > 1) {
                            let mLines = appParts[1].trim().split("\n")
                            let mList = []
                            for (let j = 0; j < mLines.length; j++) {
                                let m = mLines[j].trim().split(/\s+/)
                                if (m.length >= 2) mList.push({ name: m.slice(1).join(" "), mb: Math.round((parseInt(m[0]) || 0) / 1024) })
                            }
                            sysWin.topMemApps = mList.slice(0, 5)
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
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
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
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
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
                color: Theme.bg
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
                                        Layout.fillWidth: true; Layout.preferredHeight: 14; radius: 7; color: Theme.surface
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
                                Rectangle { Layout.preferredWidth: 70; Layout.preferredHeight: 5; radius: 2.5; color: Theme.surface; Rectangle { height: parent.height; radius: 2.5; color: Theme.accent; width: parent.width * Math.min(1, modelData.pct / 100.0) } }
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

    // =========================================================================
    // 4. RIGHT-SIDE TODO EDGE DRAWER (flush + concave ears in Island mode, floating in Pill mode)
    // =========================================================================
    PanelWindow {
        id: rightTodoWin
        visible: !barWin.isFullscreen
        anchors.right: true; anchors.top: true; anchors.bottom: true
        implicitWidth: 350
        exclusiveZone: 0
        color: "transparent"
        WlrLayershell.namespace: "sane-right-todo"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: barWin.rightTodoOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        mask: Region { item: rightTodoHitArea }

        Timer { id: rightTodoAutoHide; interval: 260; onTriggered: if (!barWin.workspaceIsEmpty && !rightTodoHover.hovered) barWin.rightTodoOpen = false }

        Item {
            id: rightTodoHitArea
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: barWin.rightTodoOpen ? (barWin.pillMode ? 330 : 326) : 20
            height: barWin.rightTodoOpen ? (barWin.pillMode ? 440 : 468) : 120
            Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }
            Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }

            HoverHandler {
                id: rightTodoHover
                onHoveredChanged: {
                    if (hovered) rightTodoAutoHide.stop()
                    else if (!barWin.workspaceIsEmpty && barWin.rightTodoOpen) rightTodoAutoHide.restart()
                }
            }

            // Concave ears connecting rightTodoCard to the right bezel lining in Notch/Island mode
            Canvas {
                visible: !barWin.pillMode && barWin.rightTodoOpen
                anchors.bottom: rightTodoCard.top; anchors.bottomMargin: -1
                anchors.right: rightTodoCard.right; anchors.rightMargin: 3
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(18, 19); ctx.lineTo(18, 0); ctx.lineTo(0, 19)
                    ctx.closePath(); ctx.fill()
                    ctx.globalCompositeOperation = "destination-out"
                    ctx.beginPath(); ctx.arc(0, 0, 18, 0, Math.PI * 2); ctx.fill()
                }
            }
            Canvas {
                visible: !barWin.pillMode && barWin.rightTodoOpen
                anchors.top: rightTodoCard.bottom; anchors.topMargin: -1
                anchors.right: rightTodoCard.right; anchors.rightMargin: 3
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(18, 0); ctx.lineTo(18, 19); ctx.lineTo(0, 0)
                    ctx.closePath(); ctx.fill()
                    ctx.globalCompositeOperation = "destination-out"
                    ctx.beginPath(); ctx.arc(0, 19, 18, 0, Math.PI * 2); ctx.fill()
                }
            }

            // Slightly wider white edge string (splits into open-todo count segments on hover)
            Item {
                id: rightTodoStrip
                anchors.right: parent.right; anchors.rightMargin: barWin.pillMode ? 3 : 1
                anchors.verticalCenter: parent.verticalCenter
                width: rightStripMa.containsMouse ? 14 : 7
                height: rightStripMa.containsMouse ? 96 : 58
                visible: !barWin.rightTodoOpen
                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }

                Rectangle {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    width: 4.5; height: 54; radius: 2.25; color: Theme.accent
                    opacity: rightStripMa.containsMouse ? 0 : 1
                    Behavior on opacity { NumberAnimation { duration: 140 } }
                }

                Column {
                    anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    opacity: rightStripMa.containsMouse ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 160 } }
                    Repeater {
                        model: Math.max(1, Math.min(8, barWin.openTodoCount()))
                        Rectangle {
                            width: 6
                            height: Math.max(6, Math.min(18, Math.floor(70 / Math.max(1, Math.min(8, barWin.openTodoCount()))) - 3))
                            radius: 3
                            color: Theme.bg
                            border.width: 1; border.color: Theme.accent
                        }
                    }
                }

                MouseArea {
                    id: rightStripMa
                    anchors.fill: parent; anchors.margins: -8
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: barWin.rightTodoOpen = true
                }
            }

            // Todo Panel (emerges smoothly from right bezel in Island mode)
            Rectangle {
                id: rightTodoCard
                MouseArea {
                    anchors.right: parent.right; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 18; z: 20; visible: barWin.rightTodoOpen; cursorShape: Qt.PointingHandCursor
                    onClicked: barWin.rightTodoOpen = false
                }
                anchors.right: parent.right; anchors.rightMargin: barWin.pillMode ? 6 : 0
                anchors.verticalCenter: parent.verticalCenter
                width: barWin.rightTodoOpen ? 318 : 0
                height: 430
                topLeftRadius: 22; bottomLeftRadius: 22
                topRightRadius: barWin.pillMode ? 22 : 0; bottomRightRadius: barWin.pillMode ? 22 : 0
                color: Theme.bg
                clip: true
                Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }

                ColumnLayout {
                    width: 318 - 36; height: 430 - 36
                    anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
                    spacing: 12
                    opacity: barWin.rightTodoOpen ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    RowLayout {
                        Layout.fillWidth: true
                        ColumnLayout {
                            spacing: 1
                            Text { text: "Todos"; color: Theme.text; font.pixelSize: 16; font.weight: Font.Bold }
                            Text { text: barWin.openTodoCount() === 0 ? "All caught up" : (barWin.openTodoCount() + " left for today"); color: Theme.muted; font.pixelSize: 11 }
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            Layout.preferredWidth: 26; Layout.preferredHeight: 26; radius: 13
                            color: Theme.surface
                            Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: 15; font.weight: Font.Bold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.openQuickAdd("todos") }
                        }
                        // (Invisible outer-edge close strip sits on rightTodoCard)
                    }

                    Item {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        Column {
                            anchors.centerIn: parent; spacing: 6
                            visible: barWin.todos.length === 0
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "✓"; color: "#52525B"; font.pixelSize: 28 }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "All caught up!"; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
                        }
                        ListView {
                            anchors.fill: parent; clip: true; spacing: 8
                            visible: barWin.todos.length > 0
                            model: barWin.todos
                            delegate: Rectangle {
                                width: ListView.view.width; height: 42; radius: 12; color: modelData.done ? Theme.bg : Theme.surface
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 12; anchors.rightMargin: 12; spacing: 10
                                    Rectangle {
                                        Layout.preferredWidth: 18; Layout.preferredHeight: 18; radius: 9
                                        color: modelData.done ? Theme.accent : "transparent"
                                        border.width: modelData.done ? 0 : 1.5
                                        border.color: "#52525B"
                                        Text { anchors.centerIn: parent; visible: modelData.done; text: "✓"; color: "#000000"; font.pixelSize: 11; font.weight: Font.Bold }
                                        MouseArea {
                                            anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                let copy = barWin.todos.slice()
                                                copy[index] = { text: copy[index].text, done: !copy[index].done }
                                                barWin.todos = copy
                                            }
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true; text: modelData.text
                                        color: modelData.done ? Theme.muted : Theme.text
                                        font.strikeout: modelData.done; font.pixelSize: 12; elide: Text.ElideRight
                                    }
                                    Text {
                                        text: "✕"; color: "#52525B"; font.pixelSize: 11
                                        MouseArea {
                                            anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                let copy = barWin.todos.slice()
                                                copy.splice(index, 1)
                                                barWin.todos = copy
                                            }
                                        }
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
    // 5. LEFT-SIDE WEATHER (SUN ARC) + ENLARGED CALENDAR (flush + concave ears in Island mode)
    // =========================================================================
    PanelWindow {
        id: leftWeatherWin
        visible: !barWin.isFullscreen
        anchors.left: true; anchors.top: true
        margins.top: 56
        implicitWidth: 356; implicitHeight: 344
        exclusiveZone: 0
        color: "transparent"
        WlrLayershell.namespace: "sane-left-weather"
        WlrLayershell.layer: WlrLayer.Overlay
        mask: Region { item: leftWeatherHit }

        Timer { id: leftWeatherAutoHide; interval: 260; onTriggered: if (!barWin.workspaceIsEmpty && !leftWeatherHover.hovered) barWin.leftWeatherOpen = false }

        Item {
            id: leftWeatherHit
            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
            width: barWin.leftWeatherOpen ? (barWin.pillMode ? 344 : 340) : 20
            height: barWin.leftWeatherOpen ? (barWin.pillMode ? 308 : 340) : 96
            Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }
            Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }

            HoverHandler {
                id: leftWeatherHover
                onHoveredChanged: {
                    if (hovered) leftWeatherAutoHide.stop()
                    else if (!barWin.workspaceIsEmpty && barWin.leftWeatherOpen) leftWeatherAutoHide.restart()
                }
            }

            // Concave ears connecting leftWeatherCard to left bezel lining in Island mode
            Canvas {
                visible: !barWin.pillMode && barWin.leftWeatherOpen
                anchors.bottom: leftWeatherCard.top; anchors.bottomMargin: -1
                anchors.left: leftWeatherCard.left; anchors.leftMargin: 3
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(0, 19); ctx.lineTo(0, 0); ctx.lineTo(18, 19)
                    ctx.closePath(); ctx.fill()
                    ctx.globalCompositeOperation = "destination-out"
                    ctx.beginPath(); ctx.arc(18, 0, 18, 0, Math.PI * 2); ctx.fill()
                }
            }
            Canvas {
                visible: !barWin.pillMode && barWin.leftWeatherOpen
                anchors.top: leftWeatherCard.bottom; anchors.topMargin: -1
                anchors.left: leftWeatherCard.left; anchors.leftMargin: 3
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(0, 19); ctx.lineTo(18, 0)
                    ctx.closePath(); ctx.fill()
                    ctx.globalCompositeOperation = "destination-out"
                    ctx.beginPath(); ctx.arc(18, 19, 18, 0, Math.PI * 2); ctx.fill()
                }
            }

            Rectangle {
                anchors.left: parent.left; anchors.leftMargin: barWin.pillMode ? 3 : 1
                anchors.verticalCenter: parent.verticalCenter
                width: weatherStripMa.containsMouse ? 6 : 4.5
                height: weatherStripMa.containsMouse ? 76 : 52
                radius: 2.5
                color: weatherStripMa.containsMouse ? Theme.bg : Theme.accent
                border.width: weatherStripMa.containsMouse ? 1 : 0
                border.color: Theme.accent
                visible: !barWin.leftWeatherOpen
                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
                Behavior on color { ColorAnimation { duration: 140 } }
                MouseArea {
                    id: weatherStripMa
                    anchors.fill: parent; anchors.margins: -8
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: { barWin.leftWeatherOpen = true; weatherFetchProc.running = true }
                }
            }

            Rectangle {
                id: leftWeatherCard
                anchors.left: parent.left; anchors.leftMargin: barWin.pillMode ? 6 : 0
                anchors.verticalCenter: parent.verticalCenter
                width: barWin.leftWeatherOpen ? 334 : 0
                height: 302
                topLeftRadius: barWin.pillMode ? 22 : 0; bottomLeftRadius: barWin.pillMode ? 22 : 0
                topRightRadius: 22; bottomRightRadius: 22
                color: Theme.bg
                clip: true
                Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }
                MouseArea {
                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 18; z: 20; visible: barWin.leftWeatherOpen; cursorShape: Qt.PointingHandCursor
                    onClicked: barWin.leftWeatherOpen = false
                }

                ColumnLayout {
                    width: 334 - 32; height: 302 - 26
                    anchors.left: parent.left; anchors.leftMargin: 16; anchors.verticalCenter: parent.verticalCenter
                    spacing: 6
                    opacity: barWin.leftWeatherOpen ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    RowLayout {
                        Layout.fillWidth: true
                        ColumnLayout {
                            spacing: 1
                            Text { text: "Ludhiana, Punjab"; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
                            Text { text: barWin.weatherDesc; color: Theme.muted; font.pixelSize: 11 }
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            Layout.preferredHeight: 18; Layout.preferredWidth: dnTxt.implicitWidth + 12; radius: 9
                            color: Theme.surface
                            Text {
                                id: dnTxt; anchors.centerIn: parent
                                text: (barWin.weatherSunProgress >= 0 && barWin.weatherSunProgress <= 1) ? "Day" : "Night"
                                color: Theme.accent; font.pixelSize: 9; font.weight: Font.DemiBold
                            }
                        }
                        Text {
                            text: "↻"; color: Theme.accent; font.pixelSize: 15
                            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: weatherFetchProc.running = true }
                        }
                        // (Invisible outer-edge close strip sits on leftWeatherCard)
                    }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 10
                        Text { text: barWin.weatherGlyph(barWin.weatherCode, !(barWin.weatherSunProgress >= 0 && barWin.weatherSunProgress <= 1)); color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 32; Layout.alignment: Qt.AlignVCenter }
                        Text { text: barWin.weatherTemp; color: Theme.text; font.pixelSize: 34; font.weight: Font.Bold; Layout.alignment: Qt.AlignVCenter }
                        Item { Layout.fillWidth: true }
                        Column {
                            Layout.alignment: Qt.AlignVCenter; spacing: 2
                            Row { spacing: 4; Text { text: "󰖜"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 12 } Text { text: barWin.weatherSunrise; color: Theme.text; font.pixelSize: 10; font.weight: Font.DemiBold } }
                            Row { spacing: 4; Text { text: "󰖛"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 12 } Text { text: barWin.weatherSunset; color: Theme.muted; font.pixelSize: 10 } }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 6
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 22; radius: 8; color: Theme.surface
                            Row {
                                anchors.centerIn: parent; spacing: 4
                                Text { text: "Feels"; color: Theme.muted; font.pixelSize: 9 }
                                Text { text: barWin.weatherFeelsLike; color: Theme.text; font.pixelSize: 9; font.weight: Font.DemiBold }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 22; radius: 8; color: Theme.surface
                            Row {
                                anchors.centerIn: parent; spacing: 4
                                Text { text: "Hum"; color: Theme.muted; font.pixelSize: 9 }
                                Text { text: barWin.weatherHumidity; color: Theme.text; font.pixelSize: 9; font.weight: Font.DemiBold }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true; Layout.preferredHeight: 22; radius: 8; color: Theme.surface
                            Row {
                                anchors.centerIn: parent; spacing: 4
                                Text { text: "Wind"; color: Theme.muted; font.pixelSize: 9 }
                                Text { text: barWin.weatherWind; color: Theme.text; font.pixelSize: 9; font.weight: Font.DemiBold }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true; Layout.preferredHeight: 74; radius: 14; color: Theme.surface
                        ColumnLayout {
                            anchors.fill: parent; anchors.margins: 10; spacing: 3
                            Canvas {
                                id: sunArcCanvas
                                Layout.fillWidth: true; Layout.fillHeight: true
                                antialiasing: true; renderStrategy: Canvas.Cooperative
                                property real progress: barWin.weatherSunProgress
                                property color accentCol: Theme.accent
                                property color mutedCol: Theme.muted
                                onProgressChanged: requestPaint()
                                onAccentColChanged: requestPaint()
                                onPaint: {
                                    var ctx = getContext("2d"); ctx.reset()
                                    var w = width, h = height
                                    var midY = h * 0.50
                                    var amp = Math.max(10, midY - 7)
                                    var padX = 14
                                    var spanW = w - padX * 2
                                    var isDay = (progress >= 0 && progress <= 1)

                                    // Midline Horizon
                                    ctx.strokeStyle = "rgba(255,255,255,0.16)"
                                    ctx.lineWidth = 1
                                    ctx.beginPath(); ctx.moveTo(0, midY); ctx.lineTo(w, midY); ctx.stroke()

                                    // Tick marks for Sunrise/Sunset, Midday/Midnight
                                    var ticks = [0.0, 0.5, 1.0]
                                    ctx.strokeStyle = "rgba(255,255,255,0.24)"
                                    for (var k = 0; k < ticks.length; k++) {
                                        var tx = padX + spanW * ticks[k]
                                        ctx.beginPath(); ctx.moveTo(tx, midY - 3); ctx.lineTo(tx, midY + 3); ctx.stroke()
                                    }

                                    // Direction: +1 arches UP (day), -1 dips BELOW midline (night)
                                    var dir = isDay ? 1 : -1

                                    // Dashed opposite half (subtle context showing full day/night cycle)
                                    ctx.strokeStyle = "rgba(255,255,255,0.09)"
                                    ctx.lineWidth = 1.2
                                    ctx.setLineDash([3, 4])
                                    ctx.beginPath()
                                    for (var gi = 0; gi <= 60; gi++) {
                                        var gt = gi / 60.0
                                        var gx = padX + spanW * gt
                                        var gy = midY + dir * Math.sin(gt * Math.PI) * amp
                                        if (gi === 0) ctx.moveTo(gx, gy); else ctx.lineTo(gx, gy)
                                    }
                                    ctx.stroke()

                                    // Active half full dashed trajectory
                                    ctx.strokeStyle = "rgba(255,255,255,0.24)"
                                    ctx.lineWidth = 1.8
                                    ctx.setLineDash([4, 4])
                                    ctx.beginPath()
                                    for (var i = 0; i <= 60; i++) {
                                        var t = i / 60.0
                                        var x = padX + spanW * t
                                        var y = midY - dir * Math.sin(t * Math.PI) * amp
                                        if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y)
                                    }
                                    ctx.stroke()
                                    ctx.setLineDash([])

                                    // Compute current progress along active arc
                                    var curProg = 0.0
                                    if (isDay) {
                                        curProg = Math.max(0, Math.min(1, progress))
                                    } else {
                                        var now = new Date()
                                        var mins = now.getHours() * 60 + now.getMinutes()
                                        var setM = 17 * 60 + 30
                                        var riseM = 7 * 60 + 21
                                        var nightSpan = (1440 - setM) + riseM
                                        var elapsed = mins >= setM ? (mins - setM) : (1440 - setM + mins)
                                        curProg = Math.max(0, Math.min(1, elapsed / nightSpan))
                                    }

                                    // Highlighted elapsed arc
                                    ctx.strokeStyle = accentCol
                                    ctx.lineWidth = 2.2
                                    ctx.beginPath()
                                    var steps = Math.max(1, Math.round(curProg * 60))
                                    for (var j = 0; j <= steps; j++) {
                                        var tj = Math.min(curProg, j / 60.0)
                                        var xj = padX + spanW * tj
                                        var yj = midY - dir * Math.sin(tj * Math.PI) * amp
                                        if (j === 0) ctx.moveTo(xj, yj); else ctx.lineTo(xj, yj)
                                    }
                                    ctx.stroke()

                                    // Sun (above midline) or Moon (below midline) marker
                                    var px = padX + spanW * curProg
                                    var py = midY - dir * Math.sin(curProg * Math.PI) * amp
                                    ctx.fillStyle = "rgba(255,255,255,0.22)"
                                    ctx.beginPath(); ctx.arc(px, py, 8.5, 0, Math.PI * 2); ctx.fill()
                                    ctx.fillStyle = accentCol
                                    ctx.beginPath(); ctx.arc(px, py, 4.5, 0, Math.PI * 2); ctx.fill()
                                }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                Text { text: (barWin.weatherSunProgress >= 0 && barWin.weatherSunProgress <= 1) ? barWin.weatherSunrise : barWin.weatherSunset; color: Theme.muted; font.pixelSize: 9; font.weight: Font.Medium }
                                Item { Layout.fillWidth: true }
                                Text { text: (barWin.weatherSunProgress >= 0 && barWin.weatherSunProgress <= 1) ? "12:00 PM" : "Midnight"; color: Theme.muted; font.pixelSize: 9 }
                                Item { Layout.fillWidth: true }
                                Text { text: (barWin.weatherSunProgress >= 0 && barWin.weatherSunProgress <= 1) ? barWin.weatherSunset : barWin.weatherSunrise; color: Theme.muted; font.pixelSize: 9; font.weight: Font.Medium }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true; Layout.fillHeight: true; radius: 14; color: Theme.surface
                        ListView {
                            anchors.fill: parent; anchors.margins: 8
                            orientation: ListView.Horizontal; spacing: 10; clip: true
                            model: barWin.weatherHourly
                            delegate: Column {
                                width: 40; anchors.verticalCenter: parent.verticalCenter; spacing: 3
                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.hour; color: Theme.muted; font.pixelSize: 9 }
                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: barWin.weatherGlyph(modelData.code, !!modelData.isNight); color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 13 }
                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.temp; color: Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold }
                            }
                        }
                    }
                }
            }
        }
    }

    PanelWindow {
        id: leftCalWin
        visible: !barWin.isFullscreen
        anchors.left: true; anchors.top: true
        margins.top: 396
        implicitWidth: 356; implicitHeight: 478
        exclusiveZone: 0
        color: "transparent"
        WlrLayershell.namespace: "sane-left-cal"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: barWin.leftCalOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        mask: Region { item: leftCalHit }

        Timer { id: leftCalAutoHide; interval: 260; onTriggered: if (!barWin.workspaceIsEmpty && !leftCalHover.hovered) barWin.leftCalOpen = false }

        Item {
            id: leftCalHit
            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
            width: barWin.leftCalOpen ? (barWin.pillMode ? 344 : 340) : 20
            height: barWin.leftCalOpen ? (barWin.pillMode ? 444 : 476) : 96
            Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }
            Behavior on height { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }

            HoverHandler {
                id: leftCalHover
                onHoveredChanged: {
                    if (hovered) leftCalAutoHide.stop()
                    else if (!barWin.workspaceIsEmpty && barWin.leftCalOpen) leftCalAutoHide.restart()
                }
            }

            // Concave ears connecting leftCalCard to left bezel lining in Island mode
            Canvas {
                visible: !barWin.pillMode && barWin.leftCalOpen
                anchors.bottom: leftCalCard.top; anchors.bottomMargin: -1
                anchors.left: leftCalCard.left; anchors.leftMargin: 3
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(0, 19); ctx.lineTo(0, 0); ctx.lineTo(18, 19)
                    ctx.closePath(); ctx.fill()
                    ctx.globalCompositeOperation = "destination-out"
                    ctx.beginPath(); ctx.arc(18, 0, 18, 0, Math.PI * 2); ctx.fill()
                }
            }
            Canvas {
                visible: !barWin.pillMode && barWin.leftCalOpen
                anchors.top: leftCalCard.bottom; anchors.topMargin: -1
                anchors.left: leftCalCard.left; anchors.leftMargin: 3
                width: 18; height: 19; antialiasing: true; renderStrategy: Canvas.Cooperative
                property color bgCol: Theme.bg
                onBgColChanged: requestPaint()
                onPaint: {
                    var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                    ctx.beginPath(); ctx.moveTo(0, 0); ctx.lineTo(0, 19); ctx.lineTo(18, 0)
                    ctx.closePath(); ctx.fill()
                    ctx.globalCompositeOperation = "destination-out"
                    ctx.beginPath(); ctx.arc(18, 19, 18, 0, Math.PI * 2); ctx.fill()
                }
            }

            Rectangle {
                anchors.left: parent.left; anchors.leftMargin: barWin.pillMode ? 3 : 1
                anchors.verticalCenter: parent.verticalCenter
                width: calStripMa.containsMouse ? 6 : 4.5
                height: calStripMa.containsMouse ? 76 : 52
                radius: 2.5
                color: calStripMa.containsMouse ? Theme.bg : Theme.accent
                border.width: calStripMa.containsMouse ? 1 : 0
                border.color: Theme.accent
                visible: !barWin.leftCalOpen
                Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutBack } }
                Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutBack } }
                Behavior on color { ColorAnimation { duration: 140 } }
                MouseArea {
                    id: calStripMa
                    anchors.fill: parent; anchors.margins: -8
                    hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: barWin.leftCalOpen = true
                }
            }

            Rectangle {
                id: leftCalCard
                anchors.left: parent.left; anchors.leftMargin: barWin.pillMode ? 6 : 0
                anchors.verticalCenter: parent.verticalCenter
                width: barWin.leftCalOpen ? 334 : 0
                height: 438
                topLeftRadius: barWin.pillMode ? 22 : 0; bottomLeftRadius: barWin.pillMode ? 22 : 0
                topRightRadius: 22; bottomRightRadius: 22
                color: Theme.bg
                clip: true
                Behavior on width { NumberAnimation { duration: 240; easing.type: Easing.OutExpo } }
                MouseArea {
                    anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                    width: 18; z: 20; visible: barWin.leftCalOpen; cursorShape: Qt.PointingHandCursor
                    onClicked: barWin.leftCalOpen = false
                }

                ColumnLayout {
                    width: 334 - 32; height: 438 - 32
                    anchors.left: parent.left; anchors.leftMargin: 16; anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    opacity: barWin.leftCalOpen ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    RowLayout {
                        Layout.fillWidth: true
                        Text {
                            text: {
                                let d = new Date()
                                return Qt.formatDate(new Date(d.getFullYear(), d.getMonth() + barWin.sideCalOffset, 15), "MMMM yyyy")
                            }
                            color: Theme.text; font.pixelSize: 15; font.weight: Font.Bold
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { barWin.sideCalOffset = 0; barWin.selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd") } }
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            visible: barWin.sideCalOffset !== 0
                            Layout.preferredHeight: 20; Layout.preferredWidth: todayChipTxt.implicitWidth + 14; radius: 10
                            color: Theme.surface; border.width: 1; border.color: Theme.border
                            Text {
                                id: todayChipTxt; anchors.centerIn: parent
                                text: "Today"; color: Theme.accent; font.pixelSize: 9; font.weight: Font.DemiBold
                            }
                            MouseArea {
                                anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                onClicked: { barWin.sideCalOffset = 0; barWin.selectedDateKey = Qt.formatDate(new Date(), "yyyy-MM-dd") }
                            }
                        }
                        Rectangle {
                            Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11; color: Theme.surface
                            Text { anchors.centerIn: parent; text: "‹"; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.sideCalOffset -= 1 }
                        }
                        Rectangle {
                            Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11; color: Theme.surface
                            Text { anchors.centerIn: parent; text: "›"; color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.sideCalOffset += 1 }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: sideCalGrid.implicitHeight
                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            grabPermissions: PointerHandler.CanTakeOverFromItems | PointerHandler.CanTakeOverFromHandlersOfDifferentType
                            onWheel: event => {
                                if (barWin.weekScrollLocked) { event.accepted = true; return }
                                let dx = event.angleDelta.x
                                let dy = event.angleDelta.y
                                let delta = Math.abs(dx) >= Math.abs(dy) ? dx : dy
                                if (delta === 0) return
                                barWin.sideCalOffset += (delta > 0 ? -1 : 1)
                                barWin.weekScrollLocked = true
                                weekScrollCooldown.restart()
                                event.accepted = true
                            }
                        }
                        GridLayout {
                            id: sideCalGrid
                            width: parent.width
                        Layout.fillWidth: true; columns: 7; rowSpacing: 3; columnSpacing: 2
                        Repeater {
                            model: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
                            Text {
                                Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter
                                text: modelData; color: (index === 0 || index === 6) ? "#E07A85" : Theme.muted
                                font.pixelSize: 10; font.weight: Font.Medium
                            }
                        }
                        Repeater {
                            model: barWin.sideCalCells(barWin.sideCalOffset)
                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 30; radius: 15
                                color: modelData.isToday ? Theme.accent : (modelData.dateKey === barWin.selectedDateKey ? Theme.surface : "transparent")
                                Text {
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: barWin.tasksForDate(modelData.dateKey).length > 0 ? -2 : 0
                                    text: modelData.day
                                    color: modelData.isToday ? "#000000" : (modelData.inMonth ? Theme.text : Theme.muted)
                                    opacity: modelData.inMonth || modelData.isToday ? 1.0 : 0.4
                                    font.pixelSize: 11; font.weight: modelData.isToday ? Font.Bold : Font.Normal
                                }
                                Rectangle {
                                    visible: barWin.tasksForDate(modelData.dateKey).length > 0
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom; anchors.bottomMargin: 3
                                    width: 4; height: 4; radius: 2
                                    color: modelData.isToday ? "#000000" : Theme.accent
                                }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: barWin.selectedDateKey = modelData.dateKey
                                }
                            }
                        }
                        }
                    }

                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.surface }

                    RowLayout {
                        Layout.fillWidth: true; spacing: 6
                        Text { text: "Tasks · " + barWin.selectedDateKey; color: Theme.muted; font.pixelSize: 11; font.weight: Font.Medium }
                        Rectangle {
                            visible: barWin.tasksForDate(barWin.selectedDateKey).length > 0
                            Layout.preferredHeight: 16; Layout.preferredWidth: cntLbl.implicitWidth + 10; radius: 8
                            color: Theme.surface
                            Text {
                                id: cntLbl; anchors.centerIn: parent
                                text: barWin.tasksForDate(barWin.selectedDateKey).length
                                color: Theme.accent; font.pixelSize: 9; font.weight: Font.Bold
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            Layout.preferredWidth: 22; Layout.preferredHeight: 22; radius: 11
                            color: Theme.surface
                            Text { anchors.centerIn: parent; text: "+"; color: Theme.accent; font.pixelSize: 14; font.weight: Font.Bold }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.openQuickAdd("events") }
                        }
                    }

                    Item {
                        Layout.fillWidth: true; Layout.fillHeight: true
                        Text { anchors.centerIn: parent; visible: barWin.tasksForDate(barWin.selectedDateKey).length === 0; text: "No tasks for this day"; color: "#52525B"; font.pixelSize: 11 }
                        ListView {
                            anchors.fill: parent; clip: true; spacing: 5
                            model: barWin.tasksForDate(barWin.selectedDateKey)
                            delegate: Rectangle {
                                width: ListView.view.width; height: 34; radius: 10; color: Theme.surface
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 8
                                    Rectangle {
                                        Layout.preferredWidth: 16; Layout.preferredHeight: 16; radius: 8
                                        color: modelData.done ? Theme.accent : "transparent"
                                        border.width: modelData.done ? 0 : 1.5; border.color: "#52525B"
                                        Text { anchors.centerIn: parent; visible: !!modelData.done; text: "✓"; color: "#000000"; font.pixelSize: 10; font.weight: Font.Bold }
                                        MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.toggleScheduledTaskDone(barWin.selectedDateKey, index) }
                                    }
                                    Text { visible: modelData.time !== ""; text: modelData.time; color: Theme.accent; font.pixelSize: 10; font.weight: Font.Bold }
                                    Text { visible: !!modelData.recurring; text: "↻"; color: Theme.accent; font.pixelSize: 10 }
                                    Text { visible: (modelData.remindBefore || 0) > 0; text: "-" + modelData.remindBefore + "m"; color: Theme.muted; font.pixelSize: 9 }
                                    Text { Layout.fillWidth: true; text: modelData.text; color: modelData.done ? Theme.muted : Theme.text; font.strikeout: !!modelData.done; font.pixelSize: 11; elide: Text.ElideRight }
                                    Text { text: "✕"; color: "#52525B"; font.pixelSize: 10; MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.removeScheduledTask(barWin.selectedDateKey, index) } }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // 6. QUICK ADD DYNAMIC ISLAND WINDOW (GUI Date/Time Scrollers + Slide Tabs)
    // =========================================================================
    PanelWindow {
        id: quickAddWin
        visible: barWin.quickAddOpen || qaCard.height > 2
        anchors.top: true; anchors.bottom: true; anchors.left: true; anchors.right: true
        exclusiveZone: -1
        color: "transparent"
        WlrLayershell.namespace: "sane-quick-add"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: barWin.quickAddOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

        // Picker modal state inside the card: "" | "startTime" | "endTime" | "startDate" | "todoTime"
        property string activePicker: ""
        property int startHour: 19
        property int startMin: 30
        property int endHour: 20
        property int endMin: 30
        property int todoHour: 19
        property int todoMin: 30
        property string pickedDateKey: barWin.selectedDateKey
        property int pickerCalOffset: 0

        function pad2(n) { return (n < 10 ? "0" : "") + n }
        function fmtTime(h, m) { return pad2(h) + ":" + pad2(m) }

        function saveQuickAdd() {
            if (barWin.quickAddTab === "events") {
                let title = qaEventTitle.text.trim()
                if (title === "") return
                let tm = barWin.quickAddAllDay ? "" : fmtTime(startHour, startMin)
                barWin.addScheduledTask(pickedDateKey, title, tm, barWin.quickAddSound, barWin.quickAddRepeat !== "Once", barWin.quickAddRemindBefore)
                qaEventTitle.text = ""
                activePicker = ""
                barWin.quickAddOpen = false
            } else {
                let title = qaTodoTitle.text.trim()
                if (title === "") return
                let copy = barWin.todos.slice()
                copy.push({
                    text: title,
                    done: false,
                    flagged: barWin.quickAddTodoFlag,
                    dueTime: barWin.quickAddTodoHasTime ? fmtTime(todoHour, todoMin) : ""
                })
                barWin.todos = copy
                qaTodoTitle.text = ""
                barWin.quickAddTodoFlag = false
                activePicker = ""
                barWin.quickAddOpen = false
            }
        }

        function switchTab(tab) {
            if (barWin.quickAddTab === tab) return
            activePicker = ""
            barWin.quickAddTab = tab
            Qt.callLater(() => {
                if (tab === "events") qaEventTitle.forceActiveFocus()
                else qaTodoTitle.forceActiveFocus()
            })
        }

        onVisibleChanged: {
            if (visible && barWin.quickAddOpen) {
                let now = new Date()
                startHour = now.getHours()
                startMin = Math.floor(now.getMinutes() / 5) * 5
                let endD = new Date(now.getTime() + 3600000)
                endHour = endD.getHours()
                endMin = Math.floor(endD.getMinutes() / 5) * 5
                todoHour = startHour
                todoMin = startMin
                pickedDateKey = barWin.selectedDateKey
                pickerCalOffset = 0
                activePicker = ""
            }
        }

        // Subtle click-outside dimmer
        Rectangle {
            anchors.fill: parent
            color: "#55000000"
            opacity: barWin.quickAddOpen ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 180 } }
            MouseArea { anchors.fill: parent; onClicked: { quickAddWin.activePicker = ""; barWin.quickAddOpen = false } }
        }

        // Concave left/right ears connecting expanded card flush to the top bezel (Island mode)
        Canvas {
            visible: !barWin.pillMode && qaCard.height > 8
            anchors.top: parent.top; anchors.topMargin: 6
            anchors.right: qaCard.left; anchors.rightMargin: -1
            width: 22; height: 22; antialiasing: true; renderStrategy: Canvas.Cooperative
            property color bgCol: Theme.bg
            onBgColChanged: requestPaint()
            onPaint: {
                var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                ctx.fillRect(0, 0, 22, 22)
                ctx.globalCompositeOperation = "destination-out"
                ctx.beginPath(); ctx.arc(0, 22, 22, 0, Math.PI * 2); ctx.fill()
            }
        }
        Canvas {
            visible: !barWin.pillMode && qaCard.height > 8
            anchors.top: parent.top; anchors.topMargin: 6
            anchors.left: qaCard.right; anchors.leftMargin: -1
            width: 22; height: 22; antialiasing: true; renderStrategy: Canvas.Cooperative
            property color bgCol: Theme.bg
            onBgColChanged: requestPaint()
            onPaint: {
                var ctx = getContext("2d"); ctx.reset(); ctx.fillStyle = Theme.bg.toString()
                ctx.fillRect(0, 0, 22, 22)
                ctx.globalCompositeOperation = "destination-out"
                ctx.beginPath(); ctx.arc(22, 22, 22, 0, Math.PI * 2); ctx.fill()
            }
        }

        // Card expanding seamlessly FROM the top island / pill
        Rectangle {
            id: qaCard
            anchors.top: parent.top
            anchors.topMargin: barWin.pillMode ? 6 : 6
            anchors.horizontalCenter: parent.horizontalCenter
            readonly property int targetH: {
                if (!barWin.quickAddOpen) return 0
                if (quickAddWin.activePicker !== "") return 384
                return barWin.quickAddTab === "events" ? 404 : 238
            }
            width: barWin.quickAddOpen ? 444 : 240
            height: targetH
            topLeftRadius: barWin.pillMode ? 24 : 0
            topRightRadius: barWin.pillMode ? 24 : 0
            bottomLeftRadius: 28
            bottomRightRadius: 28
            color: Theme.bg
            border.width: barWin.pillMode && barWin.quickAddOpen ? 1 : 0
            border.color: Theme.border
            opacity: barWin.quickAddOpen ? 1 : 0
            clip: true

            Behavior on width  { NumberAnimation { duration: 260; easing.type: Easing.OutExpo } }
            Behavior on height { NumberAnimation { duration: 300; easing.type: Easing.OutBack; easing.overshoot: 0.65 } }
            Behavior on opacity { NumberAnimation { duration: 150 } }

            // Swallow clicks inside card + keyboard arrow tab switching
            MouseArea { anchors.fill: parent }
            Keys.onLeftPressed: quickAddWin.switchTab("events")
            Keys.onRightPressed: quickAddWin.switchTab("todos")
            Keys.onEscapePressed: {
                if (quickAddWin.activePicker !== "") quickAddWin.activePicker = ""
                else barWin.quickAddOpen = false
            }

            Keys.onTabPressed: event => {
                quickAddWin.switchTab(barWin.quickAddTab === "events" ? "todos" : "events")
                event.accepted = true
            }
            ColumnLayout {
                anchors.top: parent.top
                anchors.topMargin: barWin.pillMode ? 18 : 26
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 18
                anchors.rightMargin: 18
                spacing: 10

                // Minimal header shown ONLY inside Date/Time picker sub-views
                RowLayout {
                    visible: quickAddWin.activePicker !== ""
                    Layout.fillWidth: true
                    Text {
                        text: "‹ Back"
                        color: Theme.muted; font.pixelSize: 12; font.weight: Font.Medium
                        MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "" }
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: quickAddWin.activePicker === "startDate" ? "Select Date" : "Select Time"
                        color: Theme.text; font.pixelSize: 13; font.weight: Font.Bold
                    }
                    Item { Layout.fillWidth: true }
                    Text {
                        text: "Set"
                        color: Theme.accent; font.pixelSize: 12; font.weight: Font.Bold
                        MouseArea { anchors.fill: parent; anchors.margins: -5; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "" }
                    }
                }

                // Segmented switcher with smooth sliding pill
                Rectangle {
                    visible: quickAddWin.activePicker === ""
                    Layout.fillWidth: true; Layout.preferredHeight: 36; radius: 18; color: Theme.surface
                    Rectangle {
                        id: segPill
                        y: 3; height: parent.height - 6
                        width: (parent.width - 6) / 2
                        x: barWin.quickAddTab === "events" ? 3 : (3 + width)
                        radius: 15; color: Theme.accent
                        Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                    }
                    RowLayout {
                        anchors.fill: parent; anchors.margins: 3; spacing: 0
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            Text {
                                anchors.centerIn: parent; text: "Events"
                                color: barWin.quickAddTab === "events" ? Theme.bg : Theme.muted
                                font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.switchTab("events") }
                        }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            Text {
                                anchors.centerIn: parent; text: "To-dos"
                                color: barWin.quickAddTab === "todos" ? Theme.bg : Theme.muted
                                font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.switchTab("todos") }
                        }
                    }
                }

                // ===== SLIDING CONTENT TRACK (Events <-> To-dos) =====
                Item {
                    visible: quickAddWin.activePicker === ""
                    Layout.fillWidth: true
                    Layout.preferredHeight: barWin.quickAddTab === "events" ? 314 : 148
                    clip: true
                    Behavior on Layout.preferredHeight { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

                    Row {
                        id: slideTrack
                        x: barWin.quickAddTab === "events" ? 0 : -parent.width
                        height: parent.height
                        Behavior on x { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

                        // --- SLIDE 0: EVENTS ---
                        ColumnLayout {
                            width: slideTrack.parent.width
                            spacing: 10

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 50; radius: 14; color: Theme.surface
                                TextInput {
                                    id: qaEventTitle
                                    anchors.fill: parent; anchors.margins: 14
                                    color: Theme.text; font.pixelSize: 14; font.weight: Font.Medium
                                    wrapMode: TextInput.Wrap
                                    Text { text: "Title"; color: Theme.muted; opacity: 0.6; font.pixelSize: 14; visible: parent.text.length === 0 }
                                    Keys.onEscapePressed: barWin.quickAddOpen = false
                                    Keys.onTabPressed: event => { quickAddWin.switchTab("todos"); event.accepted = true }
                                    Keys.onRightPressed: event => { if (event.modifiers & Qt.AltModifier) quickAddWin.switchTab("todos"); else event.accepted = false }
                                    Keys.onReturnPressed: event => { quickAddWin.saveQuickAdd(); event.accepted = true }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: barWin.quickAddAllDay ? 72 : 96; radius: 14; color: Theme.surface
                                ColumnLayout {
                                    anchors.fill: parent; anchors.margins: 14; spacing: 8
                                    RowLayout {
                                        Layout.fillWidth: true
                                        Text { text: "All day"; color: Theme.text; font.pixelSize: 13; font.weight: Font.Medium }
                                        Item { Layout.fillWidth: true }
                                        Rectangle {
                                            Layout.preferredWidth: 40; Layout.preferredHeight: 22; radius: 11
                                            color: barWin.quickAddAllDay ? Theme.accent : Theme.bg
                                            border.width: 1; border.color: barWin.quickAddAllDay ? Theme.accent : Theme.border
                                            Rectangle {
                                                width: 16; height: 16; radius: 8; anchors.verticalCenter: parent.verticalCenter
                                                x: barWin.quickAddAllDay ? 21 : 3
                                                color: barWin.quickAddAllDay ? Theme.bg : Theme.muted
                                                Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                            }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.quickAddAllDay = !barWin.quickAddAllDay }
                                        }
                                    }
                                    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border; opacity: 0.4 }
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 14
                                        // Start GUI trigger
                                        ColumnLayout {
                                            Layout.fillWidth: true; spacing: 2
                                            Text { text: "Start"; color: Theme.muted; font.pixelSize: 10 }
                                            Text {
                                                visible: !barWin.quickAddAllDay
                                                text: quickAddWin.fmtTime(quickAddWin.startHour, quickAddWin.startMin)
                                                color: Theme.text; font.pixelSize: 16; font.weight: Font.Bold
                                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "startTime" }
                                            }
                                            Text {
                                                text: quickAddWin.pickedDateKey
                                                color: Theme.accent; font.pixelSize: 11; font.weight: Font.DemiBold
                                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "startDate" }
                                            }
                                        }
                                        Rectangle { Layout.preferredWidth: 1; Layout.fillHeight: true; color: Theme.border; opacity: 0.4 }
                                        // End GUI trigger
                                        ColumnLayout {
                                            Layout.fillWidth: true; spacing: 2
                                            Text { text: "End"; color: Theme.muted; font.pixelSize: 10 }
                                            Text {
                                                visible: !barWin.quickAddAllDay
                                                text: quickAddWin.fmtTime(quickAddWin.endHour, quickAddWin.endMin)
                                                color: Theme.text; font.pixelSize: 16; font.weight: Font.Bold
                                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "endTime" }
                                            }
                                            Text {
                                                text: quickAddWin.pickedDateKey
                                                color: Theme.muted; font.pixelSize: 11
                                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "startDate" }
                                            }
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 36; radius: 12; color: Theme.surface
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
                                    Text { text: "Repeat"; color: Theme.text; font.pixelSize: 12; font.weight: Font.Medium }
                                    Item { Layout.fillWidth: true }
                                    Text { text: barWin.quickAddRepeat + "  ›"; color: Theme.accent; font.pixelSize: 12; font.weight: Font.DemiBold }
                                }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: barWin.quickAddRepeat = barWin.quickAddRepeat === "Once" ? "Daily" : (barWin.quickAddRepeat === "Daily" ? "Weekly" : "Once")
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 36; radius: 12; color: Theme.surface
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
                                    Text { text: "Reminder"; color: Theme.text; font.pixelSize: 12; font.weight: Font.Medium }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        text: barWin.quickAddRemindBefore === 0 ? "On time  ›" : (barWin.quickAddRemindBefore + "m before  ›")
                                        color: Theme.accent; font.pixelSize: 12; font.weight: Font.DemiBold
                                    }
                                }
                                MouseArea {
                                    anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                    onClicked: barWin.quickAddRemindBefore = barWin.quickAddRemindBefore === 0 ? 5 : (barWin.quickAddRemindBefore === 5 ? 10 : (barWin.quickAddRemindBefore === 10 ? 15 : 0))
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 36; radius: 12; color: Theme.surface
                                RowLayout {
                                    anchors.fill: parent; anchors.leftMargin: 14; anchors.rightMargin: 14
                                    Text { text: "Sound alert"; color: Theme.text; font.pixelSize: 12; font.weight: Font.Medium }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        Layout.preferredWidth: 38; Layout.preferredHeight: 20; radius: 10
                                        color: barWin.quickAddSound ? Theme.accent : Theme.bg
                                        border.width: 1; border.color: barWin.quickAddSound ? Theme.accent : Theme.border
                                        Rectangle {
                                            width: 14; height: 14; radius: 7; anchors.verticalCenter: parent.verticalCenter
                                            x: barWin.quickAddSound ? 21 : 3
                                            color: barWin.quickAddSound ? Theme.bg : Theme.muted
                                            Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                        }
                                    }
                                }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.quickAddSound = !barWin.quickAddSound }
                            }
                        }

                        // --- SLIDE 1: TO-DOS ---
                        ColumnLayout {
                            width: slideTrack.parent.width
                            spacing: 12

                            Rectangle {
                                Layout.fillWidth: true; Layout.preferredHeight: 138; radius: 16; color: Theme.surface
                                ColumnLayout {
                                    anchors.fill: parent; anchors.margins: 16; spacing: 10
                                    TextInput {
                                        id: qaTodoTitle
                                        Layout.fillWidth: true; Layout.fillHeight: true
                                        color: Theme.text; font.pixelSize: 16; font.weight: Font.Medium
                                        wrapMode: TextInput.Wrap
                                        Text { text: "New to-do"; color: Theme.muted; opacity: 0.6; font.pixelSize: 16; visible: parent.text.length === 0 }
                                        Keys.onEscapePressed: barWin.quickAddOpen = false
                                        Keys.onTabPressed: event => { quickAddWin.switchTab("events"); event.accepted = true }
                                        Keys.onLeftPressed: event => { if (event.modifiers & Qt.AltModifier) quickAddWin.switchTab("events"); else event.accepted = false }
                                        Keys.onReturnPressed: event => {
                                            if (!(event.modifiers & Qt.ShiftModifier)) { quickAddWin.saveQuickAdd(); event.accepted = true }
                                        }
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true; spacing: 10
                                        Rectangle {
                                            visible: barWin.quickAddTodoHasTime
                                            Layout.preferredHeight: 28; Layout.preferredWidth: todoTimeRow.implicitWidth + 16; radius: 14; color: Theme.bg
                                            RowLayout {
                                                id: todoTimeRow; anchors.centerIn: parent; spacing: 6
                                                Text { text: "󰃭"; color: Theme.accent; font.family: Theme.monoFont; font.pixelSize: 12 }
                                                Text {
                                                    text: quickAddWin.fmtTime(quickAddWin.todoHour, quickAddWin.todoMin)
                                                    color: Theme.text; font.pixelSize: 11; font.weight: Font.DemiBold
                                                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.activePicker = "todoTime" }
                                                }
                                                Text {
                                                    text: "×"; color: Theme.muted; font.pixelSize: 13
                                                    MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.quickAddTodoHasTime = false }
                                                }
                                            }
                                        }
                                        Rectangle {
                                            visible: !barWin.quickAddTodoHasTime
                                            Layout.preferredHeight: 28; Layout.preferredWidth: 28; radius: 14; color: Theme.bg
                                            Text { anchors.centerIn: parent; text: "󰃭"; color: Theme.muted; font.family: Theme.monoFont; font.pixelSize: 12 }
                                            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: barWin.quickAddTodoHasTime = true }
                                        }
                                        Text {
                                            text: "⚑"; color: barWin.quickAddTodoFlag ? Theme.accent : Theme.muted; font.pixelSize: 15
                                            MouseArea { anchors.fill: parent; anchors.margins: -4; cursorShape: Qt.PointingHandCursor; onClicked: barWin.quickAddTodoFlag = !barWin.quickAddTodoFlag }
                                        }
                                        Rectangle { width: 14; height: 14; radius: 7; color: Theme.accent; border.width: 2; border.color: Theme.bg }
                                        Item { Layout.fillWidth: true }
                                        Text { text: "← / → tabs"; color: Theme.muted; opacity: 0.45; font.pixelSize: 10 }
                                    }
                                }
                            }
                        }
                    }
                }

                // ===== GUI TIME SCROLLER PICKER (Web-style wheel columns) =====
                Rectangle {
                    visible: quickAddWin.activePicker === "startTime" || quickAddWin.activePicker === "endTime" || quickAddWin.activePicker === "todoTime"
                    Layout.fillWidth: true; Layout.preferredHeight: 286; radius: 16; color: Theme.surface
                    ColumnLayout {
                        anchors.fill: parent; anchors.margins: 18; spacing: 14
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: {
                                if (quickAddWin.activePicker === "startTime") return quickAddWin.fmtTime(quickAddWin.startHour, quickAddWin.startMin)
                                if (quickAddWin.activePicker === "endTime")   return quickAddWin.fmtTime(quickAddWin.endHour, quickAddWin.endMin)
                                return quickAddWin.fmtTime(quickAddWin.todoHour, quickAddWin.todoMin)
                            }
                            color: Theme.accent; font.pixelSize: 28; font.weight: Font.Bold
                        }
                        RowLayout {
                            Layout.fillWidth: true; Layout.fillHeight: true; spacing: 18
                            // Hour scroller
                            Rectangle {
                                Layout.fillWidth: true; Layout.fillHeight: true; radius: 14; color: Theme.bg; clip: true
                                ListView {
                                    anchors.fill: parent; anchors.margins: 6; spacing: 4; clip: true
                                    model: 24
                                    delegate: Rectangle {
                                        width: ListView.view.width; height: 34; radius: 10
                                        readonly property int curH: quickAddWin.activePicker === "startTime" ? quickAddWin.startHour : (quickAddWin.activePicker === "endTime" ? quickAddWin.endHour : quickAddWin.todoHour)
                                        color: index === curH ? Theme.accent : "transparent"
                                        Text {
                                            anchors.centerIn: parent; text: quickAddWin.pad2(index)
                                            color: index === curH ? Theme.bg : Theme.text
                                            font.pixelSize: 14; font.weight: index === curH ? Font.Bold : Font.Normal
                                        }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (quickAddWin.activePicker === "startTime") quickAddWin.startHour = index
                                                else if (quickAddWin.activePicker === "endTime") quickAddWin.endHour = index
                                                else quickAddWin.todoHour = index
                                            }
                                        }
                                    }
                                }
                            }
                            Text { text: ":"; color: Theme.muted; font.pixelSize: 24; font.weight: Font.Bold }
                            // Minute scroller (5-min steps)
                            Rectangle {
                                Layout.fillWidth: true; Layout.fillHeight: true; radius: 14; color: Theme.bg; clip: true
                                ListView {
                                    anchors.fill: parent; anchors.margins: 6; spacing: 4; clip: true
                                    model: 12
                                    delegate: Rectangle {
                                        width: ListView.view.width; height: 34; radius: 10
                                        readonly property int mVal: index * 5
                                        readonly property int curM: quickAddWin.activePicker === "startTime" ? quickAddWin.startMin : (quickAddWin.activePicker === "endTime" ? quickAddWin.endMin : quickAddWin.todoMin)
                                        color: mVal === curM ? Theme.accent : "transparent"
                                        Text {
                                            anchors.centerIn: parent; text: quickAddWin.pad2(mVal)
                                            color: mVal === curM ? Theme.bg : Theme.text
                                            font.pixelSize: 14; font.weight: mVal === curM ? Font.Bold : Font.Normal
                                        }
                                        MouseArea {
                                            anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                if (quickAddWin.activePicker === "startTime") quickAddWin.startMin = mVal
                                                else if (quickAddWin.activePicker === "endTime") quickAddWin.endMin = mVal
                                                else quickAddWin.todoMin = mVal
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ===== GUI DATE PICKER (Compact Calendar Grid) =====
                Rectangle {
                    visible: quickAddWin.activePicker === "startDate"
                    Layout.fillWidth: true; Layout.preferredHeight: 286; radius: 16; color: Theme.surface
                    ColumnLayout {
                        anchors.fill: parent; anchors.margins: 16; spacing: 10
                        RowLayout {
                            Layout.fillWidth: true
                            Text {
                                text: {
                                    let d = new Date()
                                    return Qt.formatDate(new Date(d.getFullYear(), d.getMonth() + quickAddWin.pickerCalOffset, 15), "MMMM yyyy")
                                }
                                color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold
                            }
                            Item { Layout.fillWidth: true }
                            Rectangle {
                                Layout.preferredWidth: 26; Layout.preferredHeight: 26; radius: 13; color: Theme.bg
                                Text { anchors.centerIn: parent; text: "‹"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.pickerCalOffset -= 1 }
                            }
                            Rectangle {
                                Layout.preferredWidth: 26; Layout.preferredHeight: 26; radius: 13; color: Theme.bg
                                Text { anchors.centerIn: parent; text: "›"; color: Theme.text; font.pixelSize: 14; font.weight: Font.Bold }
                                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: quickAddWin.pickerCalOffset += 1 }
                            }
                        }
                        GridLayout {
                            Layout.fillWidth: true; columns: 7; rowSpacing: 4; columnSpacing: 4
                            Repeater {
                                model: ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
                                Text { Layout.fillWidth: true; horizontalAlignment: Text.AlignHCenter; text: modelData; color: Theme.muted; font.pixelSize: 10; font.weight: Font.DemiBold }
                            }
                            Repeater {
                                model: barWin.sideCalCells(quickAddWin.pickerCalOffset)
                                Rectangle {
                                    Layout.fillWidth: true; Layout.preferredHeight: 32; radius: 16
                                    color: modelData.dateKey === quickAddWin.pickedDateKey ? Theme.accent : (modelData.isToday ? Theme.bg : "transparent")
                                    border.width: modelData.isToday && modelData.dateKey !== quickAddWin.pickedDateKey ? 1 : 0
                                    border.color: Theme.accent
                                    Text {
                                        anchors.centerIn: parent; text: modelData.day
                                        color: modelData.dateKey === quickAddWin.pickedDateKey ? Theme.bg : (modelData.inMonth ? Theme.text : Theme.muted)
                                        opacity: modelData.inMonth ? 1.0 : 0.38
                                        font.pixelSize: 11; font.weight: modelData.dateKey === quickAddWin.pickedDateKey ? Font.Bold : Font.Normal
                                    }
                                    MouseArea {
                                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                                        onClicked: { quickAddWin.pickedDateKey = modelData.dateKey; quickAddWin.activePicker = "" }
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
    // 0. NATIVE QUICKSHELL WALLPAPER LAYER (replaces swaybg)
    // =========================================================================
    PanelWindow {
        id: wallpaperWin
        anchors.top: true; anchors.bottom: true; anchors.left: true; anchors.right: true
        exclusiveZone: -1
        color: Theme.bg
        WlrLayershell.namespace: "sane-wallpaper"
        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Image {
            id: wallpaperImg
            anchors.fill: parent
            source: Theme.wallpaper ? (Theme.wallpaper.indexOf("file://") === 0 ? Theme.wallpaper : ("file://" + Theme.wallpaper)) : ""
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 280; easing.type: Easing.OutCubic } }
        }
    }
}
