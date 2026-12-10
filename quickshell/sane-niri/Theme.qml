pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property color surface: "#E6111113"
    property color border: "#33FFFFFF"
    property color accent: "#E62E2D"
    property color text: "#F4F4F5"
    property color muted: "#71717A"
    property string fontFamily: "Nunito"
    property string monoFont: "FiraCode Nerd Font"
    property string iconFont: "Material Symbols Rounded"
    property string wallpaper: "/home/xal/Downloads/wallpapers/wallhaven-0we3m7_1920x1200.png"
    FileView {
        id: themeFile
        path: Qt.resolvedUrl("active-theme.json")
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (data.surface) root.surface = data.surface;
                if (data.border)  root.border  = data.border;
                if (data.accent)  root.accent  = data.accent;
                if (data.text)    root.text    = data.text;
                if (data.muted)   root.muted   = data.muted;
                if (data.wallpaper) wallpaper = data.wallpaper;
            } catch (e) {
                console.warn("Theme parse error:", e);
            }
        }
    }
}
