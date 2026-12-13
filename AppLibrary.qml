import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "AppSearch.js" as AppSearch

// The app list behind the dock's app grid (AppGrid.qml). Omarchy hands its
// AppLibrary only to first-party plugins and "menu" plugins, so the dock
// keeps a small one of its own with the same behaviour: every desktop
// entry Omarchy's launcher shows (minus default/omarchy/launcher.hides and
// entries hidden for this desktop), searched and ordered by Omarchy's own
// AppSearch.js, launched and removed with Omarchy's commands. Icons come
// from the dock's icon index, so the grid and the dock draw the same art.
Item {
  id: root

  // The plugin root (Dock.qml), for its icon resolution.
  required property var dock

  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"

  property var configuredHiddenEntryIds: ({})
  property var desktopHiddenEntryIds: ({})
  property var versions: ({})
  property var pendingVersions: ({})
  property bool desktopEntryRescanQueued: false

  signal appsChanged()
  signal removalNeedsTerminal()

  function entryName(entry) { return AppSearch.entryName(entry) }
  function entrySubtext(entry) { return AppSearch.entrySubtext(entry) }

  function isHiddenEntry(entry) {
    var id = String((entry && entry.id) || "")
    return root.configuredHiddenEntryIds[id] === true || root.desktopHiddenEntryIds[id] === true
  }

  function sortedEntries(query) {
    var values = DesktopEntries.applications.values || []
    return AppSearch.sortedEntries(values, query, function(entry) { return root.isHiddenEntry(entry) })
  }

  function iconSource(icon) {
    var candidates = Array.isArray(icon) ? icon : [icon]
    for (var i = 0; i < candidates.length; i++) {
      var name = String(candidates[i] || "")
      if (name) return root.dock.itemIcon({ icon: name }, null)
    }
    return root.dock.itemIcon({ icon: "application-x-executable" }, null)
  }

  // The dock keeps its own icon index up to date.
  function refreshIcons() {}

  function refreshVersions() {
    if (!versionScan.running) versionScan.running = true
  }

  function version(entry) {
    return String(root.versions[String((entry && entry.id) || "")] || "")
  }

  function launch(desktopId, name) {
    var id = String(desktopId || "")
    if (!id) return
    // A terminal app goes through Omarchy's TUI launcher, as from the menu.
    var command = root.terminalCommand(DesktopEntries.byId(id))
    if (command.length > 0) {
      Util.execArgv(["omarchy-launch-tui"].concat(command))
      return
    }
    Util.execArgv(["uwsm-app", "--", "gtk-launch", "--", id + ".desktop"])
  }

  function terminalCommand(entry) {
    if (!entry || !entry.runInTerminal) return []
    return (entry.command || []).filter(function(word) { return !/^%[a-zA-Z]$/.test(String(word)) })
  }

  function remove(desktopId, name) {
    var id = String(desktopId || "")
    if (!id) return
    removal.createObject(root, {
      command: ["bash", "-lc", 'exec "$@"', "bash", root.omarchyPath + "/bin/omarchy-remove-launcher-entry", id, String(name || id)],
      running: true
    })
  }

  Component {
    id: removal
    Process {
      stdout: SplitParser {
        onRead: function(line) { if (line === "terminal") root.removalNeedsTerminal() }
      }
      onExited: destroy()
    }
  }

  function normalizeDesktopId(id) {
    var value = String(id || "").trim()
    if (value.slice(-8) === ".desktop") value = value.slice(0, -8)
    return value
  }

  function loadConfiguredHides(rawText) {
    var next = ({})
    var lines = String(rawText || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var id = root.normalizeDesktopId(lines[i])
      if (id.length > 0) next[id] = true
    }
    root.configuredHiddenEntryIds = next
    root.appsChanged()
  }

  function loadDesktopEntryScan(rawText) {
    var hidden = ({})
    var lines = String(rawText || "").split(/\n/)
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      var id = root.normalizeDesktopId(fields[fields.length - 1])
      if (id.length > 0 && fields[0] === "hidden") hidden[id] = true
    }
    root.desktopHiddenEntryIds = hidden
    root.appsChanged()
  }

  function refreshDesktopEntries() {
    if (desktopEntryScan.running) root.desktopEntryRescanQueued = true
    else desktopEntryScan.running = true
  }

  FileView {
    path: root.omarchyPath + "/default/omarchy/launcher.hides"
    watchChanges: true
    printErrors: false
    onLoaded: root.loadConfiguredHides(text())
    onFileChanged: reload()
    onLoadFailed: root.loadConfiguredHides("")
  }

  // Omarchy's own scan for entries hidden on this desktop (OnlyShowIn,
  // NotShowIn, Hidden), so the grid lists what the launcher lists.
  Process {
    id: desktopEntryScan
    property string collected: ""
    command: ["bash", "-c", 'exec "$1" "$2"', "bash",
      root.omarchyPath + "/shell/services/desktop-entries.sh",
      [Quickshell.env("XDG_CURRENT_DESKTOP"), Quickshell.env("XDG_SESSION_DESKTOP"), Quickshell.env("DESKTOP_SESSION")]
        .filter(function(v) { return String(v || "").length > 0 }).join(":")]
    stdout: SplitParser { onRead: function(line) { desktopEntryScan.collected += line + "\n" } }
    onStarted: collected = ""
    onExited: {
      root.loadDesktopEntryScan(collected)
      if (root.desktopEntryRescanQueued) {
        root.desktopEntryRescanQueued = false
        running = true
      }
    }
  }

  Process {
    id: versionScan
    command: [root.omarchyPath + "/bin/omarchy-launch-versions"]
    stdout: SplitParser {
      onRead: function(line) {
        var tab = line.indexOf("\t")
        if (tab > 0) root.pendingVersions[line.slice(0, tab)] = line.slice(tab + 1)
      }
    }
    onStarted: root.pendingVersions = ({})
    onExited: root.versions = root.pendingVersions
  }

  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() {
      root.refreshDesktopEntries()
      root.appsChanged()
    }
  }

  Component.onCompleted: desktopEntryScan.running = true
}
