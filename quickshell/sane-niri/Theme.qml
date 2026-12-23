pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    // Dynamic themed base background (replaces hardcoded #000000 on bezels, islands, drawers & side widgets)
    property color bg: "#0E0B0C"
    property color surface: "#191315"
    property color border: "#33FFFFFF"
    property color accent: "#E62E2D"
    property color text: "#F4F4F5"
    property color muted: "#8A7A7E"
    property string category: "Reddish"
    property string fontFamily: "Nunito"
    property string monoFont: "FiraCode Nerd Font"
    property string iconFont: "Material Symbols Rounded"
    property string wallpaper: "/home/xal/Downloads/wallpapers/girl_with_sword.png"

    FileView {
        id: themeFile
        path: Qt.resolvedUrl("active-theme.json")
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (data.bg)        root.bg        = data.bg;
                if (data.surface)   root.surface   = data.surface;
                if (data.border)    root.border    = data.border;
                if (data.accent)    root.accent    = data.accent;
                if (data.text)      root.text      = data.text;
                if (data.muted)     root.muted     = data.muted;
                if (data.category)  root.category  = data.category;
                if (data.wallpaper) root.wallpaper = data.wallpaper;
            } catch (e) {
                console.warn("Theme parse error:", e);
            }
        }
    }
}
