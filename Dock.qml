import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Auto-hiding launcher dock. The window parks just past its screen edge
// (bottom by default; `edge` picks top/left/right, `align` places it along
// that edge) and slides back in when the pointer enters a thin hotspot
// there on whichever monitor it is on.
//
// Parking rather than unmapping mirrors the bar: keeping the layer surface
// and its scene graph alive makes a reveal a margin change instead of a
// surface rebuild.
//
// Every color, radius, font, and spacing value comes from the shell's
// Color/Style singletons, so the dock re-themes with `omarchy theme set`
// with no restart and no generated stylesheet.
//
// Configuration is this plugin's own entry in ~/.config/omarchy/shell.json,
// which the shell re-reads on save, so edits apply live:
//
//   { "id": "thecalamityjoe87.hangar", "iconSize": 40, "items": [ ... ] }
//
// Item forms:
//   { "desktop": "chromium" }                     launch a desktop entry
//   { "exec": "omarchy launch terminal",          run any command via bash -lc
//     "icon": "utilities-terminal",
//     "label": "Terminal" }
//   { "exec": "pkill -9 xfreerdp",                a Nerd Font glyph instead
//     "glyph": "󰅖", "label": "Kill RDP" }         of an icon file
//   { "spacer": true }                            divider rule
//
// Any item may carry `"when": "<command>"`, and then holds a slot only while
// that command exits 0 — so a kill switch can be absent until there is
// something to kill.
//
// `exec` wins when an item carries both. `icon` accepts an icon-theme name
// or an absolute path, and overrides the desktop entry's own icon; `glyph`
// in turn wins over `icon`, for entries with no icon on disk to point at —
// or, paired with `desktop`, to launch an app while drawing a Nerd Font
// glyph in the shell's text color instead of its full-color icon.
//
// Look: `tiles` (bool) draws a container behind each slot. `tileStyle` is
// "button" (default — painted with the theme's [controls] tokens, with a
// hover state) or "flat" (a wash of the text color at `tileOpacity`).
// `glyphColor` is "text" (default), "themed" (the main color
// and shadow of the theme's icon set) or "accent". Corner radii follow the
// shell (`Style.cornerRadius`) unless `cornerRadius` / `tileRadius` are set.
Item {
  id: root

  // Injected by the shell's panel loader.
  property var shell: null
  property var manifest: null

  readonly property string pluginId: manifest && manifest.id ? String(manifest.id) : "thecalamityjoe87.hangar"

  // Where this plugin lives on disk. Omarchy <= 4.0.2 stamped __sourceDir
  // into the manifest; 4.0.3 hands third-party plugins a public copy with
  // it stripped, so fall back to resolving against this file's own URL.
  readonly property string pluginDir: {
    if (manifest && manifest.__sourceDir) return String(manifest.__sourceDir)
    var url = String(Qt.resolvedUrl("."))
    if (url.indexOf("file://") === 0) url = url.substring(7)
    return url.replace(/\/+$/, "")
  }

  // The bundled configurator is the one writer for shell.json. A plain
  // `omarchy plugin add` install has no ~/.local/bin link, so it can't be
  // found via PATH — run the copy that ships next to this file instead.
  readonly property string configCmd: pluginDir !== ""
    ? Util.shellQuote(pluginDir + "/bin/omarchy-hangar-config")
    : "omarchy-hangar-config"

  // ~/.config/omarchy/shell.json, watched directly. Omarchy 4.0.3 stopped
  // exposing shell.shellConfig to third-party plugins (they now get a
  // capability-scoped shell object), so the file itself is the fallback
  // source of this plugin's settings. The shell rewrites it on every
  // settings save, so a watch keeps edits live either way.
  property var fileConfig: ({})
  FileView {
    id: userShellConfig
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        root.fileConfig = Util.isPlainObject(parsed) ? parsed : ({})
      } catch (e) {
        console.warn("thecalamityjoe87.hangar: shell.json parse failed:", e)
      }
    }
  }

  // This plugin's entry in shell.json plugins[]. Reading shell.shellConfig
  // (where the host still offers it) re-evaluates on every save; otherwise
  // the watched file does.
  readonly property var config: {
    var source = shell && shell.shellConfig && Array.isArray(shell.shellConfig.plugins)
      ? shell.shellConfig : root.fileConfig
    var list = source && Array.isArray(source.plugins) ? source.plugins : []
    for (var i = 0; i < list.length; i++) {
      var entry = list[i]
      if (Util.isPlainObject(entry) && String(entry.id || "") === root.pluginId) return entry
    }
    return ({})
  }

  function num(key, fallback) {
    var n = Number(root.config[key])
    return isFinite(n) && n > 0 ? n : fallback
  }

  function flag(key, fallback) {
    var v = root.config[key]
    return typeof v === "boolean" ? v : fallback
  }

  // Like num(), but zero is a legitimate value — icons packed edge to edge
  // is a real choice, so spacing and padding accept it.
  function num0(key, fallback) {
    var n = Number(root.config[key])
    return isFinite(n) && n >= 0 ? n : fallback
  }

  // A 0–1 fraction, but anything above 1 is read as a percentage. "90" is a
  // far more natural thing to type into an opacity prompt than "0.9", and
  // there is no ambiguity: no opacity above 1 is meaningful.
  function fraction(key, fallback) {
    var n = Number(root.config[key])
    if (!isFinite(n) || n < 0) return fallback
    if (n > 1) n = n / 100
    return Math.min(1, n)
  }

  // ------------------------------------------------------------- geometry

  // items[] from the config, with a stable identity. The shell rewrites
  // shell.json for every setting anywhere in the shell, and each rewrite
  // parses into brand-new objects; adopting those would rebuild every dock
  // cell (dropping hover, magnify, and any open popup) for a change that
  // wasn't ours. Only a real change to the list replaces it.
  readonly property var configItems: Array.isArray(config.items) ? config.items : []
  property var items: []
  property string itemsKey: ""
  onConfigItemsChanged: syncItems()
  Component.onCompleted: { syncItems(); adoptDisplay() }

  function syncItems() {
    var key = JSON.stringify(configItems)
    if (key === itemsKey) return
    itemsKey = key
    items = configItems
  }

  // ------------------------------------------------------------- position
  //
  // `edge` is the screen edge the dock lives on; `align` places it along
  // that edge — start/center/end read left/center/right on a horizontal
  // edge and top/middle/bottom on a vertical one. Everything below is
  // written in terms of a *main* axis (along the edge: the flow of icons)
  // and a *cross* axis (out from the edge: card thickness, label band,
  // reveal slide), so a vertical dock is the same layout rotated rather
  // than a second one.
  readonly property string edge: {
    var e = String(config.edge || "").toLowerCase()
    return (e === "top" || e === "left" || e === "right") ? e : "bottom"
  }
  readonly property string align: {
    var a = String(config.align || "").toLowerCase()
    if (a === "left" || a === "top") return "start"
    if (a === "right" || a === "bottom") return "end"
    return (a === "start" || a === "end") ? a : "center"
  }
  readonly property bool vertical: edge === "left" || edge === "right"
  // On left/top the screen edge is at the window's origin, so the edge-gap
  // strip comes *before* the card in window coordinates.
  readonly property bool edgeFirst: edge === "left" || edge === "top"

  // -------------------------------------------------------------- running
  //
  // The v2 half of the dock: which items have live windows, and which live
  // windows belong to no item. See RunningModel.qml for the matching rules.

  readonly property bool showRunning: flag("showRunning", true)
  readonly property string runningIndicator:
    (config.runningIndicator === "line" || config.runningIndicator === "none")
      ? String(config.runningIndicator) : "dot"
  // `indicatorAtEdge`: the running marker sits on the card's screen-side
  // edge instead of just under the icon. The distance from a slot out to
  // that edge is the card padding plus its border on that side.
  readonly property bool indicatorAtEdge: flag("indicatorAtEdge", false)
  readonly property int indicatorEdgeOffset: !indicatorAtEdge ? 0 : Math.round(pad
    + (edge === "top" ? Border.top(dockBorder) : edge === "left" ? Border.left(dockBorder)
      : edge === "right" ? Border.right(dockBorder) : Border.bottom(dockBorder)))

  // Icon tinting defaults. Pinned icons stay full-color unless asked —
  // they're curated. Running-section icons tint by default, because an
  // arbitrary app landing in the dock shouldn't get to break the theme.
  // A per-item `tint` overrides either.
  readonly property bool tintIcons: flag("tintIcons", false)
  readonly property bool tintRunning: flag("tintRunning", true)

  RunningModel {
    id: running
    dock: root
    pinnedItems: root.items
  }

  ContextMenu {
    id: contextMenu
    dock: root
  }

  // Hovering a running icon focuses nothing by default — the stack opens
  // and a click picks the window. hoverActivate:true focuses on row-hover
  // instead, the full macOS behavior, off because hover-focus steals
  // focus from wherever you were typing.
  readonly property bool hoverActivate: flag("hoverActivate", false)
  // Hover dwell (ms) before the stack opens over a running icon; 0 opens it
  // the moment the pointer lands.
  readonly property int stackDelay: Math.round(num0("stackDelay", 300))

  // ------------------------------------------------------------ app grid
  // Omarchy's own app grid (AppGrid.qml, from its built-in dock) over this
  // plugin's AppLibrary.qml. It calls back into the dock for the API below.
  AppLibrary {
    id: appLibrary
    dock: root
  }

  AppGrid {
    id: appGrid
    appLibrary: appLibrary
    dock: root
  }

  function openAppGrid() { appGrid.open() }

  // The pinned item for a desktop id, or -1.
  function pinnedIndexOf(desktopId) {
    var id = appLibrary.normalizeDesktopId(desktopId).toLowerCase()
    if (!id) return -1
    for (var i = 0; i < items.length; i++) {
      var it = items[i]
      if (!Util.isPlainObject(it) || !it.desktop) continue
      if (appLibrary.normalizeDesktopId(it.desktop).toLowerCase() === id) return i
    }
    return -1
  }

  function isPinned(desktopId) { return pinnedIndexOf(desktopId) >= 0 }

  function setPinned(desktopId, pinned) {
    var id = appLibrary.normalizeDesktopId(desktopId)
    if (!id) return
    if (pinned) {
      if (!isPinned(id)) Util.execDetached(configCmd + " pin " + Util.shellQuote(id))
    } else {
      var idx = pinnedIndexOf(id)
      if (idx >= 0) Util.execDetached(configCmd + " unpin " + idx)
    }
  }

  function launchEntry(entry) {
    if (!entry) return
    noteLaunch({ desktop: String(entry.id) }, entry)
    if (root.flag("hideOnLaunch", true)) root.close()
    appLibrary.launch(entry.id, appLibrary.entryName(entry))
  }

  // An app dragged out of the grid: the dock comes up while it is carried.
  // At the dock's edge of the screen a gap opens among the pinned icons and
  // follows the pointer, and letting go pins the app there. One that is
  // pinned already opens none.
  property bool externalDrag: false
  property string externalId: ""
  property var externalEntry: null
  property int pinGap: -1            // display index, -1 closed
  property int pinnedAlready: -1     // the app's own cell, while over the dock
  property bool pinPending: false    // dropped; the config is being written
  readonly property bool pinArmed: pinGap >= 0 && !pinPending

  function moveExternalDrag(screen, x, y, entry) {
    if (!externalDrag) {
      closePinGap()
      externalDrag = true
      externalEntry = entry || null
      externalId = entry ? String(entry.id || "") : ""
      held = true
      root.open()
    }
    if (pinPending) return
    var win = onDockEdge(screen, x, y) ? dockWindowOn(screen) : null
    if (!win || !externalId) {
      pinGap = -1
      pinnedAlready = -1
      return
    }
    zoomScreen = win.screenName
    var have = pinnedIndexOf(externalId)
    if (have >= 0) {
      pinnedAlready = displayItems.indexOf(items[have])
      return
    }
    // Opening the gap moves the row, so it is open before the row is
    // measured: the same pointer then always gives the same place.
    if (pinGap < 0) pinGap = leadFixed
    var start = win.toScreen(win.rowBase, win.rowBase)
    pinGap = pinPlaceAt(vertical ? y - start.y : x - start.x)
  }

  // The place among the pinned icons whose gap is nearest `m`, along the
  // resting row.
  function pinPlaceAt(m) {
    var best = leadFixed
    var near = Infinity
    for (var i = leadFixed; i <= leadFixed + shownItems.length; i++) {
      var d = Math.abs(flowStart(i) + slot / 2 - m)
      if (d < near) { near = d; best = i }
    }
    return best
  }

  function onDockEdge(screen, x, y) {
    var h = screen ? screen.height : 0
    var w = screen ? screen.width : 0
    var reach = cardCross + edgeGap + Style.space(24)
    return edge === "top" ? y <= reach
      : edge === "left" ? x <= reach
      : edge === "right" ? x >= w - reach
      : y >= h - reach
  }

  function dockWindowOn(screen) {
    var name = String(screen ? screen.name : "")
    var all = dockWindows.instances
    for (var i = 0; i < all.length; i++) if (all[i].screenName === name) return all[i]
    return null
  }

  function closePinGap() {
    pinGap = -1
    pinnedAlready = -1
    pinPending = false
    pinPendingTimeout.stop()
  }
  Timer { id: pinPendingTimeout; interval: 3000; onTriggered: root.closePinGap() }

  function endExternalDrag() {
    if (!externalDrag) return
    externalDrag = false
    if (!pinPending) closePinGap()
    held = false
    if (!wantOpen) hideTimer.restart()
  }

  function dropExternalDrag(screen, x, y, entry) {
    moveExternalDrag(screen, x, y, entry)
    if (pinArmed) {
      // The items[] place of the icon the gap is in front of, else the end.
      var at = items.indexOf(displayItems[pinGap])
      Util.execDetached(configCmd + " pin " + Util.shellQuote(appLibrary.normalizeDesktopId(externalId))
        + (at >= 0 ? " " + at : ""))
      // Hold the slot, filled, until the icon itself takes it.
      pinPending = true
      pinPendingTimeout.restart()
    }
    endExternalDrag()
  }

  WindowStack {
    id: windowStack
    dock: root
  }

  // The two popups are mutually exclusive: the menu wins (a right-click is
  // deliberate, a dwell is not), and each one's open state is the truth —
  // nothing here mirrors it.
  readonly property bool menuOpen: contextMenu.open
  readonly property int menuIndex: menuOpen && contextMenu.anchorCell ? contextMenu.anchorCell.index : -1
  readonly property bool stackOpen: windowStack.open
  readonly property bool settingsOpen: settingsLoader.item ? settingsLoader.item.opened : false
  // Anything that holds the dock revealed while it's up. Settings counts:
  // its card sits above the bar precisely so live edits show on it.
  readonly property bool folderOpen: folderStack.open
  readonly property bool popupOpen: menuOpen || stackOpen || settingsOpen || folderOpen

  function openStack(cell) {
    if (menuOpen || dragging) return
    windowStack.openFor(cell)
  }

  function closeStack() { windowStack.close() }

  // Right-click on the icon whose menu is already up toggles it, like the
  // bar's tray menu; on any other icon the menu moves there.
  function openMenu(cell) {
    if (!cell || cell.isRule) return
    if (menuOpen && cell.index === menuIndex) {
      contextMenu.close()
      return
    }
    windowStack.close()
    folderStack.close()
    contextMenu.openFor(cell)
  }

  function closeMenu() { contextMenu.close() }

  // Click-and-hold sweep (see ContextMenu.sweepAt): the cell that opened
  // the menu by holding forwards the still-pressed pointer, in its window's
  // coordinates. Returns whether the pointer has crossed the card's inward
  // face — past it the hold is a menu gesture, not a drag, and the cell
  // retires its DragHandler for the rest of the press.
  function menuSweep(cell, window, wx, wy) {
    if (menuOpen && !dragging && cell.index === menuIndex)
      contextMenu.sweepAt(window, wx, wy)
    var across = vertical ? wx : wy
    return edgeFirst ? across > cardInnerFace : across < cardInnerFace
  }

  function menuSweepRelease(cell) {
    if (menuOpen && cell.index === menuIndex) contextMenu.sweepRelease()
  }

  // Icon hover while a popup is up, taskbar-style: the stack follows the
  // pointer — a running icon switches it there, a launch-only icon folds it
  // — and moving onto another icon dismisses the menu, so the pointer never
  // has to leave the dock to get out of a menu it opened by mistake.
  function onIconHovered(cell) {
    if (dragging || !cell || cell.isRule) return
    if (menuOpen) {
      if (cell.index !== menuIndex) closeMenu()
      return
    }
    if (!stackOpen) return
    if (cell.previewable) openStack(cell)
    else closeStack()
  }

  // A popup holds the dock open the same way IPC show() does. Releasing
  // one popup must not drop that hold while the other is still up, and a
  // pointer re-entering the card must not either (onWantOpenChanged would
  // otherwise clear held and the next leave hides the dock).
  function holdForPopup() {
    held = true
    hideTimer.stop()
  }

  function releasePopup() {
    if (popupOpen) return
    held = false
    if (!wantOpen) hideTimer.restart()
  }

  function stackReleased() { releasePopup() }

  // Same references in the same order. windowsFor() builds a fresh array
  // per call, so anything that snapshots a window list compares by this
  // before adopting a new one — otherwise every unrelated model tick would
  // rebuild the popup's delegates from scratch.
  function sameWindows(a, b) {
    a = a || []; b = b || []
    if (a.length !== b.length) return false
    for (var i = 0; i < a.length; i++) if (a[i] !== b[i]) return false
    return true
  }

  // Live DockItem instances, for IPC-driven actions (a keybinding or a
  // test opening the menu without a pointer). Mutated in place — nothing
  // binds to it.
  property var cells: []
  // Cells ever created; in `state`, to check that a change to the list
  // makes only the cells it gained.
  property int cellCreated: 0
  function registerCell(cell) { cells.push(cell); cellCreated++ }
  function unregisterCell(cell) {
    var i = cells.indexOf(cell)
    if (i >= 0) cells.splice(i, 1)
    // A popup anchored to a cell that just went away (the dock rebuilt
    // under it) would keep a dangling anchor and a stale item; fold it.
    if (contextMenu.anchorCell === cell) contextMenu.close()
    if (windowStack.anchorCell === cell) windowStack.close()
    if (folderStack.anchorCell === cell) folderStack.close()
  }

  function cellAt(index) {
    var match = null
    for (var i = 0; i < cells.length; i++) {
      if (cells[i].index !== index) continue
      match = cells[i]
      // Prefer the copy on the dock's current target screen.
      var w = cells[i].QsWindow.window
      if (w && String(w.screen ? w.screen.name : "") === root.targetScreen) return cells[i]
    }
    return match
  }

  // Called by the menu when it closes: hand the reveal state back to the
  // pointer. If it already left, start the normal hide countdown.
  function menuReleased() { releasePopup() }

  // Pin/unpin route through the configurator CLI — the one validated
  // shell.json writer — and the config hot-reload brings the change back.
  function requestPin(item) {
    if (!Util.isPlainObject(item) || !item.appId) return
    Util.execDetached(configCmd + " pin " + Util.shellQuote(String(item.appId)))
  }

  function requestUnpin(item) {
    var idx = items.indexOf(item)
    if (idx < 0) return
    Util.execDetached(configCmd + " unpin " + idx)
  }

  function windowsFor(item) { return running.windowsFor(item) }

  // What the dock actually renders: the pinned items, then — while anything
  // unpinned is running — a divider and the running section. The divider is
  // derived exactly like the section is; neither is ever saved.
  readonly property var displayFresh: {
    var out = showAppGrid ? [appGridItem] : []
    if (showOverview) out.push(overviewItem)
    out = out.concat(shownItems)
    if (showRunning) {
      var ex = running.extras
      if (ex.length > 0) {
        out.push({ __divider: true })
        out = out.concat(ex)
      }
    }
    // Folder stacks, minimized windows and the Trash share the far end,
    // after one divider — macOS's document side of the dock.
    var tail = showStacks ? stackDockItems.slice() : []
    if (!minimizeToIcon) tail = tail.concat(minimizedItems)
    if (showTrash) tail.push(trashItem)
    if (tail.length > 0) {
      if (out.length > 0) out.push({ __divider: true })
      out = out.concat(tail)
    }
    return out
  }

  // The Repeater's model. A JS-array model is rebuilt wholesale whenever the
  // array is replaced, so a new array is only adopted when the rendered
  // content actually differs. Pinned items compare by identity (items[] is
  // already stable, see syncItems); the divider and running-section items
  // are rebuilt on every window event, so they compare by what they show.
  property var displayItems: []
  onDisplayFreshChanged: adoptDisplay()

  function displayKey(it) {
    if (!Util.isPlainObject(it)) return null
    if (it.__divider === true) return "|"
    if (it.__fixed === "window") return "w\u0001" + it.address
    if (it.__fixed) return "f\u0001" + it.__fixed + "\u0001" + it.icon + "\u0001" + (it.exec || "")
      + "\u0001" + (it.path || "") + "\u0001" + (it.label || "") + "\u0001" + (it.display || "")
    if (it.__running !== true) return null
    return "r\u0001" + it.appId + "\u0001" + (it.label || "") + "\u0001" + (it.glyph || "")
      + "\u0001" + (it.__entry ? String(it.__entry.id || "") : "")
  }

  function adoptDisplay() {
    var fresh = displayFresh
    var old = displayItems
    var same = fresh.length === old.length
    var out = new Array(fresh.length)
    for (var i = 0; i < fresh.length; i++) {
      var f = fresh[i]
      var o = i < old.length ? old[i] : undefined
      var k = displayKey(f)
      if (f === o || (k !== null && o !== undefined && displayKey(o) === k)) {
        out[i] = o
      } else {
        out[i] = f
        same = false
      }
    }
    if (same) return

    // One key per cell, numbered where several share one (dividers, twin
    // spacers), so the same thing keeps the same cell across rebuilds.
    var keys = new Array(out.length)
    var map = {}
    var count = {}
    for (var j = 0; j < out.length; j++) {
      var base = cellKey(out[j])
      count[base] = (count[base] || 0) + 1
      keys[j] = base + "#" + count[base]
      map[keys[j]] = { i: j, item: out[j] }
    }

    // Indices are about to change under any drag in progress.
    if (dragging) cancelDrag()

    var animate = old.length > 0 && cellModel.count > 0
    // Cells that start leaving now: their gap waits for them to go.
    var departing = false
    for (var d = 0; d < cellModel.count; d++) {
      var dk = cellModel.get(d).key
      if (map[dk] === undefined && cellMap[dk] !== undefined) { departing = true; break }
    }
    morphPause = animate && departing ? leaveDuration : 0
    morphHold = true
    layoutChanging()

    cellMap = map
    displayItems = out
    displayRev++
    finishRemoval()
    if (stackPending) closeStackGap()
    if (pinPending) closePinGap()

    var present = {}
    for (var r = 0; r < cellModel.count; r++) present[cellModel.get(r).key] = true
    morphEntering = animate
    for (var n = 0; n < keys.length; n++) {
      if (!present[keys[n]]) cellModel.append({ key: keys[n] })
    }
    morphEntering = false

    if (animate) {
      layoutSettle()
      layoutChanged()
      morphT = 1
      morphAnim.restart()
    } else {
      for (var g = cellModel.count - 1; g >= 0; g--) {
        if (map[cellModel.get(g).key] === undefined) cellModel.remove(g)
      }
    }
    morphHold = false
  }
  // How many times the item list has changed; in `state`, for checking
  // that unrelated config or window churn leaves it alone.
  property int displayRev: 0

  // ------------------------------------------------------------ cells
  //
  // The cells outlive the item list. The Repeater's model holds one key per
  // cell; a change to the list adds the cells it gained and lets go of the
  // ones it lost, and every other cell stays as it is: its icon, its
  // thumbnail, its state. A cell finds its slot and its item through
  // `cellMap`, one object, so the two can never disagree.
  ListModel { id: cellModel }
  property var cellMap: ({})

  // What a cell stands for, whatever its place: an app (pinned or running,
  // so pinning one keeps its cell), a minimized window, a stack, a fixed
  // button, a rule; anything else by its whole content.
  function cellKey(it) {
    if (!Util.isPlainObject(it)) return "x\u0001" + String(it)
    if (it.__divider === true) return "|"
    if (it.__fixed === "window") return "w\u0001" + it.address
    if (it.__fixed === "stack") return "s\u0001" + (it.path || "")
    if (it.__fixed) return "f\u0001" + it.__fixed
    if (it.spacer !== true && !it.exec) {
      var id = ""
      if (it.__running === true) {
        id = it.__entry ? String(it.__entry.id || "").replace(/\.desktop$/, "") : ""
        if (!id) return "r\u0001" + it.appId
      } else if (it.desktop) {
        id = String(it.desktop).replace(/\.desktop$/, "")
      }
      if (id) return "a\u0001" + id
    }
    try { return "p\u0001" + JSON.stringify(it) } catch (e) { return "p\u0001" + String(it) }
  }

  // A cell that has faded out: let go of it, unless its item came back.
  function dropCell(key) {
    if (cellMap[key] !== undefined) return
    for (var r = 0; r < cellModel.count; r++) {
      if (cellModel.get(r).key === key) { cellModel.remove(r); return }
    }
  }

  // A cell on its way out takes nothing with it: popups anchored to it fold.
  function cellLeaving(cell) {
    if (contextMenu.anchorCell === cell) contextMenu.close()
    if (windowStack.anchorCell === cell) windowStack.close()
    if (folderStack.anchorCell === cell) folderStack.close()
  }

  // ----------------------------------------------------------- the morph
  //
  // When the list changes, everything eases from where it was on screen to
  // its new place on one shared timeline: each kept cell by the distance it
  // moved, the card's two ends by theirs, while new cells fade in and gone
  // ones fade out where they stood. Offsets are measured on screen, so it
  // holds however the row moved: a centered dock re-centering, the zoom
  // reshaping under the pointer, a morph still under way.
  //
  //   layoutChanging: before the change; cells and cards note where they are
  //   layoutSettle:   after it; windows keep the zoom on the same spot
  //   layoutChanged:  then; each works out how far it has to come back from
  signal layoutChanging()
  signal layoutSettle()
  signal layoutChanged()
  // True while a change is applied: slides (Behavior on x/y) stay off, so
  // nothing animates toward a half-applied layout.
  property bool morphHold: false
  // Cells created during an animated change fade in; at startup they don't.
  property bool morphEntering: false
  // The order is macOS's: a gone icon shrinks away where it stood
  // (leaveDuration) while its gap holds; then the gaps move (morphDuration);
  // a new icon grows into its gap once that is mostly open (enterDelay).
  readonly property int morphDuration: 240
  readonly property int leaveDuration: 150
  readonly property int enterDuration: 220
  // How long the layout holds still first: only when something is leaving.
  property int morphPause: 0
  readonly property int enterDelay: morphPause + Math.round(morphDuration * 0.55)
  // 1 at the change, eased to 0: offsets are scaled by it.
  property real morphT: 0
  readonly property bool morphing: morphHold || morphT > 0
  SequentialAnimation {
    id: morphAnim
    PauseAnimation { duration: root.morphPause }
    NumberAnimation {
      target: root
      property: "morphT"
      from: 1
      to: 0
      duration: root.morphDuration
      easing.type: Easing.OutCubic
    }
    onFinished: root.sweepPopups()
  }
  // Popups were placed against the old layout; put them back on their icon.
  function sweepPopups() {
    if (contextMenu.visible && contextMenu.anchorCell) contextMenu.anchor.updateAnchor()
    if (windowStack.visible && windowStack.anchorCell) windowStack.anchor.updateAnchor()
    if (folderStack.visible && folderStack.anchorCell) folderStack.anchor.updateAnchor()
  }

  // ----------------------------------------------------------------- drag
  //
  // Cells are positioned by cellPos rather than a Row/Column, so the layout
  // can open a live gap at the insertion point while something is dragged —
  // the other cells slide aside (Behavior on x/y in DockItem), macOS-style.
  // The card's length never changes mid-drag: the dragged cell keeps its
  // slot in the total, it just leaves the flow.
  //
  // Crossing the divider is the pin gesture: a running app dropped in the
  // pinned zone pins at the drop position; a pinned item dropped past the
  // divider unpins. Both persist through the configurator CLI and come
  // back via the config reload. The derived divider itself is not
  // draggable; spacers are items and move like anything else.
  //
  // All drag coordinates are main-axis: x on a horizontal dock, y on a
  // vertical one.

  property int dragIndex: -1
  property real dragPointer: 0
  property real dragGrabD: 0
  readonly property bool dragging: dragIndex >= 0

  // Main-axis coordinate of a scene point, in the cell's parent's space.
  function mainCoord(cell, sceneX, sceneY) {
    var p = cell.parent.mapFromItem(null, sceneX, sceneY)
    return vertical ? p.y : p.x
  }

  function beginDrag(cell, sceneX, sceneY) {
    // A click-and-hold opens the menu at 0.5s; if the hold then turns into
    // a drag, the menu was a misread — fold it and let the drag through
    // (macOS does the same). The menu's focus grab covers the dock, so the
    // pointer motion that got us here was never in doubt.
    contextMenu.close()
    windowStack.close()
    folderStack.close()
    finishRemoval()
    held = true   // the pointer may leave the dock mid-drag
    var r = mainCoord(cell, sceneX, sceneY)
    dragGrabD = r - (vertical ? cell.y : cell.x)
    dragPointer = r
    dragIndex = cell.index
    hoveredLabel = ""
    hoveredScreen = ""

    if (!canDragOff(displayItems[cell.index])) return
    var c = cell.mapToItem(null, cell.width / 2, cell.height / 2)
    dragOffsetX = sceneX - c.x
    dragOffsetY = sceneY - c.y
    dragGhost.ready(cell.hostWindow.modelData, slot)
    cell.artItem.grabToImage(function (result) {
      root.dragShot = result   // the URL is only good while this is held
      dragGhost.source = result.url
    }, Qt.size(slot * 3, slot * 3))
  }

  function updateDrag(cell, sceneX, sceneY) {
    dragPointer = mainCoord(cell, sceneX, sceneY)
    if (dragGhost.mode !== "ready" && dragGhost.mode !== "carry") return

    var across = vertical ? sceneX : sceneY
    var away = edgeFirst ? across - cardInnerFace : cardInnerFace - across
    var to = cell.hostWindow.toScreen(sceneX - dragOffsetX, sceneY - dragOffsetY)
    dragGhost.moveTo(to.x, to.y)
    if (!dragOff && away > slot * 0.6) {
      var from = restingCenter(cell)
      dragOff = true
      dragGhost.carryFrom(from.x, from.y)
      dragArm.restart()
    } else if (dragOff && away < slot * 0.2) {
      // Back over the dock: an ordinary drag again.
      dragOff = false
      dragArm.stop()
      dragGhost.armed = false
      dragGhost.mode = "ready"
    }
  }

  // ------------------------------------------------------ drag to remove
  //
  // `dragToRemove` (default on): pulling a pinned item or a folder stack off
  // the dock and letting go removes it, as on macOS — after a short wait, so
  // a careless reorder doesn't. Let go sooner and it flies back. A running
  // app keeps its icon, in the running section. The icon under the pointer
  // and its end are DragGhost.qml.
  readonly property bool dragToRemove: flag("dragToRemove", true)
  property bool dragOff: false
  property real dragOffsetX: 0
  property real dragOffsetY: 0
  property var dragShot: null
  property var testGrab: null   // IPC drag: where it took hold
  // The cell the ghost stands in for, drawn empty: while it's off the dock,
  // flying back, or removed but not yet gone from the config.
  property int awayIndex: -1
  readonly property int hiddenIndex: dragOff ? dragIndex : awayIndex

  function canDragOff(item) {
    return dragToRemove && Util.isPlainObject(item)
      && (item.__fixed === "stack" || items.indexOf(item) >= 0)
  }

  // Where a cell sits when nothing is dragged or zoomed, on the screen.
  function restingCenter(cell) {
    var x = 0
    for (var i = 0; i < cell.index; i++) x += cellSize(displayItems[i]) + gap
    var along = cell.hostWindow.rowBase + x + cellSize(displayItems[cell.index]) / 2
    var across = cardCrossPos + cardCross / 2
    return vertical ? cell.hostWindow.toScreen(across, along) : cell.hostWindow.toScreen(along, across)
  }

  Timer { id: dragArm; interval: 300; onTriggered: if (root.dragOff) dragGhost.armed = true }

  // The config has caught up (or never will): draw every cell again.
  function finishRemoval() {
    awayIndex = -1
    removalTimeout.stop()
  }
  Timer { id: removalTimeout; interval: 4000; onTriggered: root.awayIndex = -1 }

  // A drag ended off the dock.
  function dropOff(index) {
    var item = displayItems[index]
    var cell = cellAt(index)
    awayIndex = index
    removalTimeout.restart()
    if (dragGhost.armed) {
      dragGhost.shatter()
      if (item.__fixed === "stack") removeStack(item.__stack)
      else requestUnpin(item)
    } else if (cell) {
      var home = restingCenter(cell)
      dragGhost.flyBack(home.x, home.y)
    } else {
      dragGhost.stop()
      finishRemoval()
    }
  }

  DragGhost {
    id: dragGhost
    dock: root
    onLanded: root.finishRemoval()
  }

  // Insertion slot among the un-dragged cells, from the dragged cell's
  // center against the base-flow centers (base coords, not the shifted
  // ones — comparing against positions this value itself moves would
  // oscillate).
  readonly property int dropIndex: {
    if (!dragging) return -1
    // Off the dock its place is held for it; a stack has only the one place.
    if (dragOff || displayItems[dragIndex].__fixed) return dragIndex
    var draggedCenter = dragPointer - dragGrabD + cellSize(displayItems[dragIndex]) / 2
    var x = 0
    var flow = 0
    var result = 0
    for (var i = 0; i < displayItems.length; i++) {
      if (i === dragIndex) continue
      var w = cellSize(displayItems[i])
      if (draggedCenter > x + w / 2) result = flow + 1
      x += w + gap
      flow++
    }
    // Nothing goes in front of the app grid.
    return Math.max(result, leadFixed)
  }

  // Main-axis offset for every cell: cumulative flow positions, with a
  // dragged-cell-sized gap held open at dropIndex. The dragged cell's slot
  // reads 0 — its position is bound to the pointer instead.
  readonly property var cellPos: {
    var xs = new Array(displayItems.length)
    var x = 0
    var flow = 0
    var dw = dragging ? cellSize(displayItems[dragIndex]) + gap : 0
    for (var i = 0; i < displayItems.length; i++) {
      if (i === dragIndex) { xs[i] = 0; continue }
      if (i === gapIndex) x += slot + gap
      xs[i] = x + (dragging && flow >= dropIndex ? dw : 0)
      x += cellSize(displayItems[i]) + gap
      flow++
    }
    return xs
  }

  function endDrag() {
    if (!dragging) return
    var s = dragIndex
    var t = dropIndex
    var off = dragOff
    dragArm.stop()
    if (off) dropOff(s)   // before the state it reads is cleared
    else dragGhost.stop()
    dragOff = false
    dragIndex = -1
    releasePopup()
    if (off) return

    var item = displayItems[s]
    if (!Util.isPlainObject(item) || item.__fixed) return

    // Zone boundary: how many un-dragged cells are pinned items (plus the
    // app grid in front of them). An insertion at exactly that slot is
    // "end of the pinned section"; anything past it is the running zone.
    var pinnedFlow = leadFixed
    for (var i = 0; i < displayItems.length; i++) {
      if (i === s) continue
      if (items.indexOf(displayItems[i]) >= 0) pinnedFlow++
    }

    // The items[] index the insertion slot corresponds to: the pinned cell
    // occupying flow slot t, or the end of items[] when t lands on the
    // divider or beyond.
    var insertAt = items.length
    var flow = 0
    for (var j = 0; j < displayItems.length; j++) {
      if (j === s) continue
      if (flow === t) {
        var idx = items.indexOf(displayItems[j])
        if (idx >= 0) insertAt = idx
        break
      }
      flow++
    }

    var from = items.indexOf(item)
    if (from >= 0) {
      if (t > pinnedFlow) {
        // Dropped past the divider: unpin.
        Util.execDetached(configCmd + " unpin " + from)
      } else {
        var to = insertAt > from ? insertAt - 1 : insertAt
        if (to !== from)
          Util.execDetached(configCmd + " move " + from + " " + to)
      }
    } else if (item.__running === true && t <= pinnedFlow) {
      // A running app dropped in the pinned zone pins at that position.
      Util.execDetached(configCmd + " pin "
        + Util.shellQuote(String(item.appId)) + " " + insertAt)
    }
  }

  function cancelDrag() {
    if (!dragging) return
    dragArm.stop()
    dragGhost.stop()
    dragOff = false
    dragIndex = -1
    releasePopup()
  }

  // ------------------------------------------------------ conditional items
  //
  // An item may carry a `when` command; it occupies a slot only while that
  // command exits 0. A kill switch is clutter for the 99% of the time there
  // is nothing to kill, but exactly what you want for the other 1%.
  //
  // Every condition is evaluated in a single batched subprocess, one line of
  // output per condition, rather than one process each.

  // Indices of items carrying a condition, in item order.
  readonly property var conditionIndices: {
    var out = []
    for (var i = 0; i < items.length; i++) {
      var it = items[i]
      if (Util.isPlainObject(it) && typeof it.when === "string" && it.when.trim() !== "") out.push(i)
    }
    return out
  }

  // index -> bool. Absent means "not yet evaluated", which shows the item:
  // a slow probe should not make the dock flicker on every reveal.
  property var conditionResults: ({})

  function conditionMet(index) {
    var v = conditionResults[index]
    return v === undefined ? true : v === true
  }

  readonly property var shownItems: {
    if (conditionIndices.length === 0) return items
    var out = []
    for (var i = 0; i < items.length; i++) if (conditionMet(i)) out.push(items[i])
    return out
  }

  readonly property bool active: displayItems.length > 0

  function evaluateConditions() {
    if (conditionIndices.length === 0) return
    // One run at a time. A request that lands mid-run is queued rather
    // than dropped, and the results are mapped back through the indices
    // the run was started with — the item list may have moved since.
    if (conditionProc.running) {
      conditionProc.again = true
      return
    }
    var lines = []
    for (var i = 0; i < conditionIndices.length; i++) {
      var cmd = String(items[conditionIndices[i]].when)
      // Each condition is wrapped so its own exit status is all that escapes.
      lines.push("if { " + cmd + " ; } >/dev/null 2>&1; then echo 1; else echo 0; fi")
    }
    conditionProc.indices = conditionIndices.slice()
    conditionProc.pending = []
    conditionProc.command = ["bash", "-lc", lines.join("\n")]
    conditionProc.running = true
  }

  onConditionIndicesChanged: evaluateConditions()

  Process {
    id: conditionProc
    property var pending: []
    property var indices: []
    property bool again: false

    stdout: SplitParser {
      onRead: function(line) {
        conditionProc.pending.push(String(line).trim() === "1")
      }
    }

    onExited: {
      var next = ({})
      for (var i = 0; i < conditionProc.indices.length; i++) {
        var v = conditionProc.pending[i]
        if (v !== undefined) next[conditionProc.indices[i]] = v
      }
      root.conditionResults = next
      if (conditionProc.again) {
        conditionProc.again = false
        Qt.callLater(root.evaluateConditions)
      }
    }
  }

  // Cheap enough to poll: one bash invocation on a handful of conditions.
  // Only while a dock can be seen, though — a parked dock has nothing to
  // keep fresh, and reveal re-checks before anything is looked at.
  Timer {
    running: root.conditionIndices.length > 0 && (root.revealed || root.showWhenEmpty)
    interval: 5000
    repeat: true
    triggeredOnStart: true
    onTriggered: root.evaluateConditions()
  }

  // Sizes go through Style.space() so a theme's [spacing] scale moves the
  // dock with the rest of the shell instead of leaving it at a fixed size.
  // The size asked for; `slot` is the size in use, smaller when the row would
  // run off the screen at full size (`shrinkToFit`, below).
  // Sizes are held to a sane range here, where they are read: the config
  // takes any number, and everything below is worked out from these.
  readonly property int fullSlot: Style.space(Math.max(8, Math.min(256, num("iconSize", 40))))
  readonly property int slot: fit.slot
  // Defaults match Style.spacing.lg / .md, so an unconfigured dock looks
  // exactly as it did before these became tunable.
  readonly property int pad: Style.space(Math.min(128, num0("padding", 8)))
  readonly property int fullGap: Style.space(Math.min(128, num0("spacing", 6)))
  readonly property int gap: fit.gap
  readonly property int ruleWidth: Math.max(1, Style.space(1))

  // Icons are drawn in identical boxes but carry wildly different amounts of
  // transparent padding, and a square logo reads far larger than a circle at
  // the same box size. A per-item `iconScale` corrects both; the TUI can
  // compute them from each icon's painted area. Glyphs are handled
  // automatically below, since their ink is measurable at runtime.
  // `glyphScale` is the glyph's ink height as a fraction of the slot; like
  // the opacities, anything above 1 is read as a percentage.
  readonly property real glyphInkTarget: fraction("glyphScale", 0.58) > 0 ? fraction("glyphScale", 0.58) : 0.58

  // Per-icon container tiles, and the three opacities.
  readonly property bool tiles: flag("tiles", false)
  // Tiles come in two styles. "button" (the default) paints each slot like a
  // shell Button — the theme's [controls] fill and border tokens at rest,
  // the hover-cursor tokens under the pointer — so the dock reads as one
  // more piece of the shell kit. "flat" is the older look: a plain wash of
  // the popup text color at `tileOpacity`, no border, no hover state.
  // Setting `tileOpacity` at all selects "flat", so existing configs keep
  // their appearance.
  readonly property string tileStyle: (root.config.tileStyle === "flat" || root.config.tileOpacity !== undefined)
    ? "flat" : "button"
  readonly property real tileOpacity: fraction("tileOpacity", 0.16)
  readonly property real tileInset: fraction("tileInset", 0.76)
  readonly property real backgroundOpacity: fraction("backgroundOpacity", 1.0)
  readonly property real iconOpacity: fraction("iconOpacity", 1.0)

  // Glyph ink at rest: "text" (popup text color), "accent", or "themed" (the
  // colors Omarchy's icon sets are drawn in, so glyphs match the artwork
  // beside them). Under the pointer a glyph takes the accent, matching how a
  // hovered control lights up elsewhere in the shell; in "themed" it keeps its
  // color, as the artwork does.
  readonly property bool glyphsMatchIcons: root.config.glyphColor === "themed"
  // The app grid button, likewise: "text" (the bar's text color) or "themed".
  readonly property bool appGridThemed: root.config.appGridColor === "themed"
  readonly property bool usesIconPalette: glyphsMatchIcons || appGridThemed
  readonly property color glyphColor: glyphsMatchIcons ? iconMain
    : root.config.glyphColor === "accent" ? Commons.Color.accent : Commons.Color.popups.text
  readonly property color glyphHoverColor: glyphsMatchIcons ? iconMain : Commons.Color.accent

  // The icon set's main color and hard shadow. Omarchy derives them from the
  // theme (icon_main isn't always the accent), so ask it; the fallbacks hold
  // until it answers, or if this Omarchy has no such command.
  property var iconPalette: ({})
  readonly property color iconMain: iconPalette.icon_main || Commons.Color.accent
  readonly property color iconShadow: iconPalette.icon_shadow || Qt.darker(Commons.Color.popups.background, 2)

  Process {
    id: iconPaletteProc
    property var found: ({})
    property bool again: false
    command: ["bash", "-c", "{ omarchy-theme-color --all; omarchy-theme-color --raw | sed 's/^/raw_/'; } | omarchy-theme-icon-palette"]
    stdout: SplitParser {
      onRead: function(line) {
        var kv = line.split("\t")
        if (kv.length === 2) iconPaletteProc.found[kv[0]] = kv[1]
      }
    }
    onStarted: found = ({})
    onExited: {
      root.iconPalette = found
      if (again) { again = false; running = true }
    }
  }

  function loadIconPalette() {
    if (!usesIconPalette) return
    if (iconPaletteProc.running) iconPaletteProc.again = true
    else iconPaletteProc.running = true
  }
  onUsesIconPaletteChanged: loadIconPalette()
  Connections {
    target: Commons.Color
    function onAccentChanged() { root.loadIconPalette() }
  }

  // Left unset the dock matches Hyprland's window rounding, like the rest of
  // the shell. Set it to round the card independently — worth doing when the
  // tiles are on, since a square card around rounded tiles reads as a
  // mistake. Concentric corners want outer = inner + padding.
  readonly property int cardRadius: root.config.cornerRadius !== undefined
    ? Style.space(num0("cornerRadius", 0))
    : Style.cornerRadius

  // Tile rounding. Left unset it follows the shell's corner radius exactly
  // like every Button does, so a square theme gets square tiles. Set
  // `tileRadius` (a fraction of the slot) to round them independently.
  readonly property int tileRadiusPx: root.config.tileRadius !== undefined
    ? Math.round(root.slot * fraction("tileRadius", 0.23))
    : Style.cornerRadius

  // The radius that would sit concentric with the tiles, for the TUI to offer.
  readonly property int concentricRadius: root.tileRadiusPx + root.pad

  readonly property bool labels: flag("labels", true)
  readonly property bool magnify: flag("magnify", true)
  // Stay up on a monitor whose active workspace holds no windows — there is
  // nothing to hide from, and it makes an empty workspace a launcher.
  readonly property bool showWhenEmpty: flag("showWhenEmpty", false)
  // Intellihide: stay up whenever no window on the monitor's visible
  // workspace overlaps the dock, and slide away as soon as one does.
  readonly property bool intellihide: flag("intellihide", false)
  readonly property bool clickToMinimize: flag("clickToMinimize", false)
  readonly property bool previewUnfocusedOnly: flag("previewUnfocusedOnly", false)
  readonly property int stackIdleClose: Math.max(0, num0("stackIdleClose", 0))
  // The window in focus, by Hyprland address, tracked from Hyprland's own
  // events. Neither a toplevel's `activated` nor Hyprland.activeToplevel
  // will do: Hyprland reports no active window while the pointer is over
  // the dock (so `activated` goes false), and activeToplevel can be stale
  // or empty (null after a shell restart, a closed window after a close).
  // The blank event from hovering the dock is ignored, so this keeps the
  // last real window.
  property string focusedAddress: ""

  // --------------------------------------- unread badges, progress bars
  //
  // `unreadBadges` (default on): apps' own unread counts, from the Unity
  // LauncherEntry D-Bus API that Telegram, KDE apps, Electron apps and
  // others send (scripts/unread-badges.py). Keyed by desktop id.
  // `progressBars` (default on): the progress of a download, copy or other
  // long job, from the same API.
  readonly property bool unreadBadges: flag("unreadBadges", true)
  readonly property bool progressBars: flag("progressBars", true)
  readonly property bool launcherEntries: unreadBadges || progressBars
  property var badges: ({})

  Process {
    id: badgeProc
    running: root.launcherEntries && root.pluginDir !== ""
    command: ["python3", "-I", root.pluginDir + "/scripts/unread-badges.py"]
    stdout: SplitParser {
      onRead: function(line) {
        var f = String(line).split("\t")
        if (f.length < 3 || !f[0]) return
        var next = Object.assign({}, root.badges)
        var count = parseInt(f[1]) || 0
        // Newly urgent, not a repeat of what it already said.
        if (f[2] === "1" && !(root.badges[f[0]] && root.badges[f[0]].urgent)) root.wantAttention([f[0]], "")
        var progress = f.length > 3 ? parseInt(f[3]) : -1
        if (!(progress >= 0)) progress = -1
        if (count > 0 || f[2] === "1" || progress >= 0)
          next[f[0]] = { count: count, urgent: f[2] === "1", progress: progress }
        else delete next[f[0]]
        root.badges = next
      }
    }
    // The helper should live as long as the dock; if it dies, start over.
    onExited: {
      root.badges = ({})
      if (root.launcherEntries) badgeRestart.restart()
    }
  }
  Timer { id: badgeRestart; interval: 5000; onTriggered: badgeProc.running = root.launcherEntries }
  onLauncherEntriesChanged: if (!launcherEntries) badges = ({})

  // Every id an item goes by: the ones that match its windows, plus its
  // desktop entry's id.
  function itemIds(item, entry) {
    var keys = running.matchKeys(item)
    if (Util.isPlainObject(item) && item.desktop) keys.push(String(item.desktop).replace(/\.desktop$/, ""))
    if (entry && entry.id) keys.push(String(entry.id).replace(/\.desktop$/, ""))
    return keys
  }

  // What an item's app says about itself, { count, urgent, progress }
  // (progress 0-100, -1 for none), or null.
  function badgeFor(item, entry) {
    var ids = Object.keys(badges)
    if (ids.length === 0) return null
    var keys = itemIds(item, entry)
    for (var i = 0; i < ids.length; i++)
      for (var k = 0; k < keys.length; k++)
        if (running.idMatch(keys[k], ids[i])) return badges[ids[i]]
    return null
  }

  // ------------------------------------------------------- launch bounce
  //
  // `launchBounce` (default on): an app's icon bounces from the click until
  // its window opens, as on macOS. Only for apps with no window yet; one
  // that never opens a window (it went to the tray, or failed) stops after
  // `launchTimeout`. A command that can't be matched to a window bounces
  // once. Each launch is { ids, exec, until }.
  readonly property bool launchBounce: flag("launchBounce", true)
  readonly property int launchTimeout: 8000
  property var launches: []

  function noteLaunch(item, entry) {
    if (!launchBounce || !Util.isPlainObject(item) || item.__fixed) return
    if (windowsFor(item).length > 0) return
    var ids = itemIds(item, entry)
    var exec = item.exec ? String(item.exec) : ""
    launches = launches.concat([{ ids: ids, exec: exec, until: Date.now() + (ids.length ? launchTimeout : 400) }])
  }

  function isLaunching(item, entry) {
    if (launches.length === 0 || !Util.isPlainObject(item)) return false
    var ids = itemIds(item, entry)
    return launches.some(function (l) {
      return (l.exec !== "" && l.exec === String(item.exec || "")) || root.sharesId(l.ids, ids)
    })
  }

  function sharesId(a, b) {
    return a.some(function (x) { return b.some(function (y) { return running.idMatch(x, y) }) })
  }

  // A window opened: end the launch it belongs to. One that matches none
  // (a terminal app, or an app with an odd window class) ends the oldest.
  function launchLanded(windowClass) {
    if (launches.length === 0) return
    var rest = launches.filter(function (l) { return !root.sharesId(l.ids, [windowClass]) })
    launches = rest.length < launches.length ? rest : launches.slice(1)
  }

  Timer {
    interval: 200
    repeat: true
    running: root.launches.length > 0
    onTriggered: {
      var now = Date.now()
      var rest = root.launches.filter(function (l) { return l.until > now })
      if (rest.length < root.launches.length) root.launches = rest
    }
  }

  // ---------------------------------------------------- attention bounce
  //
  // `attentionBounce` (default on): one bounce when an app asks for
  // attention, by flagging itself urgent through the LauncherEntry API or
  // by one of its windows doing so in Hyprland. Not for the app in focus —
  // checked after a beat, since Hyprland can answer such a request by
  // focusing the window (misc:focus_on_activate).
  readonly property bool attentionBounce: flag("attentionBounce", true)
  property var attentionQueue: []   // [{ ids, address }]
  signal attentionWanted(var ids)

  function wantAttention(ids, address) {
    if (!attentionBounce) return
    attentionQueue.push({ ids: ids, address: address })
    attentionTimer.restart()
  }

  Timer {
    id: attentionTimer
    interval: 250
    onTriggered: {
      var queue = root.attentionQueue
      root.attentionQueue = []
      for (var i = 0; i < queue.length; i++) {
        var ids = queue[i].ids
        if (queue[i].address) {
          var tops = ToplevelManager.toplevels.values || []
          for (var t = 0; t < tops.length; t++)
            if (tops[t].appId && root.hyprWindow(tops[t]).address === queue[i].address) ids = [String(tops[t].appId)]
        }
        if (ids.length > 0) root.attentionWanted(ids)
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var n = event ? String(event.name) : ""
      var data = event ? String(event.data || "") : ""
      if (n === "urgent" && data) root.wantAttention([], data.indexOf("0x") === 0 ? data : "0x" + data)
      // address,workspace,class,title
      if (n === "openwindow") root.launchLanded(data.split(",")[2] || "")
      if (n === "activewindowv2") {
        if (/^(0x)?[0-9a-f]+$/i.test(data)) root.focusedAddress = data.indexOf("0x") === 0 ? data : "0x" + data
      } else if (n === "closewindow") {
        var gone = data.indexOf("0x") === 0 ? data : "0x" + data
        if (gone === root.focusedAddress) root.focusedAddress = ""
      }
    }
  }

  Process {
    id: focusProbe
    running: true
    command: ["hyprctl", "activewindow", "-j"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var a = JSON.parse(text)
          if (a && a.address && root.focusedAddress === "") root.focusedAddress = String(a.address)
        } catch (e) {}
      }
    }
  }

  // Whether a window is the one in focus. A minimized one never is.
  function isFocused(toplevel) {
    if (!toplevel) return false
    var hw = hyprWindow(toplevel)
    if (hw.workspace === "special:minimized") return false
    return toplevel.activated || (hw.address !== "" && hw.address === root.focusedAddress)
  }

  // The Hyprland side of a Wayland toplevel: its address (0x-prefixed, or
  // "" when it has none) and its workspace name.
  function hyprWindow(toplevel) {
    var hts = Hyprland.toplevels.values || []
    for (var i = 0; i < hts.length; i++) {
      if (hts[i].wayland !== toplevel) continue
      var address = String(hts[i].address || "")
      if (address && address.indexOf("0x") !== 0) address = "0x" + address
      if (!/^0x[0-9a-f]+$/i.test(address)) address = ""
      return { address: address, workspace: hts[i].workspace ? String(hts[i].workspace.name) : "" }
    }
    return { address: "", workspace: "" }
  }

  // Minimize a Wayland toplevel through omarchy-hyprland-window-minimize,
  // which needs its Hyprland address. False if it has none to give.
  function minimizeToplevel(toplevel) {
    var address = hyprWindow(toplevel).address
    if (!address) return false
    Util.execArgv(["omarchy-hyprland-window-minimize", address])
    return true
  }

  // --------------------------------------------------- minimized windows
  //
  // As on macOS, each minimized window (one on special:minimized) waits as a
  // thumbnail before the Trash, in the order they were minimized; a click
  // brings it back. `minimizeToIcon` is macOS's "Minimize windows into
  // application icon": no thumbnails, the app's own icon stands for them.
  // Items carry only the address, so a window changing its title doesn't
  // rebuild the dock; `since` is when it was minimized.
  readonly property bool minimizeToIcon: flag("minimizeToIcon", false)
  property var minimizedItems: []
  readonly property var minimizedNow: {
    var out = []
    var tops = ToplevelManager.toplevels.values || []
    for (var i = 0; i < tops.length; i++) {
      var hw = hyprWindow(tops[i])
      if (hw.workspace === "special:minimized" && hw.address) out.push(hw.address)
    }
    return out
  }
  onMinimizedNowChanged: adoptMinimized()

  function adoptMinimized() {
    var now = minimizedNow
    var kept = minimizedItems.filter(function (it) { return now.indexOf(it.address) >= 0 })
    var known = kept.map(function (it) { return it.address })
    var fresh = now.filter(function (a) { return known.indexOf(a) < 0 })
    if (fresh.length === 0 && kept.length === minimizedItems.length) return
    minimizedItems = kept.concat(fresh.map(function (a) {
      return { __fixed: "window", address: a, since: Date.now() }
    }))
  }

  function isMinimized(toplevel) { return hyprWindow(toplevel).workspace === "special:minimized" }

  function toplevelAt(address) {
    var tops = ToplevelManager.toplevels.values || []
    for (var i = 0; i < tops.length; i++)
      if (hyprWindow(tops[i]).address === address) return tops[i]
    return null
  }

  // --------------------------------------------- where windows belong
  //
  // Hangar animates no window itself. A compositor add-on that animates
  // minimizing (such as thecalamityjoe87.magic-lamp) can't see inside the dock,
  // so `reportSpots` (default on) tells it, through `hyprctl magiclamp spots`,
  // where each window belongs: its minimized thumbnail ("win:<address>"), the
  // icon of its app ("icon:<address>"), and where the next thumbnail will go
  // ("next", the Trash's place, which it moves along from). Resting places, in
  // global logical coordinates, sent only when they change. Without such an
  // add-on the command fails quietly.
  readonly property bool reportSpots: flag("reportSpots", true)
  property var sentSpots: ({})

  function spotsFor() {
    var byScreen = {}
    var thumb = 2 * Math.round(slot * (tiles ? 0.84 : 0.96) / 2)
    var icon = Math.round(slot * 0.8)
    var fmt = function (key, x, y, side) {
      return key + "=" + (x - side / 2).toFixed(1) + "," + (y - side / 2).toFixed(1) + "," + side + "," + side
    }
    for (var i = 0; i < cells.length; i++) {
      var c = cells[i]
      var w = c.hostWindow
      if (!w || !w.modelData || !c.modelData || c.index < 0 || c.index >= displayItems.length) continue
      var scr = w.modelData
      var name = w.screenName
      var list = byScreen[name] || (byScreen[name] = { spots: [], trash: null, last: null })
      var at = restingCenter(c)
      var gx = at.x + scr.x, gy = at.y + scr.y
      if (c.isWindow && c.modelData.address) {
        list.spots.push(fmt("win:" + c.modelData.address, gx, gy, thumb))
      } else if (!c.isFixed && c.wins && c.wins.length > 0) {
        for (var k = 0; k < c.wins.length; k++) {
          var addr = hyprWindow(c.wins[k]).address
          if (addr) list.spots.push(fmt("icon:" + addr, gx, gy, icon))
        }
      }
      if (c.modelData.__fixed === "trash") list.trash = { x: gx, y: gy }
      if (!list.last || c.index > list.last.index) list.last = { index: c.index, x: gx, y: gy }
    }
    for (var n in byScreen) {
      var l = byScreen[n]
      var step = slot + gap
      var next = minimizeToIcon ? null
        : l.trash ? l.trash
        : l.last ? (vertical ? { x: l.last.x, y: l.last.y + step } : { x: l.last.x + step, y: l.last.y })
        : null
      if (next) l.spots.push(fmt("next", next.x, next.y, thumb))
    }
    return byScreen
  }

  function sendSpots() {
    if (!reportSpots || !active) return
    var byScreen = spotsFor()
    var sent = {}
    for (var n in byScreen) {
      var line = byScreen[n].spots.join(" ")
      sent[n] = line
      if (sentSpots[n] === line) continue
      Util.execArgv(["hyprctl", "magiclamp", "spots", n].concat(byScreen[n].spots))
    }
    // A screen whose dock went away: forget its places.
    for (var o in sentSpots)
      if (sent[o] === undefined) Util.execArgv(["hyprctl", "magiclamp", "spots", o])
    sentSpots = sent
  }

  Timer { id: spotsTimer; interval: 40; onTriggered: root.sendSpots() }
  onDisplayItemsChanged: spotsTimer.restart()
  onCellPosChanged: spotsTimer.restart()
  onSlotChanged: spotsTimer.restart()
  onLayoutChanged: spotsTimer.restart()
  onReportSpotsChanged: { sentSpots = ({}); spotsTimer.restart() }
  Connections {
    target: Hyprland
    enabled: root.reportSpots
    function onRawEvent(event) {
      var n = event ? String(event.name) : ""
      if (n === "openwindow" || n === "closewindow" || n === "movewindowv2" || n === "monitoradded" || n === "monitorremoved")
        spotsTimer.restart()
    }
  }
  // Hyprland's window list, and which Wayland window each one is, arrive
  // over the first moments after the shell starts.
  Connections {
    target: Hyprland.toplevels
    enabled: root.reportSpots
    function onValuesChanged() { spotsTimer.restart() }
  }
  Timer {
    property int left: 4
    interval: 1000; repeat: true; running: root.reportSpots && root.active && left > 0
    onTriggered: { left--; root.sendSpots() }
  }
  // The add-on may load after the dock, or be reloaded: say it all again now
  // and then. Only changed lines are sent otherwise.
  Timer { interval: 30000; running: root.reportSpots && root.active; repeat: true; onTriggered: { root.sentSpots = ({}); root.sendSpots() } }

  function entryForApp(appId) { return appId ? running.entryFor(appId) : null }

  // The pinned item a window belongs to, or null: its thumbnail wears the
  // same glyph, icon and tint as the item does in the dock.
  function pinnedItemFor(appId) {
    if (!appId) return null
    for (var i = 0; i < items.length; i++)
      if (running.matchKeys(items[i]).some(function (k) { return running.idMatch(k, appId) })) return items[i]
    return null
  }

  // Focus a window. A minimized one (on special:minimized) is moved back to
  // the focused monitor's workspace first, as omarchy.dock does, so Hyprland
  // never opens the minimized workspace as an overlay on the way.
  //
  // The pointer stays where it is, on the dock: Hyprland centers it on a
  // window focused by a dispatch or by activate() (cursor:no_warps off), so
  // that is switched off around the focus and put back in the same eval.
  function focusWindow(toplevel) {
    if (!toplevel) return
    var hw = hyprWindow(toplevel)
    if (!hw.address) {
      toplevel.activate()
      return
    }
    var monitor = Hyprland.focusedMonitor
    var ws = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
    var restore = hw.workspace === "special:minimized" && ws >= 1
    var w = "window = \"address:" + hw.address + "\""
    var lua = []
    if (restore) {
      lua.push("hl.dispatch(hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"1\", " + w + " }))")
      lua.push("hl.dispatch(hl.dsp.window.move({ workspace = \"" + ws + "\", follow = false, " + w + " }))")
    }
    lua.push("local warps = hl.get_config(\"cursor.no_warps\")")
    lua.push("hl.config({ cursor = { no_warps = true } })")
    // pcall, so a window gone by now can't leave the setting changed.
    lua.push("pcall(function() hl.dispatch(hl.dsp.focus({ " + w + " })) end)")
    lua.push("hl.config({ cursor = { no_warps = warps == true } })")
    lua.push("hl.dispatch(hl.dsp.window.alter_zorder({ mode = \"top\", " + w + " }))")
    var after = restore
      ? "hl.dispatch(hl.dsp.window.set_prop({ prop = \"no_anim\", value = \"unset\", " + w + " }))" : ""
    Util.execArgv(["bash", "-c",
      "hyprctl eval \"$1\" >/dev/null; [[ -z $2 ]] || { sleep 0.4; hyprctl eval \"$2\" >/dev/null; }",
      "bash", lua.join("; "), after])
  }

  // `style`: "solid" (default — the popup surface) or "glass" — the shell's
  // own glassy look, as on a glassy bar: the theme's bar background at
  // `glassOpacity` (default 0.35, the bar's), with Hyprland blurring what is
  // behind it (hypr/hangar.lua). The color follows `omarchy theme set`.
  readonly property bool glass: String(config.style || "") === "glass"
  readonly property real glassOpacity: fraction("glassOpacity", 0.35)
  readonly property color glassColor: {
    var bg = Commons.Color.bar.background
    return Qt.rgba(bg.r, bg.g, bg.b, Math.min(bg.a, root.glassOpacity))
  }

  // Fixed items, macOS-style: an app grid that opens the launcher at the
  // start, and the Trash after a divider at the end. Neither is saved in
  // items[], drags, or unpins; each has its own menu.
  readonly property bool showAppGrid: flag("showAppGrid", false)
  readonly property bool showTrash: flag("showTrash", false)
  // Empty: the button opens the dock's own app grid (AppGrid.qml). Set it
  // to run any other launcher instead.
  readonly property string appGridCommand: config.appGridCommand ? String(config.appGridCommand) : ""
  readonly property int leadFixed: (showAppGrid ? 1 : 0) + (showOverview ? 1 : 0)

  // ---------------------------------------------------- overview button
  //
  // `showOverview`: a button for a window overview. The overview itself is
  // another plugin's; the button opens whichever of these is installed and
  // enabled, the first listed winning, or runs `overviewCommand` if that is
  // set. With nothing to open it is dimmed and does nothing.
  readonly property bool showOverview: flag("showOverview", false)
  readonly property string overviewCommand: config.overviewCommand ? String(config.overviewCommand) : ""

  // Plugin id -> its IPC call, from each one's README. "" is the shell's own
  // `shell toggle <id>`, which most use.
  readonly property var overviewPlugins: ({
    "thecalamityjoe87.skydeck": "",
    "reidenxerx.aerial": "",
    "expose.window-overview": "expose toggle",
    "expose.switch": "expose-switch toggle",
    "ecylmz.spaceview": "",
    "se.mindfulstack.omascape": "",
    "birdseye.window-overview": "birdseye toggle",
    "erasmus.birdseye": "",
    "io.github.andyweiboan.missioncontrol": "",
    "io.github.prov4.mission-control": "",
    "io.github.yurekvigo.mission-control": "io.github.yurekvigo.mission-control toggle",
    "io.github.nsumbadze.radiant": "",
    "io.github.proof001.window-overview": "",
    "io.github.sirmenef.workspace-overview": "",
    "mpb.workspace-overview": "",
    "matheustimbo.overview": "",
    "alertxsto.overview": "",
    "git-spren.overview": "",
    "gregoire.overview": "goverview toggle",
    "addaui.overview": "addaui.overview toggle",
    "quebecstudio.qexpose": "quebecstudio.qexpose toggle",
    "hooji.expose": "",
    "ronnie.expose": "",
    "better-workspaces": ""
  })
  property string overviewPlugin: ""    // the one found, "" for none
  property bool overviewChecked: false  // so it isn't dimmed before the first look
  readonly property bool overviewMissing: overviewChecked && overviewCommand === "" && overviewPlugin === ""
  readonly property string overviewExec: overviewCommand !== "" ? overviewCommand
    : overviewPlugin === "" ? ""
    : "omarchy-shell " + (overviewPlugins[overviewPlugin] || "shell toggle " + overviewPlugin)
  readonly property var overviewItem: ({
    __fixed: "overview", exec: root.overviewExec,
    label: root.overviewMissing ? "Overview (needs an overview plugin)" : "Overview"
  })

  // Plugins aren't told about one another, so ask the shell, now and then:
  // one can be installed or turned off at any time.
  Process {
    id: overviewProc
    command: ["omarchy-shell", "shell", "listPlugins"]
    stdout: StdioCollector {
      onStreamFinished: {
        var list
        try { list = JSON.parse(text) } catch (e) { return }
        if (!Array.isArray(list)) return
        var on = {}
        for (var i = 0; i < list.length; i++) if (list[i] && list[i].enabled === true) on[list[i].id] = true
        root.overviewPlugin = Object.keys(root.overviewPlugins).filter(function (id) { return on[id] })[0] || ""
        root.overviewChecked = true
      }
    }
  }
  Timer {
    running: root.showOverview && root.overviewCommand === ""
    interval: 5000
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!overviewProc.running) overviewProc.running = true
  }

  function findOverviewPlugin() { Util.execArgv(["xdg-open", "https://omarchyplugins.com/"]) }

  // Icon name -> file, resolved the way the shell's AppLibrary does it
  // (scripts/icon-index.sh), current Omarchy icon set first. Third-party
  // plugins aren't handed the AppLibrary, and Qt's themed fallback can pick
  // a vendor PNG over the icon set's own SVG — one app drawn in a different
  // style and size from its neighbors. The revision rides along on each
  // URL so a theme switch, which redraws the set's files in place, isn't
  // served from the image cache.
  readonly property string iconSetDir: (Quickshell.env("HOME") || "") + "/.local/state/omarchy/current/icons"
  property var iconFiles: ({})
  property string iconSetRev: ""

  Process {
    id: iconIndexProc
    property var found: ({})
    property bool again: false
    command: [root.pluginDir + "/scripts/icon-index.sh"]
    stdout: SplitParser {
      onRead: function(line) {
        var tab = line.indexOf("\t")
        if (tab > 0) iconIndexProc.found[line.slice(0, tab)] = line.slice(tab + 1)
      }
    }
    onStarted: found = ({})
    onExited: {
      root.iconFiles = found
      if (again) { again = false; running = true }
    }
  }

  function rescanIcons() {
    if (iconIndexProc.running) iconIndexProc.again = true
    else iconIndexProc.running = true
  }

  // New apps bring new icons.
  Connections {
    target: DesktopEntries.applications
    function onValuesChanged() { iconRescan.restart() }
  }
  Timer { id: iconRescan; interval: 1500; onTriggered: { root.rescanIcons(); root.rescanFileApps() } }

  FileView {
    path: root.iconSetDir + ".revision"
    watchChanges: true
    preload: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.iconSetRev = String(text() || "").trim().split(/\s+/)[0] || ""
      root.rescanIcons()
      root.loadIconPalette()
    }
    onLoadFailed: {
      root.rescanIcons()
      root.loadIconPalette()
    }
  }

  readonly property var appGridItem: ({
    __fixed: "apps", exec: root.appGridCommand, icon: "view-app-grid", label: "Applications"
  })

  // Folio shows its Trash view for the XDG trash folder, not trash:///;
  // other file managers get the URI. The folder doesn't exist until
  // something has been trashed, so it is created first.
  readonly property string trashOpenCmd:
    'T="${XDG_DATA_HOME:-$HOME/.local/share}/Trash"; mkdir -p "$T/files" "$T/info"; '
    + 'case "$(xdg-mime query default inode/directory 2>/dev/null)" in '
    + 'folio.desktop) exec gio open "$T/files" ;; *) exec gio open trash:/// ;; esac'

  property bool trashFull: false
  readonly property var trashItem: ({
    // Sized by the empty bin, so the lifted lid of the full one doesn't
    // shrink the whole icon when something lands in the Trash.
    __fixed: "trash", exec: root.trashOpenCmd, __sizeAs: "user-trash",
    icon: root.dndOverTrash ? root.preferredIcon(["user-trash-open", root.trashFull ? "user-trash-full" : "user-trash"])
        : root.trashFull ? "user-trash-full" : "user-trash", label: "Trash"
  })


  // ------------------------------------------------------------- stacks
  //
  // Folder stacks, macOS-style: a folder (Downloads by default) kept at
  // the end of the dock before the Trash. `display` "stack" draws its
  // newest files piled on the icon, "folder" the folder itself; a click
  // opens its contents as a fan rising from the icon, a grid or a list
  // (`view`, "auto" = fan for a short folder on a bottom dock, else grid),
  // sorted by date added, date modified, name or kind. Folders are listed
  // and watched by scripts/stack-watch.py (python-gobject), so the stack
  // follows downloads as they land.
  //
  // `showStacks` turns them on and off; `stacks` lists the folders, each
  // { path, label?, sort?, display?, view? }; `stackSort`, `stackDisplay`
  // and `stackView` are the defaults a stack's own keys override.
  readonly property bool showStacks: flag("showStacks", false)
  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property var stackDefaults: [{ path: "~/Downloads" }]
  readonly property var stackConfigs: Array.isArray(config.stacks) ? config.stacks : stackDefaults

  function expandPath(p) {
    p = String(p || "")
    if (p === "~") return homeDir
    if (p.indexOf("~/") === 0) return homeDir + p.slice(1)
    return p.replace(/\/+$/, "") || "/"
  }

  function stackOpt(s, key, dflt, allowed) {
    var v = Util.isPlainObject(s) && s[key] !== undefined ? String(s[key])
      : config["stack" + key.charAt(0).toUpperCase() + key.slice(1)] !== undefined
        ? String(config["stack" + key.charAt(0).toUpperCase() + key.slice(1)]) : dflt
    return allowed.indexOf(v) >= 0 ? v : dflt
  }

  readonly property var stacks: {
    var out = []
    for (var i = 0; i < stackConfigs.length; i++) {
      var s = stackConfigs[i]
      if (typeof s === "string") s = { path: s }
      if (!Util.isPlainObject(s) || !s.path) continue
      var path = expandPath(s.path)
      var base = path.split("/").pop() || path
      out.push({
        index: i, path: path, label: s.label ? String(s.label) : base,
        sort: stackOpt(s, "sort", "added", ["added", "modified", "name", "kind"]),
        display: stackOpt(s, "display", "stack", ["stack", "folder"]),
        view: stackOpt(s, "view", "auto", ["auto", "fan", "grid", "list"])
      })
    }
    return out
  }

  // XDG folders get their own folder icon where the icon set has one.
  function folderIconName(path) {
    var rel = path.indexOf(homeDir + "/") === 0 ? path.slice(homeDir.length + 1) : ""
    var special = { "Downloads": "folder-download", "Documents": "folder-documents", "Pictures": "folder-pictures",
                    "Music": "folder-music", "Videos": "folder-videos", "Desktop": "user-desktop", "": "" }
    var name = path === homeDir ? "user-home" : (special[rel] || "")
    return preferredIcon(name ? [name, "folder"] : ["folder"])
  }

  readonly property var stackDockItems: stacks.map(function (s) {
    return { __fixed: "stack", __stack: s.index, path: s.path, label: s.label, display: s.display,
             icon: root.folderIconName(s.path) }
  })

  // path -> items, as the watcher last listed them (newest added first).
  property var stackData: ({})
  property var stackListeners: []
  readonly property var watchedPaths: showStacks ? stacks.map(function (s) { return s.path }) : []
  readonly property string watchKey: watchedPaths.join("\n")
  onWatchKeyChanged: stackWatchRestart.restart()

  Timer {
    id: stackWatchRestart
    interval: 50
    onTriggered: {
      stackWatch.running = false
      if (root.watchedPaths.length > 0) {
        stackWatch.command = ["python3", root.pluginDir + "/scripts/stack-watch.py"].concat(root.watchedPaths)
        stackWatch.running = true
      }
    }
  }

  Process {
    id: stackWatch
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) {
        var msg
        try { msg = JSON.parse(line) } catch (e) { return }
        if (!msg || !msg.dir) return
        if (!msg.once) {
          var next = Object.assign({}, root.stackData)
          next[msg.dir] = msg.items || []
          root.stackData = next
        }
        for (var i = 0; i < root.stackListeners.length; i++) root.stackListeners[i](msg.dir, msg.items || [])
      }
    }
  }

  // A one-off listing of a subfolder; the answer goes to every listener.
  function requestListing(path) {
    if (stackWatch.running) stackWatch.write("list\t" + path + "\n")
  }

  function sortFiles(items, sort) {
    var a = (items || []).slice()
    var byName = function (x, y) { return String(x.n).localeCompare(String(y.n), undefined, { numeric: true, sensitivity: "base" }) }
    if (sort === "name") a.sort(byName)
    else if (sort === "modified") a.sort(function (x, y) { return y.m - x.m })
    else if (sort === "kind") a.sort(function (x, y) {
      if (x.d !== y.d) return x.d ? -1 : 1
      var k = String(x.t).localeCompare(String(y.t))
      return k !== 0 ? k : byName(x, y)
    })
    else a.sort(function (x, y) { return y.a - x.a })
    return a
  }

  function stackFor(index) {
    for (var i = 0; i < stacks.length; i++) if (stacks[i].index === index) return stacks[i]
    return null
  }

  function stackFiles(index) {
    var s = stackFor(index)
    return s ? sortFiles(stackData[s.path], s.sort) : []
  }

  // First name the current icon set draws itself, else the first anything
  // draws — so files and folders stay in the set's style where it can.
  function preferredIcon(names) {
    var any = ""
    for (var i = 0; i < names.length; i++) {
      var f = iconFiles[names[i]]
      if (!f) continue
      if (f.indexOf(iconSetDir + "/") === 0) return names[i]
      if (!any) any = names[i]
    }
    return any || names[names.length - 1] || "application-x-generic"
  }

  // The generic Papercraft-style type icon for a file, by content type —
  // the fallback when the set has no icon for the exact type.
  function genericFileIcon(f) {
    var t = String(f.t || "")
    if (f.d) return "folder"
    if (t.indexOf("image/") === 0) return "image-x-generic"
    if (t.indexOf("video/") === 0) return "video-x-generic"
    if (t.indexOf("audio/") === 0) return "audio-x-generic"
    if (t.indexOf("text/") === 0) return "text-x-generic"
    if (t === "application/pdf") return "application-pdf"
    if (/zip|tar|compressed|archive|7z|rar|flatpak|package|x-xz|bzip|gzip|zstd/.test(t)) return "package-x-generic"
    if (/iso9660|disk-image|cd-image/.test(t)) return "media-optical"
    if (/executable|x-sharedlib|appimage|desktop/.test(t)) return "application-x-executable"
    return "application-x-generic"
  }

  // What to draw for a file: its thumbnail, an image itself, or its
  // type's icon.
  function fileIconUrl(f) {
    if (!f) return ""
    if (f.th) return Util.fileUrl(f.th)
    var t = String(f.t || "")
    if (!f.d && t.indexOf("image/") === 0 && t !== "image/x-xcf") return Util.fileUrl(f.p)
    var names = (f.i || []).concat([genericFileIcon(f)])
    return itemIcon({ icon: preferredIcon(names) }, null)
  }

  function isPicture(f) {
    return !!f && (!!f.th || (!f.d && String(f.t || "").indexOf("image/") === 0))
  }

  function openPath(path) {
    if (flag("hideOnLaunch", true)) close()
    Util.execArgv(["gio", "open", String(path)])
  }

  function toggleFolderStack(cell) {
    if (folderStack.open && folderStack.anchorCell === cell) {
      folderStack.close()
      return
    }
    if (dragging) return
    contextMenu.close()
    windowStack.close()
    folderStack.openFor(cell)
  }

  // A per-stack choice from the menu: the stack's own key if it already
  // sets one, else the dock-wide default every stack follows.
  function setStackOption(index, key, value) {
    var raw = stackConfigs[index]
    if (Util.isPlainObject(raw) && raw[key] !== undefined) {
      var arr = stackConfigs.slice()
      var s = Object.assign({}, raw)
      s[key] = value
      arr[index] = s
      Util.execDetached(configCmd + " set stacks " + Util.shellQuote(JSON.stringify(arr)))
      return
    }
    var globalKey = "stack" + key.charAt(0).toUpperCase() + key.slice(1)
    Util.execDetached(configCmd + " set " + globalKey + " " + Util.shellQuote(JSON.stringify(value)))
  }

  // Removing the last stack switches stacks off and forgets the list, so
  // switching them back on in settings brings Downloads back.
  function removeStack(index) {
    var arr = stackConfigs.slice()
    arr.splice(index, 1)
    if (arr.length === 0)
      Util.execDetached(configCmd + " set showStacks false && " + configCmd + " set stacks null")
    else
      Util.execDetached(configCmd + " set stacks " + Util.shellQuote(JSON.stringify(arr)))
  }

  FolderStack {
    id: folderStack
    dock: root
  }

  function folderReleased() { releasePopup() }



  // ------------------------------------------------------ drag and drop
  //
  // Files dragged from anywhere — a folder stack, the desktop, a file
  // manager — can be dropped on the Trash, or on an app to open them in it
  // (any app that opens files: scripts/file-apps.py). A file drag reaching the dock's
  // edge brings the dock up and holds it while the drag is over it; the
  // icons magnify under the drag as they do under the pointer, and the
  // Trash opens its lid while something is held over it. Anything that is
  // not a file drag (or not over either) is turned down, so the drag
  // shows as refused there.
  property int dndHotspot: 0
  property bool dndOverDock: false
  property int dndTarget: -1
  readonly property bool dndActive: dndHotspot > 0 || dndOverDock
  readonly property bool dndOverTrash: dndTarget >= 0 && Util.isPlainObject(displayItems[dndTarget])
    && displayItems[dndTarget].__fixed === "trash"

  // The cell whose (possibly magnified) extent holds `m`, along the
  // resting row of the dock on `screenName`; -1 for none or a rule.
  function cellAtMain(m, screenName) {
    var z = zoomOn(screenName)
    for (var i = 0; i < displayItems.length; i++) {
      var it = displayItems[i]
      var w = cellSize(it)
      var start = z ? (zoom.pos[i] || 0) - zoom.lead : (cellPos[i] || 0)
      var len = z ? w * (zoom.scales[i] || 1) : w
      if (m >= start - gap / 2 && m < start + len + gap / 2)
        return (Util.isPlainObject(it) && (it.spacer === true || it.__divider === true)) ? -1 : i
    }
    return -1
  }

  // What a drop on cell `i` would do: "trash", "open" (in that app), or ""
  // for nothing.
  function dropKind(i) {
    var it = i >= 0 ? displayItems[i] : null
    if (!Util.isPlainObject(it)) return ""
    if (it.__fixed) return it.__fixed === "trash" ? "trash" : ""
    return fileApps[dropAppId(it)] === true ? "open" : ""
  }

  // The desktop id that files dropped on an item open with; "" for a custom
  // command, which takes no files.
  function dropAppId(item) {
    if (item.exec) return ""
    var entry = item.__running === true ? item.__entry : desktopEntry(item)
    return entry ? String(entry.id || "").replace(/\.desktop$/, "") : ""
  }

  // Desktop ids of the apps that open files.
  property var fileApps: ({})
  Process {
    id: fileAppsProc
    property var found: ({})
    running: root.pluginDir !== ""
    command: ["python3", "-I", root.pluginDir + "/scripts/file-apps.py"]
    stdout: SplitParser {
      onRead: function(line) { if (line) fileAppsProc.found[line] = true }
    }
    onStarted: found = ({})
    onExited: root.fileApps = found
  }
  function rescanFileApps() { if (!fileAppsProc.running) fileAppsProc.running = true }

  function openDropped(item, urls) {
    var files = (urls || []).map(String).filter(function (u) { return u.indexOf("file://") === 0 })
    var id = dropAppId(item)
    if (files.length === 0 || id === "") return false
    noteLaunch(item, item.__running === true ? item.__entry : desktopEntry(item))
    if (flag("hideOnLaunch", true)) close()
    Util.execArgv(["uwsm-app", "--", "gtk-launch", "--", id + ".desktop"].concat(files))
    return true
  }

  // Carry out a drop on cell `i`; false if it did nothing.
  function dropOn(i, urls) {
    var kind = dropKind(i)
    return kind === "trash" ? trashUrls(urls)
         : kind === "open" ? openDropped(displayItems[i], urls) : false
  }

  // ------------------------------------------------- dropping a folder in
  //
  // A folder dragged over the dock opens a gap among the stacks, before the
  // Trash, and dropping it there makes it a stack (turning stacks on if they
  // were off). The gap is open for as long as the folder is over the dock,
  // so the Trash is a clear slot away, and follows the pointer along the
  // stacks. A folder that is a stack already opens none.
  property var dndFolders: []
  property int stackGap: -1          // place among the stacks, -1 closed
  property bool dndOverStack: false  // letting go now would add it
  property bool stackPending: false  // dropped; the config is being written

  // Where the stacks are, or would be: at the first stack, minimized window
  // or Trash, else the end.
  readonly property int stackStart: {
    for (var i = 0; i < displayItems.length; i++) {
      var it = displayItems[i]
      if (Util.isPlainObject(it) && it.__fixed && it.__fixed !== "apps" && it.__fixed !== "overview") return i
    }
    return displayItems.length
  }
  readonly property int stackCount: displayItems.filter(function (it) {
    return Util.isPlainObject(it) && it.__fixed === "stack" }).length
  readonly property int stackGapIndex: stackGap < 0 ? -1 : stackStart + stackGap
  // The open gap, whichever drag opened it.
  readonly property int gapIndex: pinGap >= 0 ? pinGap : stackGapIndex
  readonly property real gapPos: flowStart(Math.max(0, gapIndex))

  // Where cell `i` starts along the resting row, gap aside.
  function flowStart(i) {
    var x = 0
    for (var k = 0; k < i && k < displayItems.length; k++) x += cellSize(displayItems[k]) + gap
    return x
  }

  // Only the disk can say which of the dragged paths are folders.
  Process {
    id: folderProbe
    property var found: []
    stdout: SplitParser { onRead: function (line) { if (line) folderProbe.found.push(line) } }
    onStarted: found = []
    onExited: if (root.dndOverDock) root.openStackGap(found)
  }
  function probeFolders(urls) {
    if (stackPending) return
    var paths = localPaths(urls)
    if (paths.length === 0 || folderProbe.running) return
    folderProbe.command = ["bash", "-c", "for p; do [[ -d $p && $p != *$'\\n'* ]] && printf '%s\\n' \"$p\"; done; :", "bash"].concat(paths)
    folderProbe.running = true
  }

  function openStackGap(folders) {
    dndFolders = newStacks(folders)
    if (dndFolders.length > 0) stackGap = stackCount
  }
  function closeStackGap() {
    stackGap = -1
    stackPending = false
    dndOverStack = false
    dndFolders = []
    stackPendingTimeout.stop()
  }
  Timer { id: stackPendingTimeout; interval: 3000; onTriggered: root.closeStackGap() }

  // The folders that aren't stacks yet.
  function newStacks(paths) {
    var have = showStacks ? stacks.map(function (s) { return s.path }) : []
    return paths.filter(function (p, i) { return have.indexOf(p) < 0 && paths.indexOf(p) === i })
  }

  // Add folders as stacks, at place `at` among them (the end if omitted).
  function addStacks(paths, at) {
    var fresh = newStacks(paths)
    if (fresh.length === 0) return false
    // With stacks off, only a list the user made is kept, not the default.
    var list = showStacks || Array.isArray(config.stacks) ? stackConfigs.slice() : []
    list = list.filter(function (s) { return fresh.indexOf(expandPath(Util.isPlainObject(s) ? s.path : s)) < 0 })
    var where = list.length
    if (showStacks && at !== undefined && at < stackCount) where = displayItems[stackStart + at].__stack
    var added = fresh.map(function (p) {
      return { path: p === homeDir ? "~" : p.indexOf(homeDir + "/") === 0 ? "~" + p.slice(homeDir.length) : p }
    })
    list = list.slice(0, where).concat(added, list.slice(where))
    Util.execDetached(configCmd + " set stacks " + Util.shellQuote(JSON.stringify(list))
      + (showStacks ? "" : " && " + configCmd + " set showStacks true"))
    return true
  }

  // Choose folders with the desktop's file chooser instead.
  function pickStackFolder() { if (!folderPicker.running) folderPicker.running = true }
  Process {
    id: folderPicker
    property var found: []
    command: ["python3", "-I", root.pluginDir + "/scripts/pick-folder.py", "Add a folder to the dock"]
    stdout: SplitParser { onRead: function (line) { if (line) folderPicker.found.push(line) } }
    onStarted: found = []
    onExited: root.addStacks(found)
  }

  // A file drag at `m` along the resting row: work out what it's over and
  // return what a drop would do, "stack" or a dropKind.
  function dndMove(m, screenName) {
    zoomScreen = screenName
    zoomPointer = m
    if (stackGap >= 0 && !stackPending) {
      var at = Math.floor((m - flowStart(stackStart) + gap / 2) / (slot + gap))
      dndOverStack = at >= 0 && at <= stackCount
      if (dndOverStack) {
        stackGap = at
        dndTarget = -1
        return "stack"
      }
    }
    var i = cellAtMain(m, screenName)
    var kind = dropKind(i)
    dndTarget = kind !== "" ? i : -1
    return kind
  }

  function dndLeave() {
    dndTarget = -1
    dndOverDock = false
    if (!stackPending) closeStackGap()
  }

  // Let go: "stack", "open", "trash", or "" if nothing was done.
  function dndDrop(urls) {
    var target = dndTarget
    var kind = dndOverStack ? "stack" : dropKind(target)
    var done
    if (kind === "stack") {
      done = addStacks(dndFolders, stackGap)
      // Hold the slot, filled, until the stack itself takes it.
      if (done) { stackPending = true; dndOverStack = false; stackPendingTimeout.restart() }
    } else done = dropOn(target, urls)
    dndLeave()
    return done ? kind : ""
  }

  // Local paths from dropped URLs, minus anything that must never go to
  // the Trash in one drop: the filesystem root, the home folder, or a
  // folder holding it. Only the names are looked at here, to refuse the drop
  // at once; scripts/trash.py checks where they really lead.
  function droppedPaths(urls) {
    return localPaths(urls).filter(function (p) {
      return p !== "/" && p !== homeDir && (homeDir + "/").indexOf(p + "/") !== 0
    })
  }

  // The absolute paths of file URLs on this machine, "." and ".." resolved.
  // A URL naming another host, or no absolute path, is left out.
  function localPaths(urls) {
    var out = []
    for (var i = 0; i < (urls || []).length; i++) {
      var m = /^file:\/\/(?:localhost)?(\/.*)$/i.exec(String(urls[i]))
      if (!m) continue
      var p
      try { p = decodeURIComponent(m[1]) } catch (e) { continue }
      if (p.indexOf("\0") >= 0) continue
      var parts = []
      p.split("/").forEach(function (part) {
        if (part === "..") parts.pop()
        else if (part !== "" && part !== ".") parts.push(part)
      })
      out.push("/" + parts.join("/"))
    }
    return out
  }

  function trashUrls(urls) {
    var paths = droppedPaths(urls)
    if (paths.length === 0) return false
    Util.execArgv(["python3", "-I", pluginDir + "/scripts/trash.py"].concat(paths))
    trashCheck.restartSoon()
    return true
  }

  // ------------------------------------------------ parabolic magnification
  //
  // macOS-style: with `magnify` on, icons near the pointer grow on a bell
  // curve — the one under it by `magnifyAmount` (0.6 = 60% bigger), its
  // neighbors less, out to `magnifySpread` icons either side. Grown icons
  // push the others apart and the card widens with them; the icon under the
  // pointer stays where it is (a start- or end-aligned dock grows away from
  // its corner instead). Icons grow inward, away from the screen edge.
  //
  // Everything is computed from the resting layout and the pointer's
  // position against it, never from the grown positions, so the zoom can't
  // feed back into itself.
  readonly property real magnifyAmount: fraction("magnifyAmount", 0.6)
  readonly property real magnifySpread: Math.max(1, Math.min(8, num("magnifySpread", 3)))
  // The growth in use: more than `magnifyAmount` in a dock shrunk to fit, so
  // that the icon pointed at still reaches its full size.
  readonly property real zoomAmount: fit.zoom
  readonly property real zoomRadius: magnifySpread * (slot + gap)
  property real zoomPointer: 0        // main axis, resting row coordinates
  property string zoomScreen: ""
  property bool zoomHover: false
  readonly property bool zoomWanted: magnify && zoomAmount > 0 && (zoomHover || dndOverDock)
    && gapIndex < 0 && !dragging && !externalDrag && !menuOpen && !folderOpen && !settingsOpen
  // Eases in and out as the pointer arrives and leaves; drops at once when a
  // drag starts, so the drag picks up from resting positions.
  property real zoomLevel: zoomWanted ? 1 : 0
  Behavior on zoomLevel {
    enabled: !root.dragging
    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
  }
  // Room the window keeps for it: along the edge, the most the row can
  // grow (the bell's area is about `spread` icons' worth); across, one
  // icon's growth.
  readonly property int zoomMaxExtra: magnify ? Math.ceil(zoomAmount * (slot + gap) * (magnifySpread + 1)) : 0
  readonly property int zoomCross: magnify ? Math.ceil(zoomAmount * slot) : 0

  // Per cell: scale, and start along the grown row; `extra` is how much
  // longer the row is, `lead` how much of that lies before the resting
  // start, `peak` the largest scale.
  readonly property var zoom: {
    var list = displayItems
    var n = list.length
    var scales = new Array(n), pos = new Array(n)
    var lvl = zoomLevel, p = zoomPointer
    var x = 0, extra = 0, left = 0, peak = 1
    for (var i = 0; i < n; i++) {
      var it = list[i]
      var w = cellSize(it)
      if (i === gapIndex) x += slot + gap
      var sc = 1
      if (lvl > 0 && Util.isPlainObject(it) && it.spacer !== true && it.__divider !== true) {
        var d = Math.abs(x + w / 2 - p)
        if (d < zoomRadius) sc = 1 + zoomAmount * lvl * (Math.cos(Math.PI * d / zoomRadius) + 1) / 2
      }
      var e = w * (sc - 1)
      scales[i] = sc
      pos[i] = x + extra
      if (x + w <= p) left += e
      else if (x < p) left += e * (p - x) / w
      extra += e
      if (sc > peak) peak = sc
      x += w + gap
    }
    var lead = align === "start" ? 0 : align === "end" ? extra : left
    return { scales: scales, pos: pos, extra: extra, lead: lead, peak: peak }
  }

  function zoomOn(screenName) { return zoomLevel > 0 && zoomScreen === screenName }

  // A cell's resting center along the edge, in its window's coordinates:
  // what popups anchor to, so a zoom easing out under them can't move them.
  function cellBaseCenter(cell) {
    var w = cell ? cell.QsWindow.window : null
    var base = w && w.rowBase !== undefined ? w.rowBase : 0
    return base + (cellPos[cell.index] || 0) + cellSize(cell.modelData) / 2
  }

  // ------------------------------------------------------- shrink to fit
  //
  // `shrinkToFit` (default on): when the icons would run off the screen at
  // `iconSize`, use the largest size at which they all fit, with the spacing
  // in proportion. All docks share one size, so the shortest monitor decides.
  readonly property bool shrinkToFit: flag("shrinkToFit", true)
  // Icons that grow under the pointer can rest smaller than ones that don't.
  readonly property int minSlot: Math.min(fullSlot, Style.space(magnify && magnifyAmount > 0 ? 10 : 16))

  // The length along the edge that `scr` has to offer, clear of what the bar
  // and other panels reserve.
  function screenRoom(scr) {
    var m = Hyprland.monitorFor(scr)
    var res = m && m.lastIpcObject && m.lastIpcObject.reserved || [0, 0, 0, 0]
    return vertical ? scr.height - (res[1] || 0) - (res[3] || 0)
                    : scr.width - (res[0] || 0) - (res[2] || 0)
  }

  // Hyprland's record of the reserved space doesn't update on its own, so
  // look again when a panel comes or goes (the dock's own popups aside).
  Connections {
    target: Hyprland
    enabled: root.shrinkToFit
    function onRawEvent(event) {
      var n = event ? String(event.name) : ""
      if (n === "monitoradded" || n === "configreloaded"
          || ((n === "openlayer" || n === "closelayer") && String(event.data).indexOf("omarchy-dock") !== 0))
        roomRefresh.restart()
    }
  }
  onEdgeChanged: roomRefresh.restart()
  Timer {
    id: roomRefresh
    interval: 300
    running: true
    onTriggered: Hyprland.refreshMonitors()
  }

  // Worked out from the items and settings alone, never from the laid-out
  // row, which depends on it. A gap held open by a drag isn't counted: icons
  // resizing under a drag would move its target.
  readonly property var fit: {
    var want = magnify ? magnifyAmount : 0
    var full = { slot: fullSlot, gap: fullGap, zoom: want }
    var screens = Quickshell.screens
    if (!shrinkToFit || screens.length === 0) return full
    var room = Infinity
    for (var i = 0; i < screens.length; i++) room = Math.min(room, screenRoom(screens[i]))
    room -= edgeGap * 2 + pad * 2
      + (vertical ? Border.top(dockBorder) + Border.bottom(dockBorder)
                  : Border.left(dockBorder) + Border.right(dockBorder))
    var list = displayItems
    var rules = 0
    for (var k = 0; k < list.length; k++)
      if (Util.isPlainObject(list[k]) && (list[k].spacer === true || list[k].__divider === true)) rules++
    var icons = list.length - rules
    // Magnified icons reach the size they would in a dock with room to
    // spare, however small they rest. The most the row then grows, in icons'
    // growth: half the bell either side of the one pointed at, and that one.
    // A row too short to fill the bell grows as a whole, so there the
    // magnified size comes down with the resting one.
    var bell = magnifySpread + 1
    var crowded = icons > bell
    var growing = want > 0 ? Math.min(icons, bell) : 0
    function gapAt(s) { return Math.round(fullGap * s / fullSlot) }
    function peakAt(s) { return (crowded ? fullSlot : s) * (1 + want) }
    function zoomAt(s) { return want > 0 ? peakAt(s) / s - 1 : 0 }
    function spareAt(s) {
      return room - icons * s - rules * ruleWidth - Math.max(0, list.length - 1) * gapAt(s)
    }
    function fits(s) { return spareAt(s) >= (peakAt(s) - s) * growing }

    if (fits(fullSlot)) return full
    // As small as they go: grow by what room there is.
    if (!fits(minSlot))
      return { slot: minSlot, gap: gapAt(minSlot),
               zoom: growing > 0 ? Math.min(zoomAt(minSlot), Math.max(0, spareAt(minSlot) / growing / minSlot)) : 0 }
    // The row only gets longer with the icon size, so halve the range until
    // the largest size that fits is left: eight steps at the very most.
    var lo = minSlot, hi = fullSlot
    while (hi - lo > 1) {
      var mid = (lo + hi) >> 1
      if (fits(mid)) lo = mid
      else hi = mid
    }
    return { slot: lo, gap: gapAt(lo), zoom: zoomAt(lo) }
  }

  // ---------------------------------------------------- automatic sizing
  //
  // Icon sets disagree about padding: a Papercraft icon fills ~82% of its
  // canvas, a vendor PNG often 100%, so at the same box size some apps look
  // a size up from their neighbors. With `autoSize` (default on) every
  // file icon is measured once — its painted bounding box against its
  // canvas, by scripts/icon-extent.sh — and scaled so the artwork itself
  // lands at `iconFill` of the box. An item's own `iconScale` still wins.
  readonly property bool autoSize: flag("autoSize", true)
  readonly property real iconFill: fraction("iconFill", 0.82)
  property var iconExtents: ({})      // path -> fill fraction (0 = unmeasurable)
  property var extentQueue: []

  function iconPath(url) {
    var s = String(url || "")
    if (s.indexOf("file://") !== 0) return ""
    s = s.slice(7)
    var q = s.indexOf("?")
    if (q >= 0) s = s.slice(0, q)
    try { return decodeURIComponent(s) } catch (e) { return s }
  }

  function opticalScale(url) {
    if (!autoSize) return 1.0
    var fill = iconExtents[iconPath(url)]
    if (!(fill > 0)) return 1.0
    return Math.max(0.7, Math.min(1.3, iconFill / fill))
  }

  function measureIcon(url) {
    var p = iconPath(url)
    if (!autoSize || p === "" || iconExtents[p] !== undefined || extentQueue.indexOf(p) >= 0) return
    extentQueue.push(p)
    Qt.callLater(flushExtents)
  }

  function flushExtents() {
    if (extentProc.running || extentQueue.length === 0) return
    extentProc.batch = extentQueue.slice()
    extentQueue = []
    extentProc.command = [pluginDir + "/scripts/icon-extent.sh"].concat(extentProc.batch)
    extentProc.running = true
  }

  Process {
    id: extentProc
    property var batch: []
    property var got: ({})
    stdout: SplitParser {
      onRead: function(line) {
        var tab = line.lastIndexOf("\t")
        if (tab > 0) extentProc.got[line.slice(0, tab)] = Number(line.slice(tab + 1))
      }
    }
    onStarted: got = ({})
    onExited: {
      var next = Object.assign({}, root.iconExtents)
      // Anything the script skipped is marked 0, so it isn't re-queued.
      for (var i = 0; i < batch.length; i++) next[batch[i]] = got[batch[i]] > 0 ? got[batch[i]] : 0
      root.iconExtents = next
      Qt.callLater(root.flushExtents)
    }
  }

  function emptyTrash() {
    Util.execArgv(["gio", "trash", "--empty"])
    trashFull = false
    trashCheck.restartSoon()
  }

  function hideFixed(kind) {
    var key = kind === "trash" ? "showTrash" : kind === "stack" ? "showStacks"
      : kind === "overview" ? "showOverview" : "showAppGrid"
    Util.execDetached(configCmd + " set " + key + " false")
  }

  // Whether the Trash holds anything, for the full/empty icon. Polled: the
  // folder may not exist yet, and a poll is one tiny `ls` every few seconds.
  Process {
    id: trashProc
    command: ["bash", "-c",
      'test -n "$(ls -A "${XDG_DATA_HOME:-$HOME/.local/share}/Trash/files" 2>/dev/null)"']
    onExited: function(code) { root.trashFull = code === 0 }
  }

  Timer {
    id: trashCheck
    running: root.showTrash
    interval: 3000
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!trashProc.running) trashProc.running = true
    function restartSoon() { if (running) restart(); else start() }
  }
  readonly property bool hotspotFullWidth: flag("hotspotFullWidth", false)
  readonly property int hotspotHeight: Math.max(1, Style.space(num("hotspotHeight", 2)))
  readonly property int revealDelay: Math.round(num("revealDelay", 90))
  readonly property int hideDelay: Math.round(num("hideDelay", 350))

  // Turning the border off has to go through the spec rather than just
  // hiding it: the card's width and height are measured from the border
  // widths, so a hidden-but-present border would leave a gap where it was.
  // Glass gets a thin light rim instead of the theme's border: the edge of
  // a clear pane catching the light.
  readonly property var dockBorder: !flag("border", true) ? Border.none()
    : Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Math.max(1, Style.space(2)))
  readonly property var tipBorder: Border.surfaceSpec("tooltip", "border", Commons.Color.tooltip.border, Math.max(1, Style.space(1)))

  // A cell's extent along the main axis.
  function cellSize(item) {
    return Util.isPlainObject(item) && (item.spacer === true || item.__divider === true)
      ? root.ruleWidth : root.slot
  }

  readonly property int contentLength: {
    var total = 0
    var list = displayItems
    for (var i = 0; i < list.length; i++) total += cellSize(list[i])
    return total + Math.max(0, list.length - 1) * gap + (gapIndex >= 0 ? slot + gap : 0)
  }

  // Content-sized card. `cardMain` runs along the edge, `cardCross` out
  // from it; cardWidth/cardHeight are the on-screen dimensions those become
  // for the current edge. With `fullWidth` the card stretches along the
  // whole edge instead — computed per window, since monitors differ — and
  // cardMain becomes its floor.
  readonly property bool fullWidth: flag("fullWidth", false)
  readonly property int cardMain: Math.round(
    (vertical ? Border.top(dockBorder) : Border.left(dockBorder)) + pad + contentLength + pad
    + (vertical ? Border.bottom(dockBorder) : Border.right(dockBorder)))
  readonly property int cardCross: Math.round(
    (vertical ? Border.left(dockBorder) : Border.top(dockBorder)) + pad + slot + pad
    + (vertical ? Border.right(dockBorder) : Border.bottom(dockBorder)))
  readonly property int cardWidth: vertical ? cardCross : cardMain
  readonly property int cardHeight: vertical ? cardMain : cardCross

  // The label pill sits in a band on the inward side of the card. The band
  // is part of the window so tooltips are never clipped, but it stays
  // outside the input mask so it cannot swallow clicks meant for the
  // desktop. Beside a vertical dock the band has to be wide enough for the
  // text itself, not just one line tall.
  readonly property int labelHeight: Math.round(Style.font.bodySmall + Style.spacing.sm * 2 + Style.space(2))
  readonly property int labelBand: !labels ? 0
    : vertical ? Style.space(220) + Style.spacing.sm
               : labelHeight + Style.spacing.sm

  // Gap between card and screen edge. The window still reaches the edge —
  // the strip between card and edge is live hover area, so sliding the
  // pointer off the outer side of the dock does not drop the reveal. Left
  // unset it tracks the theme's edge gap; set it to 0 to sit flush.
  readonly property int edgeGap: root.config.edgeGap !== undefined
    ? Style.space(num0("edgeGap", 0))
    : Math.max(Style.gapsOut, Style.space(4))

  // Window extents. Cross: edge strip + card + label band. Main: the card
  // plus slack for a label centered on an end icon to spill into (a vertical
  // dock's labels sit beside the card, so it needs none).
  readonly property int windowCross: innerBand + cardCross + edgeGap
  readonly property int windowMain: cardMain + (labels && !vertical ? Style.space(240) : 0) + zoomMaxExtra * 2
  // Everything inward of the card: room for magnified icons, then labels
  // (which a bouncing icon shares).
  readonly property int bounceHeight: launchBounce || attentionBounce ? Math.round(slot * 0.4) : 0
  readonly property int innerBand: Math.max(labelBand, Math.ceil(bounceHeight * (1 + (magnify ? zoomAmount : 0)))) + zoomCross
  readonly property int windowWidth: vertical ? windowCross : windowMain
  readonly property int windowHeight: vertical ? windowMain : windowCross

  // Where along the cross axis, in window coordinates, the card's edge
  // strip and the card itself begin.
  readonly property int hitCross: edgeFirst ? 0 : innerBand
  // The popup surface, not the raw palette background: a theme that tints its
  // popups should tint the dock the same way.
  readonly property color shelfColor: glass ? glassColor
    : Util.alpha(Commons.Color.popups.background, backgroundOpacity)
  readonly property int cardCrossPos: edgeFirst ? edgeGap : innerBand
  // The inward face of the card: where popups and labels hang off.
  readonly property int cardInnerFace: edgeFirst ? edgeGap + cardCross : innerBand

  // Popups (menu, window stack) hang off the card's inward face, centered on
  // the icon along the edge. Gravity is the direction the popup grows in
  // from its 1×1 anchor point; the point sits a small gap inward of the
  // card, in the label band, and is clamped so the popup stays inside the
  // dock window along the edge (the anchor rect must lie within the parent
  // surface — Hyprland misplaces out-of-bounds anchors).
  readonly property int popupGravity: edge === "bottom" ? (Edges.Top | Edges.Right)
                                    : edge === "top"    ? (Edges.Bottom | Edges.Right)
                                    : edge === "left"   ? (Edges.Right | Edges.Bottom)
                                    :                     (Edges.Left | Edges.Bottom)

  function popupAnchorPoint(target, window, popupW, popupH) {
    var center = cellBaseCenter(target)
    var gapIn = Style.spacing.sm
    var across = edgeFirst ? cardInnerFace + gapIn : cardInnerFace - gapIn
    if (vertical) {
      var y = Math.round(center - popupH / 2)
      y = Math.max(0, Math.min(y, window.height - popupH))
      return { x: across, y: y }
    }
    var x = Math.round(center - popupW / 2)
    x = Math.max(0, Math.min(x, window.width - popupW))
    return { x: x, y: across }
  }

  // The height a popup above a bottom dock has on `scr`, clear of what the
  // bar and other panels reserve.
  function popupRoomAbove(scr) {
    var m = Hyprland.monitorFor(scr)
    var res = m && m.lastIpcObject && m.lastIpcObject.reserved || [0, 0, 0, 0]
    return scr.height - (res[1] || 0) - (res[3] || 0) - edgeGap - cardCross - Style.spacing.sm
  }

  // Main-axis offset of a card of the given length inside a window of the
  // given length, per `align`. Center is the layer-shell default placement
  // of the window itself; start/end anchor the window to that side and put
  // the card flush with it.
  function cardMainOffset(winLen, cardLen) {
    if (align === "start") return 0
    if (align === "end") return Math.max(0, winLen - cardLen)
    return Math.round((winLen - cardLen) / 2)
  }

  // ---------------------------------------------------------- reveal state

  // Hover is tallied rather than assigned: moving between the hotspot and
  // the dock, or between monitors, can deliver the enter before the leave,
  // and a plain assignment would strand the dock closed.
  property int hotspotHovers: 0
  property int dockHovers: 0
  property string activeScreen: ""
  property bool revealed: false

  property string hoveredLabel: ""
  // Which output the hovered icon is on. The dock windows are Variants
  // delegates sharing this root, so without it a hover on one monitor
  // draws the label pill on every visible dock at once.
  property string hoveredScreen: ""
  // Main-axis center of the hovered icon, in window coordinates.
  property real hoveredCenter: 0
  readonly property bool wantOpen: active && (hotspotHovers > 0 || dockHovers > 0 || dndActive)

  // True when the named output's active workspace holds no windows.
  // `toplevels` tracks live windows, so a binding on this flips the moment
  // the last window closes or the first one opens.
  function screenEmpty(name) {
    var monitors = Hyprland.monitors.values || []
    for (var i = 0; i < monitors.length; i++) {
      if (String(monitors[i].name || "") !== name) continue
      var ws = monitors[i].activeWorkspace
      if (!ws || !ws.toplevels) return false
      return (ws.toplevels.values || []).length === 0
    }
    return false
  }

  // ------------------------------------------------------------ intellihide

  // The docked card's rectangle, in the screen's own logical coordinates,
  // for a dock window on `scr` whose card is `cardLen` long and sits
  // `cardOffset` into a window `winMain` long. Space reserved by other
  // panels (the bar) on a monitor pushes the dock inward, as layer-shell
  // does, so it is taken from Hyprland's monitor record.
  function dockRect(scr, monitor, winMain, cardLen, cardOffset) {
    var ipc = monitor && monitor.lastIpcObject ? monitor.lastIpcObject : null
    var res = ipc && ipc.reserved ? ipc.reserved : [0, 0, 0, 0]
    var rl = res[0] || 0, rt = res[1] || 0, rr = res[2] || 0, rb = res[3] || 0
    var sw = scr.width, sh = scr.height
    var startRes = vertical ? rt : rl
    var endRes = vertical ? rb : rr
    var mainLen = vertical ? sh : sw
    var sideGap = (fullWidth || align === "center") ? 0 : edgeGap
    var winStart = fullWidth ? startRes
      : align === "start" ? startRes + sideGap
      : align === "end" ? mainLen - endRes - sideGap - winMain
      : startRes + Math.round((mainLen - startRes - endRes - winMain) / 2)
    var m0 = winStart + cardOffset
    var c0 = edge === "bottom" ? sh - rb - edgeGap - cardCross
           : edge === "top"    ? rt + edgeGap
           : edge === "left"   ? rl + edgeGap
           :                     sw - rr - edgeGap - cardCross
    return vertical ? { x: c0, y: m0, w: cardCross, h: cardLen }
                    : { x: m0, y: c0, w: cardLen, h: cardCross }
  }

  // Whether any window on the monitor's visible workspace (or the special
  // workspace open over it) overlaps `rect`. Reads each toplevel's
  // lastIpcObject, so the binding re-evaluates as Hyprland refreshes them.
  function windowsOverlap(scr, monitor, rect) {
    if (!monitor) return false
    var ws = monitor.activeWorkspace
    var ipc = monitor.lastIpcObject || {}
    var special = ipc.specialWorkspace && ipc.specialWorkspace.name ? String(ipc.specialWorkspace.name) : ""
    var tops = Hyprland.toplevels.values || []
    for (var i = 0; i < tops.length; i++) {
      var t = tops[i]
      if (!t.workspace) continue
      var onActive = ws && t.workspace === ws
      var onSpecial = special !== "" && String(t.workspace.name) === special
      if (!onActive && !onSpecial) continue
      var w = t.lastIpcObject
      if (!w || !w.at || !w.size || w.hidden || w.mapped === false) continue
      var x = w.at[0] - scr.x, y = w.at[1] - scr.y
      if (x < rect.x + rect.w && x + w.size[0] > rect.x
          && y < rect.y + rect.h && y + w.size[1] > rect.y) return true
    }
    return false
  }

  // Omarchy minimizes to the special workspace "minimized", and only
  // omarchy.dock (disabled here) knows to move a window back out. Focusing a
  // minimized window any other way — this dock's activate(), an app raising
  // itself, a shell restart — opens that whole workspace as a tiled overlay.
  // Whenever it opens, restore the focused window and close it again.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || String(event.name) !== "activespecial") return
      var data = String(event.data || "")
      var comma = data.indexOf(",")
      if (comma < 0 || data.slice(0, comma) !== "special:minimized") return
      if (root.pluginDir === "") return
      Util.execArgv([root.pluginDir + "/scripts/restore-minimized.sh", data.slice(comma + 1)])
    }
  }

  // Hyprland reports no event for a window being dragged or resized, and its
  // toplevel records don't follow geometry on their own. Refresh on the
  // events that move windows around, and poll lightly while intellihide is
  // on so a floating window dragged over the dock is noticed.
  Connections {
    target: Hyprland
    enabled: root.intellihide
    function onRawEvent(event) {
      var n = event ? String(event.name) : ""
      if (n === "openwindow" || n === "closewindow" || n === "movewindow"
          || n === "movewindowv2" || n === "changefloatingmode" || n === "fullscreen"
          || n === "workspace" || n === "workspacev2" || n === "activespecial"
          || n === "focusedmon" || n === "monitoradded" || n === "monitorremoved") {
        intellihideRefresh.restart()
      }
    }
  }

  Timer {
    id: intellihideRefresh
    interval: 30
    onTriggered: {
      Hyprland.refreshMonitors()
      Hyprland.refreshToplevels()
    }
  }

  Timer {
    running: root.intellihide && root.active
    interval: 400
    repeat: true
    triggeredOnStart: true
    onTriggered: Hyprland.refreshToplevels()
  }

  // Which monitor the dock belongs to right now. Hovering an edge names it
  // outright; a summon over IPC has no pointer to go on, so it falls back to
  // the focused monitor.
  readonly property string targetScreen: {
    if (root.activeScreen !== "") return root.activeScreen
    var focused = Hyprland.focusedMonitor
    return focused ? String(focused.name || "") : ""
  }

  // Held open by IPC rather than by the pointer. Parking is animated, so a
  // hover-loss from a previous hide can land *after* a summon and take the
  // dock straight back down; the hold outlives that stray event.
  property bool held: false

  onWantOpenChanged: {
    if (wantOpen) {
      // A real hover supersedes an IPC hold, so moving away closes it
      // normally — but not a popup hold. Clearing that here is what hid
      // the dock the moment the pointer left the card for the menu.
      if (!root.popupOpen) held = false
      hideTimer.stop()
      revealTimer.restart()
    } else {
      revealTimer.stop()
      hideTimer.restart()
    }
  }

  onRevealedChanged: {
    if (revealed) evaluateConditions()
    else {
      hoveredLabel = ""
      hoveredScreen = ""
      // The popups anchor to the dock; a dock that hides from under them
      // (hideOnLaunch via another item, IPC hide, settings opening) would
      // leave them floating over bare desktop. Hiding closes them, on
      // every hide path, because this is the hide path.
      contextMenu.close()
      windowStack.close()
    }
  }

  Timer {
    id: revealTimer
    interval: root.revealDelay
    onTriggered: root.revealed = true
  }

  Timer {
    id: hideTimer
    interval: root.hideDelay
    onTriggered: if (!root.held) root.revealed = false
  }

  function close() {
    revealTimer.stop()
    hideTimer.stop()
    held = false
    revealed = false
  }

  // Which slot a point on the card lands on, or -2 for the dock's own
  // background — a gap between icons, a divider, or the padding.
  function hitAt(card, row, cardX, cardY) {
    var inRow = row.mapFromItem(card, cardX, cardY)
    var hit = row.childAt(inRow.x, inRow.y)
    return (hit && hit.index !== undefined && hit.index >= 0 && !hit.isRule) ? hit.index : -2
  }

  // The settings GUI lives behind a Loader so the dock's startup cost
  // doesn't grow — it only instantiates on first open. (It can't be a
  // second manifest entry point: the shell loads exactly one per plugin,
  // and `panel` outranks `overlay`.) The gum TUI stays available as
  // `omarchy-hangar-config` in a terminal — same plumbing, SSH-friendly.
  Loader {
    id: settingsLoader
    active: false
    sourceComponent: SettingsPanel { dock: root }
  }

  // Settings takes over from any popup and keeps the dock revealed for as
  // long as it's up, so edits land on a bar you can see.
  function openSettings() {
    contextMenu.close()
    windowStack.close()
    settingsLoader.active = true
    if (settingsLoader.item) settingsLoader.item.open()
    holdForPopup()
    revealed = true
  }

  function settingsReleased() { releasePopup() }

  function open() {
    revealTimer.stop()
    hideTimer.stop()
    held = true
    revealed = true
  }

  // Lets a keybinding summon the dock without reaching for the edge, and
  // makes the reveal state inspectable when something misbehaves.
  //   omarchy-shell thecalamityjoe87.hangar toggle
  IpcHandler {
    target: "thecalamityjoe87.hangar"

    function show(): string { root.open(); return "ok" }
    function hide(): string { root.close(); return "ok" }

    // How omarchy-hangar-config saves: it hands over the whole new entry and
    // the shell's own settings writer (updateEntryInline, scoped to this
    // plugin's id) puts it into the shell's config and writes shell.json,
    // the same path the built-in panels use. The shell is then the only
    // process writing that file while it runs, so a dock edit can't clobber
    // a change the shell made, or the other way round.
    //   ping       -> "ok" once this handler is up
    //   saveEntry  -> "ok" | "unchanged" | "error: ..."
    function ping(): string { return "ok" }
    function saveEntry(entryJson: string): string {
      var entry
      try {
        entry = JSON.parse(entryJson)
      } catch (e) {
        return "error: not valid JSON"
      }
      if (!Util.isPlainObject(entry)) return "error: not a JSON object"
      if (!root.shell || typeof root.shell.updateEntryInline !== "function")
        return "error: this shell has no settings writer"
      entry.id = root.pluginId
      if (root.shell.updateEntryInline(root.pluginId, entry)) return "ok"
      return Object.keys(root.config).length ? "unchanged" : "error: no entry for " + root.pluginId
    }
    function toggle(): string { if (root.revealed) root.close(); else root.open(); return "ok" }
    // Fire a dock slot without the pointer, so a keybinding can reach one.
    // Slots are 1-based and count spacers, matching the items[] order.
    function launch(slot: string): string {
      var i = Math.round(Number(slot)) - 1
      if (!(i >= 0 && i < root.items.length)) return "no such slot"
      var item = root.items[i]
      root.activate(item, root.desktopEntry(item))
      return "ok"
    }

    // Drag a display slot (1-based) by (dx, dy) from its center, in steps as
    // the pointer would; `dragEnd` lets go.
    function drag(slot: string, dx: string, dy: string): string {
      var i = Math.round(Number(slot)) - 1
      var cell = i >= 0 && i < root.displayItems.length ? root.cellAt(i) : null
      if (!cell) return "no such slot"
      var c = root.vertical ? { x: root.cardCrossPos + root.cardCross / 2, y: cell.hostWindow.rowBase + root.cellPos[i] + cell.height / 2 }
                            : { x: cell.hostWindow.rowBase + root.cellPos[i] + cell.width / 2, y: root.cardCrossPos + root.cardCross / 2 }
      if (!root.dragging) {
        root.testGrab = c
        root.beginDrag(cell, c.x, c.y)
      }
      root.updateDrag(cell, root.testGrab.x + Number(dx), root.testGrab.y + Number(dy))
      return dragGhost.mode || "on dock"
    }
    function dragEnd(): string { root.endDrag(); return dragGhost.mode || "done" }

    // A file drag over the dock without the pointer: at `m` px along the
    // row from its start; `dndDrop` lets go, `dndLeave` moves away.
    function dndOver(url: string, m: string): string {
      if (!root.dndOverDock) {
        root.dndOverDock = true
        root.probeFolders([url])
      }
      var kind = root.dndMove(Number(m), root.activeScreen || String(Quickshell.screens[0].name))
      return JSON.stringify({ kind: kind, gap: root.stackGap, start: root.flowStart(root.stackStart), pitch: root.slot + root.gap })
    }
    function dndDrop(url: string): string { return root.dndDrop([url]) || "nothing" }
    function dndLeave(): string { root.dndLeave(); return "ok" }

    // Carry an app out of the grid to a point on the screen without the
    // pointer; `gridDrop` lets go there, `gridCancel` gives up.
    function gridDrag(id: string, x: string, y: string): string {
      if (!appGrid.opened) return "grid is closed"
      var entry = appGrid.apps.find(function (e) { return String(e.id) === id })
      if (!entry) return "no such app"
      appGrid.dragTo(entry, Qt.point(Number(x), Number(y)))
      return JSON.stringify({ gap: root.pinGap, already: root.pinnedAlready })
    }
    function gridDrop(): string { appGrid.dropDrag(); return root.pinPending ? "pinning" : "nothing" }
    function gridCancel(): string { appGrid.close(); return "ok" }

    // Drop a file URL on a display slot (1-based, counting rules) without
    // the pointer.
    function drop(slot: string, url: string): string {
      var i = Math.round(Number(slot)) - 1
      if (!(i >= 0 && i < root.displayItems.length)) return "no such slot"
      return root.dropOn(i, [url]) ? "ok" : "refused"
    }

    function settings(): string { root.openSettings(); return "ok" }

    // Open the context menu on a display slot (1-based, counting rules),
    // so a test or keybinding can reach it without the pointer.
    function menu(slot: string): string {
      var i = Math.round(Number(slot)) - 1
      if (!(i >= 0 && i < root.displayItems.length)) return "no such slot"
      var cell = root.cellAt(i)
      if (!cell) return "no cell"
      root.open()
      root.openMenu(cell)
      return "ok"
    }

    function menuClose(): string { contextMenu.close(); return "ok" }

    // Tap a row of the open menu by 0-based index (separators count), so a
    // test can drive the picker without the pointer. `state` lists labels.
    function menuRun(row: string): string {
      if (!contextMenu.open) return "menu closed"
      var i = Math.round(Number(row))
      var rows = contextMenu.rows
      if (!(i >= 0 && i < rows.length)) return "no such row"
      if (rows[i].kind === "sep") return "separator"
      contextMenu.run(rows[i])
      return "ok"
    }

    // Drive the click-and-hold sweep without a pointer: a point in the
    // anchor window's coordinates (state.menuRect says where the menu is),
    // then the release. Returns the highlighted row, or -1.
    function menuSweep(x: string, y: string): string {
      if (!contextMenu.open || !contextMenu.anchorCell) return "menu closed"
      var cell = contextMenu.anchorCell
      root.menuSweep(cell, cell.QsWindow.window, Number(x), Number(y))
      return String(contextMenu.sweepRow)
    }

    function menuSweepRelease(): string {
      if (!contextMenu.open || !contextMenu.anchorCell) return "menu closed"
      root.menuSweepRelease(contextMenu.anchorCell)
      return "ok"
    }

    // Same pointer-free access for the window stack.
    function stack(slot: string): string {
      var i = Math.round(Number(slot)) - 1
      if (!(i >= 0 && i < root.displayItems.length)) return "no such slot"
      var cell = root.cellAt(i)
      if (!cell) return "no cell"
      if (root.windowsFor(root.displayItems[i]).length < 1) return "not running"
      root.open()
      root.openStack(cell)
      return "ok"
    }

    function stackClose(): string { windowStack.close(); return "ok" }
    // The app grid, for the Omarchy menu's Apps item and a keybinding.
    function apps(): string { appGrid.toggle(); return "ok" }

    // Toggle folder stack <n> (0-based among the stacks shown).
    function folder(n: string): string {
      var want = parseInt(n, 10) || 0
      for (var i = 0; i < root.displayItems.length; i++) {
        var it = root.displayItems[i]
        if (!it || it.__fixed !== "stack" || want-- > 0) continue
        var cell = root.cellAt(i)
        if (!cell) return "no cell"
        root.open()
        root.toggleFolderStack(cell)
        return "ok"
      }
      return "no such stack"
    }
    function folderClose(): string { folderStack.close(); return "ok" }

    // Magnify as if the pointer were `at` px along the resting row of the
    // target screen's dock ("off" lets go) — for checking the zoom without
    // a pointer.
    function zoomAt(at: string): string {
      if (at === "off") { root.zoomHover = false; return "ok" }
      root.zoomScreen = root.targetScreen || root.activeScreen
      root.zoomPointer = Number(at) || 0
      root.zoomHover = true
      return "ok"
    }

    function settingsClose(): string {
      if (settingsLoader.item) settingsLoader.item.close()
      return "ok"
    }

    // Select an item (0-based, items[] order) in the open settings panel.
    function settingsSelect(index: string): string {
      var p = settingsLoader.item
      if (!p || !p.opened) return "not open"
      var i = Math.round(Number(index))
      if (!(i >= 0 && i < root.items.length)) return "no such item"
      p.select(i)
      return "ok"
    }

    // Drive the glyph picker headlessly: it is behind a hover-and-click
    // path the synthetic cursor can't reach on a layer surface.
    function settingsGlyphs(): string {
      var p = settingsLoader.item
      if (!p || !p.opened) return "not open"
      p.openGlyphPicker()
      return "ok"
    }

    function settingsGlyphSearch(text: string): string {
      var p = settingsLoader.item
      if (!p || p.picker !== "glyphs") return "no glyph picker"
      p.glyphQuery = String(text).toLowerCase()
      if (p.glyphQuery !== "" && p.glyphCat === "popular") p.glyphCat = "all"
      return String(p.glyphView.length)
    }

    function settingsGlyphCat(id: string): string {
      var p = settingsLoader.item
      if (!p || p.picker !== "glyphs") return "no glyph picker"
      p.glyphCat = String(id)
      return String(p.glyphView.length)
    }

    // Switch the settings tab: "items", "appearance" or "behavior"
    // ("dock" still means appearance).
    function settingsTab(tab: string): string {
      var p = settingsLoader.item
      if (!p || !p.opened) return "not open"
      var t = String(tab) === "dock" ? "appearance" : String(tab)
      if (t !== "items" && t !== "appearance" && t !== "behavior") return "unknown tab"
      p.flush()
      p.dockPage = t !== "items"
      if (t !== "items") p.dockTab = t
      return "ok"
    }

    // Open the app picker, as the Add an app button does.
    function settingsApps(query: string): string {
      var p = settingsLoader.item
      if (!p || !p.opened) return "not open"
      p.openAppPicker("add")
      p.appQuery = String(query)
      return String(p.appView.length)
    }

    // Drive the write queue headlessly: a dock setting (JSON value, "null"
    // resets), and moving the selected item by a signed step.
    function settingsSet(key: string, value: string): string {
      var p = settingsLoader.item
      if (!p || !p.opened) return "not open"
      p.setDock(String(key), JSON.parse(String(value)))
      return "queued"
    }

    function settingsMove(delta: string): string {
      var p = settingsLoader.item
      if (!p || !p.opened) return "not open"
      p.moveSelected(Math.round(Number(delta)))
      return String(p.selIndex)
    }

    function settingsState(): string {
      var p = settingsLoader.item
      if (!p) return "not loaded"
      return JSON.stringify({ opened: p.opened, sel: p.selIndex, dirty: p.dirty,
                              glyphs: p.glyphList.length, apps: p.appEntries.length,
                              picker: p.picker, glyphCat: p.glyphCat,
                              glyphQuery: p.glyphQuery, queued: p.queue.length,
                              writing: p.writerBusy, error: p.errorText,
                              glyphShown: p.picker === "glyphs" ? p.glyphView.length : 0 })
    }

    function state(): string {
      return JSON.stringify({
        active: root.active,
        items: root.items.length,
        shown: root.shownItems.length,
        display: root.displayItems.length,
        displayRev: root.displayRev,
        cellCount: cellModel.count,
        cellCreated: root.cellCreated,
        slot: root.slot,
        fullSlot: root.fullSlot,
        zoomAmount: root.zoomAmount,
        overview: { shown: root.showOverview, plugin: root.overviewPlugin, missing: root.overviewMissing, exec: root.overviewExec },
        menuOpen: contextMenu.open,
        launching: root.launches.map(function (l) { return l.ids[0] || l.exec }),
        badges: root.badges,
        minimized: root.minimizedItems.map(function (it) { return it.address }),
        dropTargets: root.displayItems.map(function (it, i) { return root.dropKind(i) }),
        folderOpen: folderStack.open,
        zoomHover: root.zoomHover,
        zoomLevel: root.zoomLevel,
        zoomPointer: root.zoomPointer,
        zoomScreen: root.zoomScreen,
        zoomPeak: root.zoom.peak,
        dockHovers: root.dockHovers,
        folderView: folderStack.view,
        folderVisible: folderStack.visible,
        folderFiles: folderStack.files.length,
        revealed: root.revealed,
        menuRows: contextMenu.rows.length,
        menuChoosing: contextMenu.choosing,
        menuCanChoose: contextMenu.canChooseClick,
        menuItemIndex: contextMenu.item ? root.items.indexOf(contextMenu.item) : -1,
        menuLabels: contextMenu.rows.map(function (r) { return r.kind === "sep" ? "—" : r.kind === "head" ? "# " + r.label : (r.glyph + " " + r.label) }),
        menuSweepRow: contextMenu.sweepRow,
        menuRect: contextMenu.anchorCell ? contextMenu.rectInWindow(contextMenu.anchorCell.QsWindow.window) : null,
        showRunning: root.showRunning,
        runningIndicator: root.runningIndicator,
        icons: root.displayItems.map(function (it) {
          if (!Util.isPlainObject(it) || it.spacer === true || it.__divider === true) return null
          var src = root.itemIcon(it, it.__running === true ? (it.__entry || null) : root.desktopEntry(it))
          return { src: src, fill: root.iconExtents[root.iconPath(src)], scale: root.opticalScale(src) }
        }),
        running: (function() {
          var out = []
          var ex = running.extras
          for (var i = 0; i < ex.length; i++)
            out.push(ex[i].appId + ":" + root.windowsFor(ex[i]).length)
          return out
        })(),
        pinnedRunning: (function() {
          var out = []
          for (var i = 0; i < root.items.length; i++) {
            var n = root.windowsFor(root.items[i]).length
            if (n > 0) out.push(root.itemLabel(root.items[i], root.desktopEntry(root.items[i])) + ":" + n)
          }
          return out
        })(),
        conditions: root.conditionResults,
        revealed: root.revealed,
        hotspotHovers: root.hotspotHovers,
        dockHovers: root.dockHovers,
        activeScreen: root.activeScreen,
        targetScreen: root.targetScreen,
        showWhenEmpty: root.showWhenEmpty,
        stackDelay: root.stackDelay,
        border: root.flag("border", true),
        edge: root.edge,
        align: root.align,
        vertical: root.vertical,
        fullWidth: root.fullWidth,
        edgeGap: root.edgeGap,
        cardWidth: root.cardWidth,
        cardHeight: root.cardHeight,
        tiles: root.tiles,
        tileStyle: root.tileStyle,
        tileOpacity: root.tileOpacity,
        tileRadius: root.tileRadiusPx,
        cardRadius: root.cardRadius,
        concentricRadius: root.concentricRadius,
        backgroundOpacity: root.backgroundOpacity,
        iconOpacity: root.iconOpacity,
        intellihide: root.intellihide,
        intelliOverlap: (function() {
          var out = {}
          var screens = Quickshell.screens || []
          for (var i = 0; i < screens.length; i++) {
            var s = screens[i], m = Hyprland.monitorFor(s)
            var rect = root.dockRect(s, m, root.windowMain, root.cardMain, root.cardMainOffset(root.windowMain, root.cardMain))
            out[String(s.name || "")] = { rect: rect, overlapped: root.windowsOverlap(s, m, rect) }
          }
          return out
        })(),
        emptyScreens: (function() {
          var out = []
          var screens = Quickshell.screens || []
          for (var i = 0; i < screens.length; i++) {
            var n = String(screens[i].name || "")
            if (root.screenEmpty(n)) out.push(n)
          }
          return out
        })()
      })
    }
  }

  // ------------------------------------------------------------ item model

  // Desktop id -> entry. Built once per change to the installed apps rather
  // than scanned per lookup: window matching asks for every item's entry on
  // every focus change.
  readonly property var entryIndex: {
    var out = {}
    var values = (DesktopEntries.applications && DesktopEntries.applications.values) || []
    for (var i = 0; i < values.length; i++) {
      var entry = values[i]
      if (entry) out[String(entry.id || "").replace(/\.desktop$/, "")] = entry
    }
    return out
  }

  function desktopEntry(item) {
    if (!Util.isPlainObject(item)) return null
    var want = String(item.desktop || "").replace(/\.desktop$/, "")
    if (!want) return null
    return entryIndex[want] || null
  }

  // The app's own name for the item — explicit `label`, else the entry's
  // Name. What the menu calls the plain launch ("Open Remote Desktop").
  function appLabel(item, entry) {
    if (!Util.isPlainObject(item)) return ""
    if (item.label) return String(item.label)
    if (entry && entry.name) return String(entry.name)
    if (item.desktop) return String(item.desktop)
    return ""
  }

  // What the hover label shows. An explicit `label` always wins; otherwise
  // an item whose click runs a Desktop Action is named after that action
  // ("Work PC", not "Remote Desktop"), so the label says what a click does.
  function itemLabel(item, entry) {
    if (!Util.isPlainObject(item)) return ""
    if (item.label) return String(item.label)
    var action = root.defaultAction(item, entry)
    if (action && action.name) return String(action.name)
    return root.appLabel(item, entry)
  }

  function itemIcon(item, entry) {
    var name = Util.isPlainObject(item) && item.icon
      ? String(item.icon)
      : (entry && entry.icon ? String(entry.icon) : "")
    var file = name.charAt(0) === "/" ? "" : root.iconFiles[name]
    if (file) return Util.fileUrl(file) + (root.iconSetRev ? "?rev=" + encodeURIComponent(root.iconSetRev) : "")
    // AppLibrary's lookup indexes app/device icons by name and re-scans as
    // packages land, so it resolves names Qt's themed lookup misses.
    var library = root.shell ? root.shell.appLibrary : null
    if (library) return library.iconSource(name)
    if (name.charAt(0) === "/") return Util.fileUrl(name)
    return Quickshell.iconPath(name || "application-x-executable", true)
  }

  function activate(item, entry) {
    if (!Util.isPlainObject(item)) return
    if (item.__fixed === "apps" && !item.exec) {
      if (root.flag("hideOnLaunch", true)) root.close()
      appGrid.toggle()
      return
    }
    if (item.__fixed === "overview" && !item.exec) return
    if (item.__fixed === "window") {
      if (root.flag("hideOnLaunch", true)) root.close()
      root.focusWindow(root.toplevelAt(item.address))
      return
    }

    // An item pointed at one of its app's Desktop Actions (`"action"`) is a
    // shortcut to that action: a click always runs it, running windows or
    // not — an RDP launcher's "Work PC" must connect to Work PC even while
    // "Work VM" is up. Focus is still one hover (the stack) or right-click
    // away.
    var action = root.defaultAction(item, entry)
    if (action) {
      runDesktopAction(entry, action)
      return
    }

    // Anything with a live window focuses it — most-recently-used first, a
    // minimized one only when the app has no other (as on macOS),
    // wherever its workspace is — rather than launching a duplicate. A
    // second copy is one right-click away; a lost window never is.
    var wins = root.windowsFor(item)
    if (wins.length > 0) {
      if (root.flag("hideOnLaunch", true)) root.close()
      // `clickToMinimize`: a click on the app already in focus minimizes it,
      // the way Omarchy's titlebar button and Super+M do.
      var win = wins.filter(function (w) { return !root.isMinimized(w) })[0] || wins[0]
      if (root.clickToMinimize && root.isFocused(win) && root.minimizeToplevel(win)) return
      root.focusWindow(win)
      return
    }

    launchNew(item, entry)
  }

  // The plain launch path — v1's activate — through the shell's own
  // launcher (uwsm-app + gtk-launch, with its "Launching…" feedback), so a
  // dock launch behaves exactly like one from the app menu: Terminal=
  // entries get a terminal, DBus-activatable apps get activated.
  function launchNew(item, entry) {
    if (!Util.isPlainObject(item)) return
    noteLaunch(item, entry)
    if (root.flag("hideOnLaunch", true)) root.close()

    if (item.exec) {
      Util.execDetached(String(item.exec))
      return
    }
    if (entry && root.shell && root.shell.appLibrary) {
      root.shell.appLibrary.launch(entry.id, entry.name)
      return
    }
    if (item.desktop) {
      var id = String(item.desktop).replace(/\.desktop$/, "")
      Util.execDetached("uwsm-app -- gtk-launch " + Util.shellQuote(id + ".desktop"))
    }
  }

  // The context menu's New Window. Activating a DBus-activatable app that
  // is already running only raises it, so an entry that ships a new-window
  // desktop action (Files, Text Editor, browsers…) runs that action's
  // command instead — the same thing a jump list does. Anything else
  // launches plainly.
  function launchNewWindow(item, entry) {
    var action = root.newWindowAction(entry)
    if (!action) {
      launchNew(item, entry)
      return
    }
    runDesktopAction(entry, action)
  }

  // Run one of an entry's Desktop Actions the way gtk-launch would run the
  // entry itself: through uwsm-app, in the entry's working directory.
  function runDesktopAction(entry, action) {
    if (!action || !action.command || action.command.length < 1) return
    if (entry) noteLaunch({ desktop: String(entry.id) }, entry)
    if (root.flag("hideOnLaunch", true)) root.close()
    var argv = ["uwsm-app", "--"]
    for (var i = 0; i < action.command.length; i++) argv.push(String(action.command[i]))
    var spec = { command: argv }
    if (entry && entry.workingDirectory) spec.workingDirectory = String(entry.workingDirectory)
    Quickshell.execDetached(spec)
  }

  function isNewWindowAction(action) {
    var id = String(action && action.id || "").toLowerCase().replace(/_/g, "-")
    return id === "new-window" || id === "newwindow"
  }

  // The entry's runnable Desktop Actions — the freedesktop jump list
  // ("Additional applications actions"). Only for entries that can run
  // outside a terminal: actions inherit Terminal=, and gtk-launch is the
  // only path here that honors it.
  function desktopActions(entry) {
    if (!entry || entry.runInTerminal || !entry.actions) return []
    var out = []
    var list = entry.actions
    for (var i = 0; i < list.length; i++) {
      var a = list[i]
      if (!a || !a.command || a.command.length < 1) continue
      out.push(a)
    }
    return out
  }

  // The new-window action, if the entry ships one; the context menu's New
  // Window row runs it instead of a plain launch.
  function newWindowAction(entry) {
    var list = root.desktopActions(entry)
    for (var i = 0; i < list.length; i++)
      if (root.isNewWindowAction(list[i])) return list[i]
    return null
  }

  // Every other action, for the menu's app-specific section.
  function menuActions(entry) {
    return root.desktopActions(entry).filter(function (a) { return !root.isNewWindowAction(a) })
  }

  // The action an item's `"action": "<id>"` names, if the entry still ships
  // it. A stale id (the app rewrote its .desktop file) falls back to the
  // plain click, silently — a dock icon should never go dead.
  function defaultAction(item, entry) {
    if (!Util.isPlainObject(item) || item.action === undefined || item.action === null) return null
    if (item.exec !== undefined) return null   // a command item has no jump list
    var want = String(item.action)
    if (want === "") return null
    var list = root.desktopActions(entry)
    for (var i = 0; i < list.length; i++)
      if (String(list[i].id || "") === want) return list[i]
    return null
  }

  // Set (or clear, with "") the click-default action of a pinned item, via
  // the configurator's set-item — the same wholesale write the settings GUI
  // does. Internal `__` keys never reach shell.json.
  function requestClickAction(item, actionId) {
    var idx = items.indexOf(item)
    if (idx < 0) return
    var next = {}
    for (var k in item) if (k.indexOf("__") !== 0) next[k] = item[k]
    if (actionId) next.action = String(actionId)
    else delete next.action
    Util.execDetached(configCmd + " set-item " + idx + " " + Util.shellQuote(JSON.stringify(next)))
  }

  // ---------------------------------------------------------- reveal zone

  // A sliver along the dock's edge, sized to the dock by default so the
  // reveal zone is exactly where the dock will appear. Lives on the Top
  // layer; the dock itself is on Overlay, so where the two overlap the dock
  // wins the pointer and the hotspot never steals a click.
  Variants {
    model: Quickshell.screens

    delegate: PanelWindow {
      id: hotspotWindow
      required property var modelData

      screen: modelData
      visible: root.active
      color: "transparent"
      // Reserve nothing, but respect what others reserve: the bar's
      // exclusive zone pushes the zone (and the dock) off the bar, so a
      // top or vertical dock lands beside it rather than under it.
      exclusionMode: ExclusionMode.Normal
      exclusiveZone: 0
      WlrLayershell.namespace: "omarchy-dock-hotspot"
      WlrLayershell.layer: WlrLayer.Top
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      // A full-length dock gets a full-length trigger zone regardless of
      // the hotspot setting — a centered sliver under a monitor-wide card
      // would be a guessing game. Otherwise the zone follows the card's
      // alignment: anchored to the same side, offset by the same edge gap.
      readonly property bool span: root.hotspotFullWidth || root.fullWidth
      anchors {
        bottom: root.edge === "bottom" || (root.vertical && (span || root.align === "end"))
        top:    root.edge === "top"    || (root.vertical && (span || root.align === "start"))
        left:   root.edge === "left"   || (!root.vertical && (span || root.align === "start"))
        right:  root.edge === "right"  || (!root.vertical && (span || root.align === "end"))
      }
      margins {
        left:   (!root.vertical && !span && root.align === "start") ? root.edgeGap : 0
        right:  (!root.vertical && !span && root.align === "end")   ? root.edgeGap : 0
        top:    (root.vertical  && !span && root.align === "start") ? root.edgeGap : 0
        bottom: (root.vertical  && !span && root.align === "end")   ? root.edgeGap : 0
      }

      implicitWidth:  root.vertical ? root.hotspotHeight : (span ? 0 : root.cardMain)
      implicitHeight: root.vertical ? (span ? 0 : root.cardMain) : root.hotspotHeight

      // The handler needs an Item to attach to; a pointer handler parented
      // straight to the window never receives anything.
      Item {
        anchors.fill: parent

        HoverHandler {
          id: hotspotHover
          property bool counted: false

          onHoveredChanged: {
            if (hovered === counted) return
            counted = hovered
            root.hotspotHovers += hovered ? 1 : -1
            if (hovered) root.activeScreen = String(hotspotWindow.modelData.name || "")
          }

          // Unplugging a monitor destroys its hotspot without a leave event,
          // which would strand the tally and hold the dock open for good.
          Component.onDestruction: if (counted) root.hotspotHovers -= 1
        }

        // A file drag reaching the edge brings the dock up. Pointer hover
        // isn't delivered during a drag, so this is its own counter; the
        // drop itself is refused here.
        DropArea {
          anchors.fill: parent
          property bool counted: false
          function leave() { if (counted) { counted = false; root.dndHotspot -= 1 } }
          onEntered: function(drag) {
            if (!drag.hasUrls) { drag.accepted = false; return }
            if (!counted) { counted = true; root.dndHotspot += 1 }
            root.activeScreen = String(hotspotWindow.modelData.name || "")
          }
          onExited: leave()
          onDropped: function(drop) { drop.accepted = false; leave() }
          Component.onDestruction: leave()
        }
      }
    }
  }

  // ---------------------------------------------------------------- dock

  Variants {
    id: dockWindows
    model: Quickshell.screens

    delegate: PanelWindow {
      id: dockWindow
      required property var modelData

      readonly property string screenName: String(modelData.name || "")

      // Asks about the workspace on *this* output, not the focused one.
      readonly property var hyprMonitor: Hyprland.monitorFor(modelData)
      // Intellihide keeps the dock out whenever nothing overlaps where it
      // sits when docked.
      readonly property bool intelliOpen: root.intellihide
        && !root.windowsOverlap(modelData, hyprMonitor,
             root.dockRect(modelData, hyprMonitor, winMain, cardLen, cardOffset))
      readonly property bool pinnedOpen: intelliOpen
        || (root.showWhenEmpty && root.screenEmpty(screenName))

      // With several monitors the dock appears only on the one being asked
      // for; the empty-target case means we could not tell, so show it here
      // rather than nowhere.
      readonly property bool shown: pinnedOpen
        || (root.revealed && (root.targetScreen === "" || root.targetScreen === screenName))

      screen: modelData
      visible: root.active
      color: "transparent"
      // Zero exclusive zone, but not Ignore: the dock keeps out of the
      // area the bar (or any other panel) has reserved, whichever edge it
      // and the bar are on — see the hotspot above.
      exclusionMode: ExclusionMode.Normal
      exclusiveZone: 0
      WlrLayershell.namespace: "omarchy-dock"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      // Anchored to its edge. Along the edge, layer-shell centers a surface
      // on any axis it is not anchored to — the `center` alignment for
      // free; start/end anchor that side and offset by the edge gap so the
      // card sits as far from the corner as it does from the edge.
      // Full-length anchors both sides instead, and the card takes the
      // monitor's length minus the edge gap on either flank.
      readonly property bool anchorStart: root.fullWidth || root.align === "start"
      readonly property bool anchorEnd: root.fullWidth || root.align === "end"
      anchors.bottom: root.edge === "bottom" || (root.vertical && anchorEnd)
      anchors.top:    root.edge === "top"    || (root.vertical && anchorStart)
      anchors.left:   root.edge === "left"   || (!root.vertical && anchorStart)
      anchors.right:  root.edge === "right"  || (!root.vertical && anchorEnd)

      // Card length along the edge, and its offset within the window.
      readonly property int winMain: root.vertical ? dockWindow.height : dockWindow.width
      readonly property int cardLen: root.fullWidth
        ? Math.max(root.cardMain, winMain - root.edgeGap * 2)
        : root.cardMain
      readonly property int cardOffset: root.fullWidth
        ? Math.round((winMain - cardLen) / 2)
        : root.cardMainOffset(winMain, cardLen)

      // On-screen card size for this window.
      readonly property int cardW: root.vertical ? root.cardCross : cardLen
      readonly property int cardH: root.vertical ? cardLen : root.cardCross

      // Magnification on this output: the card grows by zExtra along the
      // edge, zLead of it before its resting start (a full-length card
      // already spans the edge and stays put), and the hover area reaches
      // inward over the grown icons by zGrow.
      readonly property bool zoomHere: root.zoomOn(screenName)
      readonly property real zLead: zoomHere && !root.fullWidth ? root.zoom.lead : 0
      readonly property real zExtra: zoomHere && !root.fullWidth ? root.zoom.extra : 0
      readonly property int zGrow: zoomHere ? Math.ceil((root.zoom.peak - 1) * root.slot) : 0
      // Where the resting row starts along the edge, in window coordinates.
      readonly property int rowBase: cardOffset + Math.round((cardLen - root.contentLength) / 2)

      // The card's part in the morph (see root.layoutChanging): how far each
      // end along the edge still has to travel back to where it belongs.
      property real cardFromStart: 0
      property real cardFromEnd: 0
      readonly property real cardShiftStart: cardFromStart * root.morphT
      readonly property real cardShiftEnd: cardFromEnd * root.morphT
      property real seenStart: 0
      property real seenEnd: 0
      property int seenRowBase: 0
      readonly property int hitLen: root.vertical ? hitArea.height : hitArea.width
      Connections {
        target: root
        function onLayoutChanging() {
          dockWindow.seenStart = hitArea.mainStart + dockWindow.cardShiftStart
          dockWindow.seenEnd = hitArea.mainStart + dockWindow.hitLen + dockWindow.cardShiftEnd
          dockWindow.seenRowBase = dockWindow.rowBase
        }
        // The pointer is kept against the resting row; when that moves, the
        // pointer has not, so the zoom stays centered under it.
        function onLayoutSettle() {
          if (root.zoomHover && root.zoomScreen === dockWindow.screenName)
            root.zoomPointer += dockWindow.seenRowBase - dockWindow.rowBase
        }
        function onLayoutChanged() {
          dockWindow.cardFromStart = dockWindow.seenStart - hitArea.mainStart
          dockWindow.cardFromEnd = dockWindow.seenEnd - (hitArea.mainStart + dockWindow.hitLen)
        }
      }

      // A point in this window, in its screen's coordinates.
      function toScreen(x, y) {
        var card = root.dockRect(modelData, hyprMonitor, winMain, cardLen, cardOffset)
        return root.vertical ? { x: x + card.x - root.cardCrossPos, y: y + card.y - cardOffset }
                             : { x: x + card.x - cardOffset, y: y + card.y - root.cardCrossPos }
      }

      // Along the edge the window takes the whole room, whatever the card's
      // length: it never resizes as items come and go. A resize lands a
      // frame or more after the layout changes, and on a centered dock the
      // compositor re-centers it, so everything mid-animation would jump.
      // Only the card and the strip beside it take input (mask below), and
      // the transparent rest is neither blurred nor shadowed.
      readonly property int mainCap: Math.max(root.cardMain, root.screenRoom(modelData) - sideGap)
      implicitWidth: root.vertical ? root.windowWidth : mainCap
      implicitHeight: root.vertical ? mainCap : root.windowHeight

      // Input is confined to the card and the strip between it and the
      // edge. The label band and the empty length either side of the card
      // stay click-through. Bound to explicit bounds rather than `item:` —
      // an item-shaped region never picked up hitArea's geometry.
      mask: Region {
        x: hitArea.x
        y: hitArea.y
        width: hitArea.width
        height: hitArea.height
      }

      // 0 = docked, 1 = parked off-screen.
      property real slide: dockWindow.shown ? 0 : 1
      Behavior on slide {
        NumberAnimation { duration: 190; easing.type: Easing.OutCubic }
      }

      // Parked = pushed out past its own edge. The start/end margins keep
      // the card an edge gap away from the corner it's aligned to.
      readonly property int park: -Math.round(dockWindow.slide * (root.windowCross + Style.space(6)))
      readonly property int sideGap: (root.fullWidth || root.align === "center") ? 0 : root.edgeGap
      margins {
        bottom: root.edge === "bottom" ? park : (root.vertical  && root.align === "end"   ? sideGap : 0)
        top:    root.edge === "top"    ? park : (root.vertical  && root.align === "start" ? sideGap : 0)
        left:   root.edge === "left"   ? park : (!root.vertical && root.align === "start" ? sideGap : 0)
        right:  root.edge === "right"  ? park : (!root.vertical && root.align === "end"   ? sideGap : 0)
      }

      // The card and the strip of edge gap outside it are one subtree, so
      // the whole reveal region hovers as a unit. As siblings the card sat
      // on top of the hover area and swallowed everything aimed at it.
      Item {
        id: hitArea
        readonly property int growBefore: root.edgeFirst ? 0 : dockWindow.zGrow
        readonly property int mainStart: Math.floor(dockWindow.cardOffset - dockWindow.zLead)
        x: root.vertical ? root.hitCross - growBefore : mainStart
        y: root.vertical ? mainStart : root.hitCross - growBefore
        width:  root.vertical ? root.cardCross + root.edgeGap + dockWindow.zGrow : Math.ceil(dockWindow.cardW + dockWindow.zExtra)
        height: root.vertical ? Math.ceil(dockWindow.cardH + dockWindow.zExtra) : root.cardCross + root.edgeGap + dockWindow.zGrow

        HoverHandler {
          id: dockHover
          property bool counted: false

          onHoveredChanged: {
            root.zoomHover = hovered
            if (hovered) root.zoomScreen = dockWindow.screenName
            if (hovered === counted) return
            counted = hovered
            root.dockHovers += hovered ? 1 : -1
            if (hovered) root.activeScreen = dockWindow.screenName
          }

          Component.onDestruction: if (counted) root.dockHovers -= 1

          // The pointer against the resting row, from window coordinates —
          // the row itself moves while zoomed.
          onPointChanged: {
            if (!hovered) return
            var sp = point.scenePosition
            root.zoomPointer = (root.vertical ? sp.y : sp.x) - dockWindow.rowBase
          }
        }

        // File drags over the dock: magnify under them, find the cell
        // they're over, and take the drop only on a target (the Trash, or
        // an app that opens files).
        DropArea {
          id: dockDrop
          anchors.fill: parent
          z: 5
          property bool counted: false
          function track(drag) {
            var m = (root.vertical ? drag.y + hitArea.y : drag.x + hitArea.x) - dockWindow.rowBase
            var kind = root.dndMove(m, dockWindow.screenName)
            // Only the Trash moves anything: some sources delete what was
            // moved.
            if (kind !== "") drag.accept(kind === "trash" ? Qt.MoveAction : Qt.CopyAction)
            else drag.accepted = false
          }
          function leave() {
            if (counted) { counted = false; root.dndLeave() }
          }
          onEntered: function(drag) {
            if (!drag.hasUrls) { drag.accepted = false; return }
            counted = true
            root.dndOverDock = true
            root.activeScreen = dockWindow.screenName
            root.probeFolders(drag.urls)
            track(drag)
            // Entry is always taken, or the moves that follow never come.
            if (root.dndTarget < 0) drag.accept(Qt.CopyAction)
          }
          onPositionChanged: function(drag) { if (counted) track(drag) }
          onExited: leave()
          onDropped: function(drop) {
            var kind = root.dndDrop(drop.urls)
            counted = false
            if (kind !== "") drop.accept(kind === "trash" ? Qt.MoveAction : Qt.CopyAction)
            else drop.accepted = false
          }
          Component.onDestruction: leave()
        }

        BorderSurface {
          id: card
          // Inside the hit area the card sits away from the edge strip:
          // after it on left/top, before it on right/bottom.
          // Along the edge, its ends ease from where they were (the morph).
          x: root.vertical ? (root.edgeFirst ? root.edgeGap : hitArea.growBefore) : dockWindow.cardShiftStart
          y: !root.vertical ? (root.edgeFirst ? root.edgeGap : hitArea.growBefore) : dockWindow.cardShiftStart
          width: root.vertical ? root.cardCross : hitArea.width + dockWindow.cardShiftEnd - dockWindow.cardShiftStart
          height: root.vertical ? hitArea.height + dockWindow.cardShiftEnd - dockWindow.cardShiftStart : root.cardCross
          radius: root.cardRadius
          color: root.shelfColor
          borderSpec: root.dockBorder

          opacity: dockWindow.shown ? 1 : 0
          Behavior on opacity {
            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
          }

          // A left click on the card is a click outside the menu: the dock
          // sits inside the menu's focus grab (so it keeps hover and taps),
          // which means the grab won't dismiss for us here. Double-clicking
          // the dock's own background opens settings.
          //
          // The default gesture policy takes only a *passive* grab, so this
          // coexists with the per-icon tap handlers rather than stealing
          // their presses. The removed right-click menu used
          // ReleaseWithinBounds, which takes an exclusive grab — the likely
          // reason right-clicking an icon did nothing while the background
          // worked.
          TapHandler {
            acceptedButtons: Qt.LeftButton

            onTapped: root.closeMenu()

            onDoubleTapped: function(eventPoint) {
              // Only the background: double-clicking an icon should launch
              // it twice, not open settings.
              if (root.hitAt(card, row, eventPoint.position.x, eventPoint.position.y) !== -2) return
              root.openSettings()
            }
          }

          // Not a Row/Column: cells place themselves from root.cellPos so
          // a drag can hold a gap open while the others slide aside.
          // At its resting place in the window whatever the card does;
          // zoomed cells place themselves along it (DockItem.pos).
          Item {
            id: row
            // Less the card's own morph shift: the row stays put on screen
            // while the card's ends ease, and the cells ease themselves.
            readonly property real along: dockWindow.rowBase - hitArea.mainStart - dockWindow.cardShiftStart
            x: root.vertical ? Math.round((parent.width - root.slot) / 2) : along
            y: root.vertical ? along : Math.round((parent.height - root.slot) / 2)
            width:  root.vertical ? root.slot : root.contentLength
            height: root.vertical ? root.contentLength : root.slot

            Repeater {
              model: cellModel

              // The slot itself lives in DockItem.qml; the Repeater fills
              // its key, the root comes along explicitly.
              delegate: DockItem { dock: root; screenName: dockWindow.screenName; hostWindow: dockWindow }
            }

            // Where a dragged folder would become a stack, or an app from the
            // grid be pinned: its own icon in an outlined slot with a plus,
            // faint until letting go would add it.
            Item {
              id: gapSlot
              readonly property bool pending: root.stackPending || root.pinPending
              readonly property bool lit: root.dndOverStack || root.pinGap >= 0 || pending
              visible: root.gapIndex >= 0
              width: root.slot
              height: root.slot
              x: root.vertical ? 0 : root.gapPos
              y: root.vertical ? root.gapPos : 0
              Behavior on x { enabled: gapSlot.visible; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
              Behavior on y { enabled: gapSlot.visible; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

              Rectangle {
                anchors.fill: parent
                radius: root.tileRadiusPx
                color: Util.alpha(Commons.Color.accent, gapSlot.lit ? 0.22 : 0.06)
                border.width: gapSlot.pending ? 0 : Math.max(1, Style.space(2))
                border.color: Util.alpha(Commons.Color.accent, gapSlot.lit ? 1 : 0.5)
                Behavior on color { ColorAnimation { duration: 120 } }
              }
              Image {
                anchors.centerIn: parent
                width: Math.round(root.slot * 0.7)
                height: width
                // The grid's own icon is under the pointer until it's dropped.
                visible: !root.pinArmed
                source: root.pinGap >= 0 ? root.itemIcon(null, root.externalEntry)
                  : root.dndFolders.length > 0 ? root.itemIcon({ icon: root.folderIconName(root.dndFolders[0]) }, null) : ""
                sourceSize.width: root.slot * 2
                sourceSize.height: root.slot * 2
                fillMode: Image.PreserveAspectFit
                smooth: true
                mipmap: true
                opacity: gapSlot.lit ? 1 : 0.45
                Behavior on opacity { NumberAnimation { duration: 120 } }
              }
              Rectangle {
                visible: !gapSlot.pending
                width: Math.max(14, Math.round(root.slot * 0.34))
                height: width
                radius: width / 2
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: Math.round(-width * 0.12)
                color: Commons.Color.accent
                border.width: 1
                border.color: Commons.Color.popups.background
                opacity: gapSlot.lit ? 1 : 0.6
                Text {
                  textFormat: Text.PlainText
                  anchors.centerIn: parent
                  text: "󰐕"
                  color: Commons.Color.popups.background
                  font.family: Style.font.family
                  font.pixelSize: Math.round(parent.width * 0.72)
                }
              }
            }
          }
        }
      }

      BorderSurface {
        id: tip
        // Over a gap a drag opened, it says what dropping does, whether or
        // not hover labels are on.
        readonly property bool pinning: root.externalDrag && (root.pinArmed || root.pinnedAlready >= 0)
        readonly property bool adding: (root.dndOverStack || pinning) && root.zoomScreen === dockWindow.screenName
        readonly property string appName: root.externalEntry ? appLibrary.entryName(root.externalEntry) : ""
        readonly property string text: !adding ? root.hoveredLabel
          : pinning ? (root.pinnedAlready >= 0 ? appName + " is already in the dock" : "Keep " + appName + " in the dock")
          : root.dndFolders.length > 1 ? "Add " + root.dndFolders.length + " folders as stacks"
          : "Add " + (String(root.dndFolders[0] || "").split("/").pop() || "folder") + " as a stack"
        readonly property real center: !adding ? root.hoveredCenter
          : dockWindow.rowBase + root.slot / 2 + (pinning && root.pinnedAlready >= 0 ? root.flowStart(root.pinnedAlready) : root.gapPos)
        visible: dockWindow.shown && !root.dragging && (adding
                 || (root.labels && root.hoveredLabel !== "" && root.hoveredScreen === dockWindow.screenName))
        height: root.labelHeight
        width: Math.round(tipText.implicitWidth + Style.spacing.xxl * 2)
        // Centered on the hovered icon along the edge, clamped so a label
        // near either end of the dock stays inside the window; on the cross
        // axis it hangs off the card's inward face, in the label band.
        readonly property int along: Math.round(Math.max(Style.spacing.sm,
          Math.min((root.vertical ? dockWindow.height - height : dockWindow.width - width) - Style.spacing.sm,
                   center - (root.vertical ? height : width) / 2)))
        // Clear of the icon however far it has grown.
        readonly property int lift: dockWindow.zoomHere ? Math.round((root.zoom.peak - 1) * root.slot) : 0
        readonly property int across: root.edgeFirst
          ? root.cardInnerFace + Style.spacing.sm + lift
          : root.innerBand - Style.spacing.sm - (root.vertical ? width : height) - lift
        x: root.vertical ? across : along
        y: root.vertical ? along : across
        // The tooltip picks up the card's rounding so the two read as one
        // component, capped since a small pill can't take a large radius.
        radius: Math.min(root.cardRadius, Math.round(root.labelHeight / 2))
        color: Util.alpha(Commons.Color.background, 0.97)
        borderSpec: root.tipBorder

        Text {
          textFormat: Text.PlainText
          id: tipText
          anchors.centerIn: parent
          text: tip.text
          color: Commons.Color.tooltip.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
      }
    }
  }
}
