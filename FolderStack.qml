import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// A folder stack's contents, macOS-style, opened by clicking the stack.
//
//   fan   the newest files rise from the icon in a gentle curve, names on
//         pills beside them, "Open in Files" on top. Bottom docks only.
//   grid  a card of icons with names, scrolling past four rows; clicking a
//         folder opens it in place, with a back button.
//   list  the same as compact rows.
//   auto  fan for a folder short enough to fit one on a bottom dock, grid
//         otherwise.
//
// Clicking a file opens it with its default app; clicking outside, or the
// stack's icon again, folds it. Pictures show as thumbnails.
PopupWindow {
  id: pop

  required property var dock

  property var item: null
  property var anchorCell: null
  property bool open: false

  // Subfolders navigated into (grid/list), and the listing of the deepest.
  property var trail: []
  property var subItems: []

  readonly property var stack: item ? dock.stackFor(item.__stack) : null
  readonly property string rootPath: stack ? stack.path : ""
  readonly property string curPath: trail.length > 0 ? trail[trail.length - 1] : rootPath
  readonly property string curName: trail.length > 0 ? curPath.split("/").pop() : (stack ? stack.label : "")
  readonly property var files: !stack ? []
    : dock.sortFiles(trail.length > 0 ? subItems : dock.stackData[rootPath], stack.sort)

  // As many files as fit between the dock and whatever is reserved at the
  // top of the screen (the bar), one row being "Open in Files"; 12 at most.
  readonly property int fanMax: {
    var w = anchorCell ? anchorCell.QsWindow.window : null
    var room = w && w.screen ? dock.popupRoomAbove(w.screen) : 0
    if (room <= 0) return 12
    return Math.max(1, Math.min(12, Math.floor((room - pad * 2) / fanRow) - 1))
  }
  readonly property string view: {
    if (!stack) return "grid"
    var v = stack.view
    var fanOk = dock.edge === "bottom" && trail.length === 0
    if (v === "auto") return fanOk && files.length > 0 && files.length <= fanMax ? "fan" : "grid"
    if (v === "fan" && !fanOk) return "list"
    return v
  }
  readonly property bool fan: view === "fan"

  Component.onCompleted: {
    dock.stackListeners.push(function (dir, items) {
      if (pop.trail.length > 0 && dir === pop.curPath) pop.subItems = items
    })
  }

  function openFor(cell) {
    item = dock.displayItems[cell.index] || cell.modelData
    anchorCell = cell
    trail = []
    subItems = []
    open = true
    dock.holdForPopup()
    Qt.callLater(function () { if (pop.open) pop.anchor.updateAnchor() })
  }

  function close() {
    if (!open) return
    open = false
    hotIndex = -1
    dock.folderReleased()
  }

  function enter(path) {
    subItems = []
    trail = trail.concat([path])
    dock.requestListing(path)
  }

  function back() {
    if (trail.length === 0) return
    var t = trail.slice(0, -1)
    subItems = []
    trail = t
    if (t.length > 0) dock.requestListing(t[t.length - 1])
  }

  function activateFile(f) {
    if (!f) return
    if (f.d && !fan) {
      enter(f.p)
      return
    }
    close()
    dock.openPath(f.p)
  }

  function openFolder() {
    var p = curPath
    close()
    dock.openPath(p)
  }

  // Resize in place, then re-anchor so the card stays centered on the icon.
  onImplicitWidthChanged: if (open) Qt.callLater(function () { if (pop.open) pop.anchor.updateAnchor() })
  onImplicitHeightChanged: if (open) Qt.callLater(function () { if (pop.open) pop.anchor.updateAnchor() })

  // 0 → 1 as it opens: the fan rises out of the icon, the card fades and
  // grows from the dock edge.
  property real t: open ? 1 : 0
  Behavior on t { NumberAnimation { duration: pop.open ? 220 : 140; easing.type: Easing.OutCubic } }

  visible: open || (t > 0 && dock.revealed)
  color: "transparent"

  property int hotIndex: -1

  readonly property int pad: Style.spacing.sm
  readonly property var cardBorder: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Math.max(1, Style.space(2)))
  readonly property int bx: Border.left(cardBorder) + Border.right(cardBorder)
  readonly property int by: Border.top(cardBorder) + Border.bottom(cardBorder)
  readonly property int headerH: Math.round(Style.font.body + Style.spacing.md * 2 + Style.spacing.xs * 2)
  readonly property int footerH: headerH

  // ---------------------------------------------------------------- fan
  readonly property int fanIcon: Style.space(48)
  readonly property int fanRow: fanIcon + Style.space(10)
  readonly property int fanLabel: Style.space(220)
  readonly property int fanGap: Style.space(10)
  // Every fan follows the same large circle, its radius counted in rows: a
  // short one stays nearly upright, and a longer one leans further along
  // the same curve instead of squeezing the whole bend into a few rows.
  readonly property real fanRadius: 70
  function fanDrift(row) { return fanRow * row * row / (2 * fanRadius) }
  readonly property int fanArc: Math.ceil(fanDrift(fanRows - 1))
  readonly property var fanFiles: files.slice(0, fanMax)
  readonly property int fanRows: fanFiles.length + 1
  readonly property int fanHalf: Math.max(fanLabel + fanGap + fanIcon / 2, fanArc + fanIcon / 2 + pad)
  // Where the stack's icon is, across this popup: the popup is centered on
  // it, but slides along the screen edge when it would run off, so the
  // fan's column is measured rather than assumed to be the middle.
  property real fanCenter: fanHalf
  function measureCenter() {
    var c = anchorCell
    if (!c || !visible || !pop.contentItem) return
    // The icon's resting center: magnification eases out as the stack
    // opens, and the fan must not chase it.
    var w = c.QsWindow.window
    var g = w.contentItem.mapToGlobal(dock.cellBaseCenter(c), 0)
    var p = pop.contentItem.mapFromGlobal(g.x, g.y)
    if (!isFinite(p.x)) return
    iconX = p.x
    fanCenter = Math.max(fanIcon / 2, Math.min(implicitWidth - fanIcon / 2 - fanArc, p.x))
  }
  // The stack icon's center across the popup, unclamped: where the grid's
  // items fly out from.
  property real iconX: implicitWidth / 2
  onVisibleChanged: if (visible) { fanCenter = fanHalf; iconX = implicitWidth / 2; centerTimer.ticks = 0; centerTimer.restart() }
  Timer {
    id: centerTimer
    property int ticks: 0
    interval: 16
    repeat: true
    onTriggered: { pop.measureCenter(); if (++ticks >= 6) stop() }
  }

  // ---------------------------------------------------------------- grid
  readonly property int gridCellW: Style.space(104)
  readonly property int gridCellH: Style.space(100)
  readonly property int gridCols: Math.max(3, Math.min(5, files.length))
  readonly property int gridRows: Math.max(1, Math.ceil(files.length / gridCols))

  // ---------------------------------------------------------------- list
  readonly property int listRowH: Math.round(Style.font.bodySmall + Style.spacing.md * 2 + Style.spacing.xs * 2)
  readonly property int listW: Style.space(320)

  readonly property int bodyH: view === "list" ? Math.min(Math.max(1, files.length), 14) * listRowH
                                               : Math.min(gridRows, 4) * gridCellH

  implicitWidth: fan ? fanHalf * 2
    : Math.round((view === "list" ? listW : gridCols * gridCellW) + pad * 2 + bx)
  implicitHeight: fan ? fanRows * fanRow + pad * 2
    : Math.round(headerH + bodyH + footerH + pad * 2 + by)

  HyprlandFocusGrab {
    active: pop.open
    windows: {
      var out = [pop]
      var w = pop.anchorCell ? pop.anchorCell.QsWindow.window : null
      if (w) out.push(w)
      return out
    }
    // A drag out of the stack leaves the grab's windows; closing would unmap
    // the drag's source mid-drag, so it waits for the drag to finish.
    onCleared: if (pop.dragging) pop.closeAfterDrag = true; else pop.close()
  }

  anchor {
    adjustment: PopupAdjustment.Slide
    edges: Edges.Top | Edges.Left
    gravity: pop.dock.popupGravity
    window: pop.anchorCell ? pop.anchorCell.QsWindow.window : null

    onAnchoring: {
      var target = pop.anchorCell
      var window = target ? target.QsWindow.window : null
      if (!window) return
      var p = pop.dock.popupAnchorPoint(target, window, pop.implicitWidth, pop.implicitHeight)
      anchor.rect.x = p.x
      anchor.rect.y = p.y
      anchor.rect.width = 1
      anchor.rect.height = 1
    }
  }


  // Makes a file draggable out of the stack, as a real file drag (a
  // text/uri-list) any app takes: the dock's Trash, a file manager, a
  // browser upload. A plain click still activates. The drag image is the
  // file's artwork, grabbed on press so it's ready when the drag starts.
  property bool dragging: false
  property bool closeAfterDrag: false

  component FileDrag: MouseArea {
    id: fd
    property var file: null
    property Item art: null
    signal activated()
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    drag.target: file ? proxy : null
    drag.threshold: Math.max(4, Style.space(6))

    onPressed: {
      if (!fd.file || !fd.art) return
      var size = Qt.size(Math.max(1, fd.art.width), Math.max(1, fd.art.height))
      fd.art.grabToImage(function (r) { proxy.Drag.imageSource = r.url }, size)
    }
    onClicked: if (!drag.active) fd.activated()
    onReleased: { proxy.x = 0; proxy.y = 0 }

    Item {
      id: proxy
      width: 1
      height: 1
      Drag.dragType: Drag.Automatic
      Drag.supportedActions: Qt.CopyAction | Qt.MoveAction
      Drag.mimeData: fd.file ? { "text/uri-list": Util.fileUrl(fd.file.p) + "\r\n", "text/plain": String(fd.file.p) } : ({})
      Drag.hotSpot.x: fd.art ? fd.art.width / 2 : 0
      Drag.hotSpot.y: fd.art ? fd.art.height / 2 : 0
      Drag.active: fd.drag.active
      Drag.onDragStarted: pop.dragging = true
      // Whatever became of it, the stack has done its job, as on macOS.
      Drag.onDragFinished: function (action) {
        proxy.x = 0
        proxy.y = 0
        pop.dragging = false
        pop.closeAfterDrag = false
        pop.close()
      }
    }
  }

  // One file's artwork: a matted thumbnail for pictures, else its icon.
  component FileArt: Item {
    property var file: null
    readonly property bool picture: pop.dock.isPicture(file)

    Rectangle {
      visible: parent.picture && img.status === Image.Ready
      anchors.centerIn: parent
      readonly property int mat: Math.max(1, Math.round(parent.width * 0.04))
      width: img.paintedWidth + mat * 2
      height: img.paintedHeight + mat * 2
      color: "white"
      radius: 2
    }

    Image {
      id: img
      anchors.fill: parent
      anchors.margins: parent.picture ? Math.round(parent.width * 0.06) : 0
      source: pop.dock.fileIconUrl(parent.file)
      sourceSize.width: Math.round(parent.width * 2)
      sourceSize.height: Math.round(parent.height * 2)
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      mipmap: true
    }
  }

  // --------------------------------------------------------------- fan
  Item {
    id: fanLayer
    visible: pop.fan
    anchors.fill: parent

    // A click on the clear space between pills folds the fan, like a
    // click anywhere else outside it.
    TapHandler { onTapped: if (pop.hotIndex < 0) pop.close() }

    Repeater {
      model: pop.fan ? pop.fanRows : 0

      delegate: Item {
        id: fanRow
        required property int index
        readonly property bool isOpen: index === pop.fanRows - 1
        readonly property var file: isOpen ? null : pop.fanFiles[index]
        readonly property bool hot: hover.hovered

        width: pop.fanHalf * 2
        height: pop.fanRow
        x: 0
        // Rises from the icon: everything starts at the bottom row and
        // spreads to its place as the fan opens.
        y: pop.implicitHeight - pop.pad - pop.fanRow * (1 + index * pop.t)
        opacity: Math.min(1, pop.t * 1.4)
        z: hot ? 2 : 0

        readonly property real iconX: pop.fanCenter + pop.fanDrift(index) * pop.t
        transform: Rotation {
          origin.x: fanRow.iconX
          origin.y: fanRow.height / 2
          // Square to the curve at this row.
          angle: fanRow.index / pop.fanRadius * 180 / Math.PI * pop.t
        }

        Item {
          id: fanArtBox
          x: Math.round(fanRow.iconX - pop.fanIcon / 2)
          anchors.verticalCenter: parent.verticalCenter
          width: pop.fanIcon
          height: pop.fanIcon
          scale: fanRow.hot ? 1.08 : 1
          Behavior on scale { NumberAnimation { duration: 100 } }

          FileArt {
            visible: !fanRow.isOpen
            anchors.fill: parent
            file: fanRow.file
          }

          Image {
            visible: fanRow.isOpen
            anchors.fill: parent
            source: pop.item ? pop.dock.itemIcon({ icon: pop.item.icon }, null) : ""
            sourceSize.width: pop.fanIcon * 2
            sourceSize.height: pop.fanIcon * 2
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
          }
        }

        Rectangle {
          id: pill
          anchors.verticalCenter: parent.verticalCenter
          anchors.right: fanArtBox.left
          anchors.rightMargin: pop.fanGap
          width: Math.min(pop.fanLabel, pillText.implicitWidth + Style.spacing.lg * 2)
          height: Math.round(Style.font.bodySmall + Style.spacing.md * 2)
          radius: height / 2
          color: fanRow.hot ? Commons.Color.accent : Util.alpha(Commons.Color.popups.background, 0.92)
          border.width: 1
          border.color: Util.alpha(Commons.Color.popups.border, 0.6)

          Text {
            textFormat: Text.PlainText
            id: pillText
            anchors.centerIn: parent
            width: Math.min(implicitWidth, pop.fanLabel - Style.spacing.lg * 2)
            text: fanRow.isOpen
              ? (pop.files.length > pop.fanMax ? (pop.files.length - pop.fanMax) + " more in Files" : "Open in Files")
              : String(fanRow.file ? fanRow.file.n : "")
            color: fanRow.hot ? Commons.Color.popups.background : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            elide: Text.ElideMiddle
          }
        }

        // Pill and icon are the target; the clear stretch to either side
        // isn't.
        Item {
          id: hit
          x: pill.x
          width: fanArtBox.x + fanArtBox.width - pill.x
          height: parent.height
          HoverHandler {
            id: hover
            cursorShape: Qt.PointingHandCursor
            onHoveredChanged: {
              if (hovered) pop.hotIndex = fanRow.index
              else if (pop.hotIndex === fanRow.index) pop.hotIndex = -1
            }
          }
          FileDrag {
            file: fanRow.file
            art: fanArtBox
            onActivated: {
              if (fanRow.isOpen) pop.openFolder()
              else pop.activateFile(fanRow.file)
            }
          }
        }
      }
    }
  }

  // --------------------------------------------------------- grid & list
  BorderSurface {
    id: card
    visible: !pop.fan
    anchors.fill: parent
    radius: Math.min(pop.dock.cardRadius, Style.cornerRadius)
    color: Util.alpha(Commons.Color.popups.background, 0.97)
    borderSpec: pop.cardBorder
    opacity: pop.t

    transform: Scale {
      readonly property real g: 0.96 + 0.04 * pop.t
      origin.x: pop.dock.edge === "left" ? 0 : pop.dock.edge === "right" ? card.width : card.width / 2
      origin.y: pop.dock.edge === "top" ? 0 : pop.dock.edge === "bottom" ? card.height : card.height / 2
      xScale: g
      yScale: g
    }

    Item {
      id: inner
      x: Border.left(pop.cardBorder) + pop.pad
      y: Border.top(pop.cardBorder) + pop.pad
      width: card.width - pop.bx - pop.pad * 2
      height: card.height - pop.by - pop.pad * 2

      // Header: back (inside a subfolder) and the folder's name.
      Item {
        id: header
        width: parent.width
        height: pop.headerH

        Text {
          textFormat: Text.PlainText
          id: backBtn
          visible: pop.trail.length > 0
          anchors.verticalCenter: parent.verticalCenter
          x: Style.spacing.md
          text: "󰁍"
          color: backHover.hovered ? Commons.Color.accent : Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          HoverHandler { id: backHover; cursorShape: Qt.PointingHandCursor }
          TapHandler { onTapped: pop.back() }
        }

        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          width: parent.width - Style.space(64)
          horizontalAlignment: Text.AlignHCenter
          text: pop.curName
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.bold: true
          elide: Text.ElideMiddle
        }
      }

      Text {
        textFormat: Text.PlainText
        visible: pop.files.length === 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: header.height + (pop.bodyH - height) / 2
        text: "Folder is empty"
        color: Util.alpha(Commons.Color.popups.text, 0.6)
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      GridView {
        id: grid
        visible: pop.view === "grid"
        y: header.height
        width: pop.gridCols * pop.gridCellW
        anchors.horizontalCenter: parent.horizontalCenter
        height: pop.bodyH
        // Clipped only when it scrolls, so items flying in from the icon show
        // on their way up rather than popping in at the edge.
        clip: pop.gridRows > 4
        boundsBehavior: Flickable.StopAtBounds
        cellWidth: pop.gridCellW
        cellHeight: pop.gridCellH
        model: pop.view === "grid" ? pop.files : []

        delegate: Item {
          id: gcell
          required property var modelData
          required property int index
          width: pop.gridCellW
          height: pop.gridCellH
          readonly property bool hot: ghover.hovered

          // Flies out of the stack's icon into its slot, macOS-style: each
          // item a beat after the one before, landing with a slight
          // overshoot. Replayed every time the stack opens, and for a
          // subfolder's items as it is entered.
          property real e: pop.open ? 0 : 1
          function play() {
            fly.stop()
            e = 0
            fly.start()
          }
          Component.onCompleted: if (pop.open) play()
          Connections {
            target: pop
            function onOpenChanged() { if (pop.open) gcell.play() }
          }
          SequentialAnimation {
            id: fly
            PauseAnimation { duration: Math.min(gcell.index, 15) * 22 }
            NumberAnimation {
              target: gcell; property: "e"; to: 1; duration: 320
              easing.type: Easing.OutBack; easing.overshoot: 0.9
            }
          }

          // Offset from the slot back to the icon, in popup coordinates:
          // the icon sits below the card's bottom edge.
          readonly property real fromX: pop.iconX - (inner.x + grid.x + x - grid.contentX + width / 2)
          readonly property real fromY: pop.implicitHeight + pop.dock.slot / 2
            - (inner.y + grid.y + y - grid.contentY + height / 2)
          opacity: Math.min(1, e * 1.6)
          transform: [
            Scale {
              origin.x: gcell.width / 2
              origin.y: gcell.height / 2
              xScale: 0.25 + 0.75 * gcell.e
              yScale: 0.25 + 0.75 * gcell.e
            },
            Translate {
              x: gcell.fromX * (1 - gcell.e)
              y: gcell.fromY * (1 - gcell.e)
            }
          ]

          Rectangle {
            anchors.fill: parent
            anchors.margins: Style.space(3)
            radius: Math.max(2, Math.round(Style.cornerRadius / 2))
            color: gcell.hot ? Util.alpha(Commons.Color.accent, 0.16) : "transparent"
          }

          FileArt {
            id: gart
            file: gcell.modelData
            width: Style.space(52)
            height: width
            anchors.horizontalCenter: parent.horizontalCenter
            y: Style.space(8)
          }

          Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: gart.bottom
            anchors.topMargin: Style.space(4)
            width: parent.width - Style.space(10)
            horizontalAlignment: Text.AlignHCenter
            text: String(gcell.modelData.n)
            color: gcell.hot ? Commons.Color.accent : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideMiddle
          }

          HoverHandler { id: ghover; cursorShape: Qt.PointingHandCursor }
          FileDrag { file: gcell.modelData; art: gart; onActivated: pop.activateFile(gcell.modelData) }
        }
      }

      ListView {
        id: list
        visible: pop.view === "list"
        y: header.height
        width: parent.width
        height: pop.bodyH
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: pop.view === "list" ? pop.files : []

        delegate: Item {
          id: lrow
          required property var modelData
          width: list.width
          height: pop.listRowH
          readonly property bool hot: lhover.hovered

          Rectangle {
            anchors.fill: parent
            radius: Math.max(2, Math.round(Style.cornerRadius / 2))
            color: lrow.hot ? Util.alpha(Commons.Color.accent, 0.16) : "transparent"
          }

          FileArt {
            id: lart
            file: lrow.modelData
            x: Style.spacing.md
            anchors.verticalCenter: parent.verticalCenter
            width: Math.round(pop.listRowH * 0.78)
            height: width
          }

          Text {
            textFormat: Text.PlainText
            anchors.left: lart.right
            anchors.leftMargin: Style.spacing.md
            anchors.right: chevron.left
            anchors.rightMargin: Style.spacing.sm
            anchors.verticalCenter: parent.verticalCenter
            text: String(lrow.modelData.n)
            color: lrow.hot ? Commons.Color.accent : Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
            elide: Text.ElideMiddle
          }

          Text {
            textFormat: Text.PlainText
            id: chevron
            anchors.right: parent.right
            anchors.rightMargin: Style.spacing.md
            anchors.verticalCenter: parent.verticalCenter
            text: lrow.modelData.d ? "󰅂" : ""
            color: Util.alpha(Commons.Color.popups.text, 0.6)
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }

          HoverHandler { id: lhover; cursorShape: Qt.PointingHandCursor }
          FileDrag { file: lrow.modelData; art: lart; onActivated: pop.activateFile(lrow.modelData) }
        }
      }

      // Footer: the folder in the file manager.
      Rectangle {
        id: footer
        y: header.height + pop.bodyH + Style.space(4)
        width: parent.width
        height: pop.footerH - Style.space(4)
        radius: Math.max(2, Math.round(Style.cornerRadius / 2))
        color: fhover.hovered ? Util.alpha(Commons.Color.accent, 0.16) : "transparent"

        Rectangle {
          width: parent.width
          height: 1
          y: -Style.space(2)
          color: Util.alpha(Commons.Color.popups.text, 0.2)
        }

        Text {
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: "󰉋  Open in Files" + (pop.view === "grid" && pop.gridRows > 4 || pop.view === "list" && pop.files.length > 14
            ? "  (" + pop.files.length + " items)" : "")
          color: fhover.hovered ? Commons.Color.accent : Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        HoverHandler { id: fhover; cursorShape: Qt.PointingHandCursor }
        TapHandler { onTapped: pop.openFolder() }
      }
    }
  }
}
