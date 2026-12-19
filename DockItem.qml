import QtQuick
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// One dock slot: a spacer rule, or a tile carrying a glyph or an icon.
//
// Everything stylistic comes off the plugin root (`dock`) so the item stays
// a pure view: measure, paint, report hover, forward taps. The split from
// Dock.qml is layout-neutral — same geometry, same handlers, same paint.
Item {
  id: cell

  // The plugin root.
  required property var dock
  // The output this copy of the dock lives on, so hover can say where the
  // label pill belongs.
  required property string screenName
  // That copy's window, for placing the cell on the screen.
  required property var hostWindow
  readonly property alias artItem: art
  // Which cell this is (Dock.cellKey); the Repeater fills it. The cell
  // outlives changes to the item list, so its slot and item are looked up:
  // both from dock.cellMap, so they always agree. A cell whose item is gone
  // has index -100 (never a sentinel like -1) and keeps the last item it
  // had while it fades out.
  required property string key
  readonly property var slotEntry: dock.cellMap[key]
  readonly property int index: slotEntry !== undefined ? slotEntry.i : -100
  readonly property bool leaving: slotEntry === undefined
  property var heldItem: null
  readonly property var modelData: slotEntry !== undefined ? slotEntry.item : heldItem

  readonly property bool isSpacer: Util.isPlainObject(modelData) && modelData.spacer === true
  // The derived rule between the pinned and running sections. Drawn like a
  // spacer, slightly stronger, and just as inert.
  readonly property bool isDivider: Util.isPlainObject(modelData) && modelData.__divider === true
  readonly property bool isRule: isSpacer || isDivider
  // A synthesized running-section item (see RunningModel.extras).
  readonly property bool isRunning: Util.isPlainObject(modelData) && modelData.__running === true
  // The app grid or the Trash: fixed in place, never dragged.
  readonly property bool isFixed: Util.isPlainObject(modelData) && !!modelData.__fixed
  // The app-grid button is drawn, not an icon file: the built-in Omarchy
  // dock's 3x3 grid of rounded squares in the bar's text color.
  readonly property bool isAppsButton: isFixed && modelData.__fixed === "apps"
  // The overview button is drawn to match it.
  readonly property bool isOverviewButton: isFixed && modelData.__fixed === "overview"
  // A folder stack. As a "stack" its icon is its newest files piled up
  // (Dock.stackFiles, live as the folder changes); empty, or as a "folder",
  // it is the folder icon.
  readonly property bool isStack: isFixed && modelData.__fixed === "stack"
  readonly property var pile: isStack && modelData.display === "stack"
    ? dock.stackFiles(modelData.__stack).slice(0, 3) : []
  readonly property var entry: isRunning ? (modelData.__entry || null) : dock.desktopEntry(modelData)
  // A minimized window: its thumbnail, with its app's icon in the corner.
  readonly property bool isWindow: isFixed && modelData.__fixed === "window"
  readonly property var win: isWindow ? dock.toplevelAt(modelData.address) : null
  readonly property string label: isWindow ? (win ? String(win.title || win.appId || "Window") : "")
                                           : dock.itemLabel(modelData, entry)
  // This item's live windows, MRU-first. Empty for launch-only items.
  readonly property var wins: isRule ? [] : dock.windowsFor(modelData)
  // What the app says about itself (Dock.badgeFor): its unread count,
  // { count, urgent } or null, and the progress of a long job, 0-100 or -1.
  readonly property var appInfo: isRule || isFixed ? null : dock.badgeFor(modelData, entry)
  readonly property var unread: dock.unreadBadges ? appInfo : null
  readonly property int progress: dock.progressBars && appInfo ? appInfo.progress : -1
  // Clicked, and its window isn't up yet.
  readonly property bool launching: !isRule && !isFixed && wins.length === 0 && dock.isLaunching(modelData, entry)
  onLaunchingChanged: if (launching && !bounce.running) bounce.start()
  // Whether hovering opens the window previews: the app has windows, and
  // with `previewUnfocusedOnly` none of them is the one in focus.
  readonly property bool previewable: wins.length > 0 && !(dock.previewUnfocusedOnly
    && wins.some(function(w) { return dock.isFocused(w) }))

  // Whether this item's icon is colorized to the theme. Per-item `tint`
  // wins; otherwise running-section items follow tintRunning and pinned
  // ones tintIcons. Glyphs are already ink-colored and ignore all of it.
  readonly property bool tinted: {
    var t = Util.isPlainObject(modelData) ? modelData.tint : undefined
    if (typeof t === "boolean") return t
    return isRunning ? dock.tintRunning : dock.tintIcons
  }
  // A Nerd Font glyph standing in for an icon file. Plenty of worthwhile
  // dock entries — a script, an RDP session, a kill switch — have no icon
  // on disk to point at.
  readonly property string glyph: Util.isPlainObject(modelData) && modelData.glyph
    ? String(modelData.glyph) : ""

  // Optical size correction for this item, clamped so a bad value can't
  // blow an icon out of the dock.
  readonly property real iconScale: {
    var n = Util.isPlainObject(modelData) ? Number(modelData.iconScale) : NaN
    return isFinite(n) && n > 0 ? Math.max(0.5, Math.min(1.6, n)) : 1.0
  }

  // Glyph ink is measurable, unlike an icon's alpha, so glyphs normalize
  // themselves: measure the tight bounding box at a reference size, then
  // pick the size that lands the ink at the target fraction of the slot.
  TextMetrics {
    id: glyphMetrics
    font.family: Style.font.family
    font.pixelSize: cell.dock.slot
    text: cell.glyph
  }

  readonly property int glyphSize: {
    var ink = glyphMetrics.tightBoundingRect.height
    if (!(ink > 0)) return Math.round(dock.slot * 0.66)
    var target = dock.slot * dock.glyphInkTarget * cell.iconScale
    return Math.max(1, Math.round(dock.slot * target / ink))
  }

  // The slot is `slot` across the dock and cellSize() along it.
  width:  dock.vertical ? dock.slot : dock.cellSize(modelData)
  height: dock.vertical ? dock.cellSize(modelData) : dock.slot

  // Placed by the dock's flow layout along the main axis; while dragged,
  // glued to the pointer instead, riding above the others.
  readonly property bool dragged: dock.dragging && dock.dragIndex === cell.index
  // Magnified (Dock.zoom): grown about its screen-side edge, so it rises
  // out of the dock, and placed along the grown row — offset by half its
  // growth, since scaling about the edge's midpoint grows both ways.
  readonly property bool zoomed: dock.zoomOn(screenName)
  readonly property real zoomScale: zoomed ? (dock.zoom.scales[cell.index] || 1) : 1
  readonly property real pos: leaving ? leavePos + leaveFix
    : dragged ? dock.dragPointer - dock.dragGrabD
    : zoomed ? (dock.zoom.pos[cell.index] || 0) - dock.zoom.lead + dock.cellSize(modelData) * (zoomScale - 1) / 2
    : (dock.cellPos[cell.index] || 0)
  // Where it is drawn: its place, plus what is left of a morph (see
  // Dock.layoutChanging) — how far it moved, scaled down to nothing.
  readonly property real shown: pos + (leaving ? 0 : morphFrom * dock.morphT)
  x: dock.vertical ? 0 : shown
  y: dock.vertical ? shown : 0
  z: dragged ? 10 : 0
  enabled: !leaving
  opacity: (leaving ? leaveHidden : dock.hiddenIndex === cell.index) ? 0 : presence
  // The magnification eases with the morph too: the pointer has not moved,
  // but the bell under it now covers different icons.
  scale: (leaving ? leaveScale : zoomScale + scaleFrom * dock.morphT) * (0.4 + 0.6 * presence)
  transformOrigin: dock.edge === "bottom" ? Item.Bottom : dock.edge === "top" ? Item.Top
                 : dock.edge === "left" ? Item.Left : Item.Right
  // The slide for drag reordering; the zoom follows the pointer directly,
  // and a change to the item list has the morph instead. A new cell goes
  // straight to its place.
  property bool placed: false
  Behavior on x {
    enabled: cell.placed && !cell.dragged && !cell.zoomed && !cell.dock.morphing
    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
  }
  Behavior on y {
    enabled: cell.placed && !cell.dragged && !cell.zoomed && !cell.dock.morphing
    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
  }

  // ------------------------------------------------------------ the morph
  //
  // Before a change to the item list the cell notes where it is drawn
  // (window coordinates, along the edge); after it, how far that is from
  // its new place. The dock eases that distance to nothing. A cell whose
  // item is gone stays where it was drawn and fades out, then the dock lets
  // go of it; if the item comes back first, it fades in again from there.
  property real morphFrom: 0
  property real scaleFrom: 0
  property bool seenValid: false
  property real seen: 0
  property real seenPos: 0
  property real seenScale: 1
  property bool seenHidden: false
  property real leavePos: 0
  property real leaveFix: 0
  property real leaveScale: 1
  property bool leaveHidden: false
  property bool wasLeaving: false
  // 0 = absent, 1 = there: fades and shrinks a cell coming or going.
  property real presence: 1
  // Staged as macOS does: a new icon waits for its gap to open (`delay`),
  // a gone one shrinks away before its gap closes (Dock.morphPause).
  SequentialAnimation {
    id: presenceAnim
    property int delay: 0
    property real to: 1
    PauseAnimation { duration: presenceAnim.delay }
    NumberAnimation {
      target: cell
      property: "presence"
      to: presenceAnim.to
      duration: presenceAnim.to > 0 ? cell.dock.enterDuration : cell.dock.leaveDuration
      easing.type: presenceAnim.to > 0 ? Easing.OutBack : Easing.InCubic
      easing.overshoot: 1.2
    }
    onFinished: if (cell.leaving && cell.presence === 0) cell.dock.dropCell(cell.key)
  }
  function fadeTo(v, delay) {
    presenceAnim.stop()
    presenceAnim.delay = delay || 0
    presenceAnim.to = v
    presenceAnim.start()
  }

  Connections {
    target: cell.dock
    function onLayoutChanging() {
      cell.heldItem = cell.modelData
      cell.seen = cell.hostWindow.rowBase + cell.shown
      cell.seenValid = true
      if (cell.leaving) { cell.seenScale = cell.leaveScale; return }
      cell.seenPos = cell.pos
      cell.seenScale = cell.zoomScale + cell.scaleFrom * cell.dock.morphT
      cell.seenHidden = cell.dock.hiddenIndex === cell.index
    }
    function onLayoutChanged() {
      if (!cell.seenValid) return   // created by this change: fades in
      cell.seenValid = false
      if (cell.leaving) {
        if (!cell.wasLeaving) {
          cell.wasLeaving = true
          cell.leavePos = cell.seenPos
          cell.leaveScale = cell.seenScale
          cell.leaveHidden = cell.seenHidden
          cell.dock.cellLeaving(cell)
          cell.fadeTo(0)
        }
        cell.leaveFix = cell.seen - cell.hostWindow.rowBase - cell.leavePos
        return
      }
      if (cell.wasLeaving) {
        cell.wasLeaving = false
        cell.fadeTo(1)
      }
      cell.morphFrom = cell.seen - cell.hostWindow.rowBase - cell.pos
      cell.scaleFrom = cell.seenScale - cell.zoomScale
    }
  }
  // Keep the label over the icon as the zoom moves it.
  onPosChanged: if (iconHover.hovered && !dock.dragging) placeLabel()
  function placeLabel() {
    var c = cell.mapToItem(null, cell.width / 2, cell.height / 2)
    cell.dock.hoveredCenter = cell.dock.vertical ? c.y : c.x
  }

  Component.onCompleted: {
    if (dock.morphEntering) { presence = 0; fadeTo(1, dock.enterDelay) }
    dock.registerCell(cell)
    Qt.callLater(function() { if (cell) cell.placed = true })
    if (launching && !bounce.running) bounce.start()
  }
  Component.onDestruction: {
    dock.unregisterCell(cell)
    // A config reload can rebuild cells mid-drag; drop the drag rather
    // than act on a stale index.
    if (cell.dragged) dock.cancelDrag()
  }

  Rectangle {
    visible: cell.isRule
    anchors.centerIn: parent
    width:  cell.dock.vertical ? Math.round(cell.dock.slot * 0.6) : cell.dock.ruleWidth
    height: cell.dock.vertical ? cell.dock.ruleWidth : Math.round(cell.dock.slot * 0.6)
    color: Util.alpha(Commons.Color.popups.text, cell.isDivider ? 0.4 : 0.25)
  }

  // The shelf carried up behind the part of a magnified tile that rises past
  // it. Tiles are see-through, so without it that part loses the shelf's tint
  // (and its blur, which skips anything this faint) and the tile looks cut off
  // along the shelf's edge. Sizes are in the cell's own, unscaled pixels.
  Rectangle {
    readonly property real rise: Math.max(0,
      (cell.dock.slot * (cell.zoomScale - 1) - (cell.dock.cardCross - cell.dock.slot) / 2) / cell.zoomScale)
    readonly property real r: Math.min(cell.dock.tileRadiusPx, rise)
    visible: cell.dock.tiles && !cell.isRule && !cell.dragged && rise > 0
    x: cell.dock.edge === "left" ? cell.width - rise : 0
    y: cell.dock.edge === "top" ? cell.height - rise : 0
    width: cell.dock.vertical ? rise : cell.width
    height: cell.dock.vertical ? cell.height : rise
    color: cell.dock.shelfColor
    topLeftRadius: cell.dock.edge === "bottom" || cell.dock.edge === "right" ? r : 0
    topRightRadius: cell.dock.edge === "bottom" || cell.dock.edge === "left" ? r : 0
    bottomLeftRadius: cell.dock.edge === "top" || cell.dock.edge === "right" ? r : 0
    bottomRightRadius: cell.dock.edge === "top" || cell.dock.edge === "left" ? r : 0
  }

  // Tile and artwork share one parent so the hover magnify scales them
  // together instead of the icon sliding around inside a stationary tile.
  Item {
    id: art
    visible: !cell.isRule
    anchors.centerIn: parent
    width: cell.dock.slot
    height: cell.dock.slot

    // Grows from its base — the side facing the screen edge — so the icon
    // lifts out of the dock rather than drifting through it. Suppressed
    // while anything is being dragged — cells sliding under the pointer
    // would pulse otherwise.
    transformOrigin: cell.dock.edge === "top"   ? Item.Top
                   : cell.dock.edge === "left"  ? Item.Left
                   : cell.dock.edge === "right" ? Item.Right
                   : Item.Bottom
    // The whole cell scales with the dock's magnification (`scale` above);
    // this is just the bump for being a drop target under a file drag.
    scale: cell.dock.dndTarget === cell.index ? 1.12 : 1.0
    Behavior on scale {
      NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
    }

    // The launch bounce: up off the dock and back, over again for as long as
    // the app is launching. The last one always lands.
    property real hop: 0
    transform: Translate {
      id: hopShift
      x: cell.dock.edge === "left" ? art.hop : cell.dock.edge === "right" ? -art.hop : 0
      y: cell.dock.edge === "bottom" ? -art.hop : cell.dock.edge === "top" ? art.hop : 0
    }
    SequentialAnimation {
      id: bounce
      NumberAnimation { target: art; property: "hop"; to: cell.dock.bounceHeight; duration: 300; easing.type: Easing.OutQuad }
      NumberAnimation { target: art; property: "hop"; to: 0; duration: 300; easing.type: Easing.InQuad }
      onFinished: if (cell.launching) bounce.start()
    }

    // One bounce when the app asks for attention, unless it's in focus.
    Connections {
      target: cell.dock
      function onAttentionWanted(ids) {
        if (cell.isRule || cell.isFixed || bounce.running) return
        if (!cell.dock.sharesId(cell.dock.itemIds(cell.modelData, cell.entry), ids)) return
        if (cell.wins.some(function (w) { return cell.dock.isFocused(w) })) return
        bounce.start()
      }
    }

    // The uniform container. Icons come in circles, squares and bare
    // glyphs; a tile behind every one of them is what makes a row of
    // mismatched artwork read as a single set.
    //
    // In "button" style the tile is painted with the same tokens as
    // qs.Ui.Button — [controls] normal fill/border at rest, hover-cursor
    // fill/border under the pointer — so whatever a theme does to its
    // buttons happens here too.
    BorderSurface {
      id: tile
      visible: cell.dock.tiles
      anchors.fill: parent
      radius: cell.dock.tileRadiusPx
      readonly property bool button: cell.dock.tileStyle === "button"
      readonly property bool hot: iconHover.hovered
      color: !button ? Util.alpha(Commons.Color.popups.text, cell.dock.tileOpacity)
           : hot     ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                     : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
      borderSpec: !button ? Border.none()
                : hot     ? Border.controlSpec("hover-cursor", Commons.Color.popups.text, Commons.Color.accent)
                          : Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)
      Behavior on color { ColorAnimation { duration: 120 } }
    }

    // Inside a tile the artwork sits inset; without one it uses the whole
    // slot as before.
    // Rounded to an even size, so every icon's center falls on a whole pixel
    // and the running marker (also even) centers under it exactly.
    readonly property int box: 2 * Math.round(
      cell.dock.slot * (cell.dock.tiles ? cell.dock.tileInset : 1.0) * cell.iconScale * art.autoScale / 2)

    // The file this cell draws, and the automatic size correction for it
    // (Dock.opticalScale): measured once per file so artwork from different
    // icon sets lands at one size. An explicit `iconScale` opts out.
    readonly property string iconSrc: (cell.isRule || cell.glyph !== "" || cell.isAppsButton || cell.isOverviewButton || cell.isWindow)
      ? "" : cell.dock.itemIcon(cell.modelData, cell.entry)
    readonly property string sizeSrc: Util.isPlainObject(cell.modelData) && cell.modelData.__sizeAs
      ? cell.dock.itemIcon({ icon: cell.modelData.__sizeAs }, null) : iconSrc
    readonly property real autoScale: (Util.isPlainObject(cell.modelData) && cell.modelData.iconScale !== undefined)
      ? 1.0 : cell.dock.opticalScale(sizeSrc)
    onSizeSrcChanged: cell.dock.measureIcon(sizeSrc)
    Component.onCompleted: cell.dock.measureIcon(sizeSrc)

    // The hard shadow the icon sets draw under their artwork, at the same
    // drop (about 2% of the icon).
    Text {
      textFormat: Text.PlainText
      visible: glyphText.visible && cell.dock.glyphsMatchIcons
      anchors.centerIn: parent
      anchors.verticalCenterOffset: Math.max(1, art.box * 0.02)
      text: cell.glyph
      color: cell.dock.iconShadow
      opacity: cell.dock.iconOpacity
      font: glyphText.font
    }

    Text {
      textFormat: Text.PlainText
      id: glyphText
      visible: cell.glyph !== ""
      anchors.centerIn: parent
      text: cell.glyph
      color: iconHover.hovered ? cell.dock.glyphHoverColor : cell.dock.glyphColor
      Behavior on color { ColorAnimation { duration: 120 } }
      opacity: cell.dock.iconOpacity
      font.family: Style.font.family
      font.pixelSize: cell.dock.tiles
        ? Math.round(cell.glyphSize * cell.dock.tileInset)
        : cell.glyphSize
    }

    // The overview button: a screen with its windows spread out, drawn on a
    // 62 x 56 grid and, like the app icons, filling `iconFill` of the box.
    // Dimmed while there is no overview to open.
    Item {
      id: overviewArt
      visible: cell.isOverviewButton
      anchors.centerIn: parent
      readonly property real dpr: cell.Window.window ? cell.Window.window.devicePixelRatio : 1
      readonly property real unit: cell.dock.slot * (cell.dock.tiles ? cell.dock.tileInset : 1.0)
        * cell.iconScale * (cell.dock.autoSize ? cell.dock.iconFill : 0.82) / 62
      // Whole device pixels, so every edge and gap is crisp and even.
      function u(n) { return Math.round(n * unit * dpr) / dpr }
      readonly property real line: Math.max(1 / dpr, u(4))
      readonly property real shadowDrop: Math.max(1, u(1.4))
      property color tint: cell.dock.appGridThemed ? cell.dock.iconMain : Commons.Color.bar.text
      Behavior on tint { ColorAnimation { duration: 250; easing.type: Easing.OutCubic } }
      width: u(62)
      height: u(56)
      opacity: cell.dock.iconOpacity * (cell.dock.overviewMissing ? 0.35 : 1)
      Behavior on opacity { NumberAnimation { duration: 160 } }

      // Themed, it drops the icon set's hard shadow: the same shapes, lower.
      Repeater {
        model: cell.dock.appGridThemed ? 2 : 1
        delegate: Item {
          id: overviewLayer
          required property int index
          readonly property bool shadow: cell.dock.appGridThemed && index === 0
          readonly property color ink: shadow ? cell.dock.iconShadow : overviewArt.tint
          width: overviewArt.width
          height: overviewArt.height
          y: shadow ? overviewArt.shadowDrop : 0

          Rectangle {
            anchors.fill: parent
            radius: overviewArt.u(6)
            color: "transparent"
            border.pixelAligned: false
            border.width: overviewArt.line
            border.color: overviewLayer.ink
          }
          Repeater {
            model: [[9, 9, 24, 19], [38, 9, 15, 14], [9, 33, 15, 14], [29, 33, 24, 14]]
            delegate: Rectangle {
              required property var modelData
              x: overviewArt.u(modelData[0])
              y: overviewArt.u(modelData[1])
              width: overviewArt.u(modelData[0] + modelData[2]) - x
              height: overviewArt.u(modelData[1] + modelData[3]) - y
              radius: overviewArt.u(2.5)
              color: overviewLayer.ink
            }
          }
        }
      }
    }

    // Same proportions as omarchy.dock's apps button (DockWindow.qml).
    Item {
      visible: cell.isAppsButton
      anchors.centerIn: parent
      readonly property real size: Math.round(
        cell.dock.slot * (cell.dock.tiles ? cell.dock.tileInset : 1.0) * cell.iconScale)
      width: size
      height: size
      opacity: cell.dock.iconOpacity

      Grid {
        // Snapped to device pixels, so a scaled display can use its half steps.
        readonly property real dpr: cell.Window.window ? cell.Window.window.devicePixelRatio : 1
        readonly property real square: Math.round(parent.size * 0.185 * dpr) / dpr
        property color tint: cell.dock.appGridThemed ? cell.dock.iconMain : Commons.Color.bar.text
        // Themed, the squares drop the icon set's hard shadow.
        readonly property real shadowDrop: Math.max(1, Math.round(parent.size * 0.02 * dpr) / dpr)
        Behavior on tint { ColorAnimation { duration: 250; easing.type: Easing.OutCubic } }

        anchors.centerIn: parent
        columns: 3
        spacing: Math.round(parent.size * 0.09)

        Repeater {
          model: 9
          delegate: Item {
            id: gridSquare
            readonly property Item grid: parent
            width: grid ? grid.square : 0
            height: width

            Rectangle {
              visible: cell.dock.appGridThemed
              y: gridSquare.grid ? gridSquare.grid.shadowDrop : 0
              width: parent.width
              height: parent.height
              radius: face.radius
              color: cell.dock.iconShadow
            }
            Rectangle {
              id: face
              anchors.fill: parent
              radius: Math.max(1, Math.round(width * 0.2))
              color: gridSquare.grid ? gridSquare.grid.tint : "transparent"
            }
          }
        }
      }
    }

    // The pile: up to three files, newest on top, each fanned a little
    // from the one under it.
    Item {
      visible: cell.pile.length > 0
      anchors.centerIn: parent
      width: art.box
      height: art.box
      opacity: cell.dock.iconOpacity

      Repeater {
        model: cell.pile.slice().reverse()
        delegate: Item {
          required property var modelData
          required property int index
          readonly property int depth: cell.pile.length - 1 - index
          readonly property bool picture: cell.dock.isPicture(modelData)
          anchors.centerIn: parent
          width: Math.round(parent.width * (picture ? 0.78 : 0.9))
          height: width
          rotation: depth === 0 ? 0 : (depth === 1 ? -7 : 6)
          anchors.verticalCenterOffset: -depth * Math.round(parent.height * 0.05)

          // Pictures sit on a white mat, like prints in a pile.
          Rectangle {
            visible: parent.picture && pileImg.status === Image.Ready
            anchors.centerIn: parent
            readonly property int mat: Math.max(1, Math.round(parent.width * 0.05))
            width: pileImg.paintedWidth + mat * 2
            height: pileImg.paintedHeight + mat * 2
            color: "white"
            radius: 2
          }

          Image {
            id: pileImg
            anchors.fill: parent
            source: cell.dock.fileIconUrl(parent.modelData)
            sourceSize.width: cell.dock.fullSlot * 2
            sourceSize.height: cell.dock.fullSlot * 2
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            smooth: true
            mipmap: true
          }
        }
      }
    }

    // The minimized window, fitted to the icon's box. One frame, not a live
    // stream. The app's icon stands in until it arrives, then shrinks to the
    // corner.
    Item {
      id: thumb
      visible: cell.isWindow
      anchors.centerIn: parent
      width: 2 * Math.round(cell.dock.slot * (cell.dock.tiles ? 0.84 : 0.96) / 2)
      height: width
      opacity: cell.dock.iconOpacity

      readonly property bool ready: shot.hasContent && shot.sourceSize.width > 0 && shot.sourceSize.height > 0
      readonly property real aspect: ready ? shot.sourceSize.width / shot.sourceSize.height : 1.5

      // A freshly minimized window fades in with its cell (presence).

      Rectangle {
        anchors.centerIn: parent
        visible: thumb.ready
        width: Math.round(thumb.aspect >= 1 ? thumb.width : thumb.height * thumb.aspect)
        height: Math.round(thumb.aspect >= 1 ? thumb.width / thumb.aspect : thumb.height)
        color: Commons.Color.background

        ScreencopyView {
          id: shot
          anchors.fill: parent
          anchors.margins: 1
          captureSource: cell.win
          live: false
          // Filtered down in steps, or a whole window this small shimmers.
          layer.enabled: cell.isWindow
          layer.smooth: true
          layer.mipmap: true
          layer.textureSize: Qt.size(Math.max(1, Math.round(width * 6)), Math.max(1, Math.round(height * 6)))
        }

        // Over the picture, not around it: at a fractional scale or zoom the
        // picture's edges land between pixels and would cover part of it.
        Rectangle {
          anchors.fill: parent
          color: "transparent"
          antialiasing: true
          border.pixelAligned: false
          border.width: iconHover.hovered ? 1.5 : 1
          border.color: iconHover.hovered ? Commons.Color.accent : Util.alpha(Commons.Color.popups.text, 0.35)
        }
      }

      Item {
        id: appBadge
        readonly property var pinned: cell.win ? cell.dock.pinnedItemFor(cell.win.appId) : null
        readonly property var appEntry: !cell.win ? null
          : (pinned && cell.dock.desktopEntry(pinned)) || cell.dock.entryForApp(cell.win.appId)
        readonly property string glyph: pinned && pinned.glyph ? String(pinned.glyph) : ""
        readonly property int size: Math.round(thumb.width * (thumb.ready ? 0.483 : 0.9))
        // Icon files leave a margin around their artwork; both the artwork
        // and a glyph's chip are drawn at this share of the box, so they match.
        readonly property real fill: cell.dock.autoSize ? cell.dock.iconFill : 0.82
        readonly property string iconSrc: cell.win && glyph === "" ? cell.dock.itemIcon(pinned || {}, appEntry) : ""
        onIconSrcChanged: cell.dock.measureIcon(iconSrc)
        Component.onCompleted: cell.dock.measureIcon(iconSrc)
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: thumb.ready ? Math.round(-size * 0.12) : Math.round((parent.width - size) / 2)
        anchors.bottomMargin: thumb.ready ? 0 : Math.round((parent.height - size) / 2)
        width: size
        height: size

        TintedIcon {
          visible: appBadge.glyph === ""
          anchors.centerIn: parent
          width: appBadge.size * cell.dock.opticalScale(appBadge.iconSrc)
          height: width
          source: appBadge.iconSrc
          sourceOversample: cell.dock.fullSlot * 2
          tinted: appBadge.pinned && typeof appBadge.pinned.tint === "boolean" ? appBadge.pinned.tint
                : appBadge.pinned ? cell.dock.tintIcons : cell.dock.tintRunning
          ink: cell.dock.glyphColor
        }

        // A bare glyph would get lost against the picture, so it sits on a
        // chip of the dock's own background.
        Rectangle {
          id: glyphChip
          visible: appBadge.glyph !== ""
          anchors.centerIn: parent
          width: appBadge.size * appBadge.fill
          height: width
          radius: Math.round(width * 0.2)
          color: Commons.Color.popups.background

          TextMetrics {
            id: badgeInk
            font.family: Style.font.family
            font.pixelSize: 100
            text: appBadge.glyph
          }
          Text {
            textFormat: Text.PlainText
            // Centered by its ink too: glyphs sit unevenly in their line box.
            // badgeInk is measured at 100 px.
            readonly property real inkScale: font.pixelSize / 100
            x: parent.width / 2 - (badgeInk.tightBoundingRect.x + badgeInk.tightBoundingRect.width / 2) * inkScale
            y: parent.height / 2 - baselineOffset
               - (badgeInk.tightBoundingRect.y + badgeInk.tightBoundingRect.height / 2) * inkScale
            text: appBadge.glyph
            color: cell.dock.glyphColor
            font.family: Style.font.family
            // Sized by its ink, which varies a lot from glyph to glyph.
            font.pixelSize: Math.max(1, Math.round(glyphChip.width * 0.78 * 100
              / Math.max(1, badgeInk.tightBoundingRect.width, badgeInk.tightBoundingRect.height)))
          }
        }
      }
    }

    TintedIcon {
      id: iconArt
      visible: cell.glyph === "" && !cell.isAppsButton && !cell.isOverviewButton && !cell.isWindow && cell.pile.length === 0
      anchors.centerIn: parent
      width: art.box
      height: art.box
      opacity: cell.dock.iconOpacity
      source: art.iconSrc
      // Oversampled so the hover scale stays crisp on raster icons.
      sourceOversample: cell.dock.fullSlot * 2
      tinted: cell.tinted
      ink: iconHover.hovered ? cell.dock.glyphHoverColor : cell.dock.glyphColor
    }

    // Progress of a download, copy or other long job, across the lower part
    // of the icon, clear of the running marker. Backed by the card's color so
    // it reads over any artwork.
    Rectangle {
      id: progressBar
      visible: opacity > 0
      opacity: cell.progress >= 0 ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: 160 } }
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Math.round(cell.dock.slot * 0.15)
      width: 2 * Math.round(cell.dock.slot * 0.39)
      height: Math.max(6, 2 * Math.round(cell.dock.slot * 0.07))
      radius: height / 2
      color: Commons.Color.popups.background
      border.width: 1
      border.color: Util.alpha(Commons.Color.popups.text, 0.5)

      Rectangle {
        x: 2
        y: 2
        height: parent.height - 4
        radius: height / 2
        // Never narrower than it is tall, so 0% still shows a started job.
        width: Math.max(height, (parent.width - 4) * Math.max(0, cell.progress) / 100)
        color: Commons.Color.accent
        Behavior on width { NumberAnimation { duration: 160 } }
      }
    }
  }

  // Drag-to-reorder (and, across the divider, drag-to-pin/unpin). The
  // handler's default activation threshold is what keeps a sloppy click a
  // click. target: null — the dock's flow layout owns all positioning.
  //
  // No modifier gate: the dock's layer surface takes no keyboard focus
  // (WlrKeyboardFocus.None), so the compositor never sends it modifier
  // state and Shift/Ctrl read as unpressed here. Disambiguation from the
  // click-and-hold menu is by motion instead — see the TapHandler below.
  //
  // Once a hold has opened the menu (holdMenu), motion across the dock is
  // the sweep into the menu, not a drag: the cross axis is disabled, so
  // mostly-across motion never activates this handler, while mostly-along
  // motion still does and folds the menu as before. Past the card's inward
  // face (sweeping) the handler is off for the rest of the press — inside
  // the menu the pointer roams freely in every direction.
  DragHandler {
    id: dragHandler
    enabled: !cell.isDivider && !cell.sweeping
      && (!cell.isFixed || (cell.isStack && cell.dock.dragToRemove))
    target: null
    xAxis.enabled: !(cell.holdMenu && cell.dock.vertical)
    yAxis.enabled: !(cell.holdMenu && !cell.dock.vertical)

    onActiveChanged: {
      if (active) cell.dock.beginDrag(cell, centroid.scenePosition.x, centroid.scenePosition.y)
      else cell.dock.endDrag()
    }

    onCentroidChanged: if (active) cell.dock.updateDrag(cell, centroid.scenePosition.x, centroid.scenePosition.y)
  }

  // Hover dwell for the window stack: a running icon held under the
  // pointer for a beat opens the preview stack. Leaving before the dwell
  // fires cancels it; once a stack is up it follows the pointer without a
  // dwell (dock.onIconHovered), and a menu keeps it shut. The dwell is the
  // `stackDelay` setting.
  Timer {
    id: stackDwell
    interval: cell.dock.stackDelay
    onTriggered: {
      if (iconHover.hovered && cell.previewable && !cell.dock.dragging && !cell.dock.menuOpen)
        cell.dock.openStack(cell)
    }
  }

  HoverHandler {
    id: iconHover
    enabled: !cell.isRule
    cursorShape: Qt.PointingHandCursor

    onHoveredChanged: {
      if (hovered) cell.dock.onIconHovered(cell)
      if (hovered && cell.previewable && !cell.dock.popupOpen)
        stackDwell.restart()
      else stackDwell.stop()
      if (cell.dock.dragging) return
      if (hovered) {
        cell.dock.hoveredLabel = cell.label
        cell.dock.hoveredScreen = cell.screenName
        // Window coordinates for the label pill: map through whatever
        // containers sit between this cell and the window content item,
        // rather than hardcoding the chain of parents.
        cell.placeLabel()
      } else if (cell.dock.hoveredLabel === cell.label) {
        cell.dock.hoveredLabel = ""
        cell.dock.hoveredScreen = ""
      }
    }

    Component.onDestruction: if (hovered && cell.dock.hoveredLabel === cell.label) {
      cell.dock.hoveredLabel = ""
      cell.dock.hoveredScreen = ""
    }
  }

  TapHandler {
    enabled: !cell.isRule
    // The pin badge sits inside this handler's area; a press there is the
    // badge's, not a launch. Checked by hover rather than an exclusive
    // grab — grabs are how the v1 right-click menu broke.
    onTapped: {
      if (pinHover.hovered) return
      if (cell.isStack) cell.dock.toggleFolderStack(cell)
      else cell.dock.activate(cell.modelData, cell.entry)
    }

    // Click-and-hold is the trackpad-friendly route to the context menu
    // (macOS dock behavior). Qt suppresses `tapped` on the release that
    // follows a long press, so holding never also launches. Hold vs drag
    // is settled by motion alone: moving past the drag threshold before
    // 0.5s cancels this handler (DragHandler's exclusive grab), and moving
    // after the menu is up folds it again (dock.beginDrag) — so a hold
    // that turns into a drag never leaves a menu behind.
    longPressThreshold: 0.5
    onLongPressed: {
      if (pinHover.hovered || cell.dock.dragging) return
      stackDwell.stop()
      cell.dock.openMenu(cell)
      // A hold on the icon whose menu is already up toggles it shut; only a
      // hold that actually opened it can sweep into it.
      cell.holdMenu = cell.dock.menuOpen && cell.dock.menuIndex === cell.index
    }
  }

  // Click-and-hold, continued: with the menu up and the button still down,
  // the pointer can travel into the menu, highlight a row and release on it
  // to run it — the same as clicking it. Releasing anywhere else leaves the
  // menu exactly as a stationary hold does.
  //
  // The press is the dock surface's: the compositor's implicit grab routes
  // every move and the release back here even once the pointer is over
  // the popup, and the popup itself never sees them. PointHandler is the
  // handler that keeps reporting a pressed point after it strays outside
  // the item, and being passive it coexists with the tap and drag handlers.
  property bool holdMenu: false   // this press opened the menu
  property bool sweeping: false   // and the pointer has crossed into menu territory

  PointHandler {
    id: holdPoint
    enabled: !cell.isRule
    acceptedButtons: Qt.LeftButton

    onPointChanged: {
      if (!active || !cell.holdMenu || cell.dock.dragging) return
      var win = cell.QsWindow.window
      if (!win) return
      var p = win.contentItem.mapFromItem(null, point.scenePosition.x, point.scenePosition.y)
      if (cell.dock.menuSweep(cell, win, p.x, p.y)) cell.sweeping = true
    }

    onActiveChanged: {
      if (active) return
      if (cell.holdMenu) cell.dock.menuSweepRelease(cell)
      cell.holdMenu = false
      cell.sweeping = false
    }
  }

  // Pin badge: running-section items only, revealed by hover. One click
  // writes the item into items[] through the configurator CLI, and the
  // config reload moves the icon left of the divider — where it now stays.
  Rectangle {
    id: pinBadge
    readonly property bool shown: cell.isRunning && iconHover.hovered && !cell.dock.dragging
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 120 } }

    width: Math.max(15, Math.round(cell.dock.slot * 0.4))
    height: width
    radius: Math.min(Style.cornerRadius, width / 2)
    anchors.right: art.right
    anchors.top: art.top
    color: pinHover.hovered ? Commons.Color.accent : Util.alpha(Commons.Color.accent, 0.9)
    // A hairline of the card color so the badge reads as sitting on top
    // of the artwork rather than fused to it.
    border.width: 1
    border.color: Commons.Color.popups.background

    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      text: "󰐃"
      color: Commons.Color.popups.background
      font.family: Style.font.family
      font.pixelSize: Math.round(parent.width * 0.62)
    }

    HoverHandler { id: pinHover; enabled: pinBadge.shown }
    TapHandler {
      enabled: pinBadge.shown
      onTapped: cell.dock.requestPin(cell.modelData)
    }
  }

  // Separate handler, left at the default (passive) gesture policy — the
  // v1 right-click menu died because ReleaseWithinBounds takes an
  // exclusive grab and starved the per-icon tap handlers.
  TapHandler {
    enabled: !cell.isRule
    acceptedButtons: Qt.RightButton
    onTapped: {
      stackDwell.stop()
      cell.dock.openMenu(cell)
    }
  }

  // The running indicator: lit for any item with a live window — pinned or
  // not — in the theme accent, one mark per window (up to three), so how
  // many are open reads at a glance. "dot" and "line" are the two shapes;
  // "none" turns it off. It sits inside the slot, on the side facing the
  // screen edge, so lighting up never reflows the dock.
  Item {
    id: indicator
    readonly property bool line: cell.dock.runningIndicator === "line"
    readonly property int marks: Math.min(cell.wins.length, 3)
    // Open windows come first; the marks after them are minimized ones, dimmed.
    readonly property int openWins: cell.wins.filter(function (w) { return !cell.dock.isMinimized(w) }).length
    // Centered on the icon as drawn, not the slot: both get rounded to whole
    // pixels, and a box and marker of different parity land half a pixel
    // apart, visible at fractional scales. Icon boxes are always even (see
    // art.box), so every length here is too.
    readonly property real iconMid: (cell.dock.vertical ? art.y + iconArt.y + iconArt.height / 2
                                                        : art.x + iconArt.x + iconArt.width / 2)
    // One window gets the full line; several get shorter dashes.
    readonly property int markAlong: !line ? 5
      : marks > 1 ? Math.max(4, 2 * Math.round(cell.dock.slot * 0.07))
      : 2 * Math.round(cell.dock.slot * 0.19)
    readonly property int across: line ? 2 : 5
    readonly property int markGap: line ? 2 : 3
    readonly property int along: marks * markAlong + Math.max(0, marks - 1) * markGap
    visible: !cell.isRule && cell.dock.runningIndicator !== "none" && marks > 0
    // Explicit geometry rather than anchors: swapping anchor sets when the
    // edge changes left one stale, and a verticalCenter+bottom pair
    // stretched the indicator over the whole tile.
    // `inset` is the gap to the slot's screen-side edge; with
    // indicatorAtEdge it reaches past the slot to the card's own edge.
    readonly property int inset: cell.dock.indicatorAtEdge ? 1 - cell.dock.indicatorEdgeOffset : 2
    x: cell.dock.vertical
      ? (cell.dock.edge === "left" ? inset : parent.width - width - inset)
      : (iconArt.visible ? Math.round(iconMid - width / 2) : Math.round((parent.width - width) / 2))
    y: cell.dock.vertical
      ? (iconArt.visible ? Math.round(iconMid - height / 2) : Math.round((parent.height - height) / 2))
      : (cell.dock.edge === "top" ? inset : parent.height - height - inset)
    width:  cell.dock.vertical ? across : along
    height: cell.dock.vertical ? along : across

    Repeater {
      model: indicator.marks
      delegate: Rectangle {
        required property int index
        readonly property int offset: index * (indicator.markAlong + indicator.markGap)
        x: cell.dock.vertical ? 0 : offset
        y: cell.dock.vertical ? offset : 0
        width:  cell.dock.vertical ? indicator.across : indicator.markAlong
        height: cell.dock.vertical ? indicator.markAlong : indicator.across
        radius: indicator.line ? 1 : 2.5
        color: Commons.Color.accent
        opacity: index < indicator.openWins ? 1 : 0.4
        Behavior on opacity { NumberAnimation { duration: 160 } }
      }
    }
  }

  // Unread badge: the app's own count (or a dot when it only flags itself
  // urgent), in the theme's urgent color. Top-right, like the pin badge,
  // and it yields to the pin badge while hovered.
  Rectangle {
    id: unreadBadge
    transform: hopShift   // rides along on a bounce
    readonly property int count: cell.unread ? cell.unread.count : 0
    readonly property bool present: !!cell.unread && (count > 0 || cell.unread.urgent)
    readonly property bool shown: present && !pinBadge.shown
    visible: opacity > 0
    opacity: shown ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 120 } }

    height: count > 0 ? Math.max(14, Math.round(cell.dock.slot * 0.32))
                      : Math.max(9, Math.round(cell.dock.slot * 0.2))
    width: count > 0 ? Math.max(height, Math.round(unreadInk.tightBoundingRect.width + height * 0.6)) : height
    radius: Math.min(Style.cornerRadius, height / 2)
    anchors.right: art.right
    anchors.top: art.top
    // The urgent color, eased toward the card so it doesn't shout.
    color: Qt.tint(Commons.Color.urgent, Util.alpha(Commons.Color.popups.background, 0.18))
    // A thin edge in the theme's accent, eased toward the card. Mixed rather
    // than see-through, which would show the icon behind it.
    border.width: 1
    border.color: Qt.tint(Commons.Color.accent, Util.alpha(Commons.Color.popups.background, 0.22))

    // Cream numbers, or dark ones where a theme's urgent color is too bright
    // for them (a vivid green, say). Judged by relative luminance.
    function linear(c) { return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4) }
    readonly property bool bright: 0.2126 * linear(color.r) + 0.7152 * linear(color.g)
                                   + 0.0722 * linear(color.b) > 0.3

    // Centered by the digits as drawn: the line box has uneven room above
    // and below them. Height comes from "0", so every count sits level.
    TextMetrics { id: unreadInk; font: unreadText.font; text: unreadText.text }
    TextMetrics { id: digitInk; font: unreadText.font; text: "0" }

    Text {
      textFormat: Text.PlainText
      id: unreadText
      visible: unreadBadge.count > 0
      x: (parent.width - unreadInk.tightBoundingRect.width) / 2 - unreadInk.tightBoundingRect.x
      y: parent.height / 2 - baselineOffset
         - (digitInk.tightBoundingRect.y + digitInk.tightBoundingRect.height / 2)
      text: unreadBadge.count > 99 ? "99+" : unreadBadge.count
      // The cream lets some of the badge through, so it doesn't glare.
      color: unreadBadge.bright ? "#1C1C1C" : Util.alpha("#F4F1E9", 0.78)
      font.family: Style.font.family
      font.pixelSize: Math.round(parent.height * 0.66)
      font.weight: Font.DemiBold
    }
  }
}
