pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root
    property var workspaces: []
    property string focusedAppId: ""

    function refreshWorkspaces() {
        wsQuery.running = true;
    }

    function refreshFocusedWindow() {
        winQuery.running = true;
    }

    function focusWorkspace(idx) {
        Quickshell.execDetached(["niri", "msg", "action", "focus-workspace", String(idx)]);
    }

    Process {
        id: wsQuery
        command: ["niri", "msg", "--json", "workspaces"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const list = JSON.parse(text);
                    list.sort((a, b) => a.idx - b.idx);
                    root.workspaces = list;
                } catch (e) {}
            }
        }
    }

    Process {
        id: winQuery
        command: ["niri", "msg", "--json", "focused-window"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const win = JSON.parse(text);
                    root.focusedAppId = win?.app_id ?? "";
                } catch (e) {
                    root.focusedAppId = "";
                }
            }
        }
    }

    Process {
        id: eventStream
        command: ["niri", "msg", "--json", "event-stream"]
        running: true
        stdout: SplitParser {
            onRead: line => {
                if (line.includes("WorkspacesChanged") || line.includes("WorkspaceActivated")) {
                    root.refreshWorkspaces();
                }
                if (line.includes("WindowFocusChanged") || line.includes("WindowsChanged")) {
                    root.refreshFocusedWindow();
                }
            }
        }
    }
}
