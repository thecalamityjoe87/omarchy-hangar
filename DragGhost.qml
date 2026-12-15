import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// An icon pulled off the dock: it follows the pointer on a full-screen,
// click-through overlay (the dock's own window ends just above the icons),
// says "Remove" once letting go would remove it, and then either shatters or
// flies back to its place.
//
// The pointer stays the dock's: the press went down there, so the compositor
// keeps sending its motion to the dock, which drives this (Dock.updateDrag).
PanelWindow {
  id: ghost

  required property var dock

  // "" hidden; "ready" mapped but empty, from the start of any drag that
  // could leave the dock, so the first frame off it isn't late; "carry",
  // "return" and "break" as above.
  property string mode: ""
  property string source: ""
  property int size: 0
  property bool armed: false
  // Icon center, in screen coordinates. `lift` eases it from the icon's
  // place in the dock to the pointer as it comes off.
  property real fromX: 0
  property real fromY: 0
  property real toX: 0
  property real toY: 0
  property real lift: 0
  readonly property real cx: fromX + (toX - fromX) * lift
  readonly property real cy: fromY + (toY - fromY) * lift

  signal landed()

  visible: mode !== ""
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}
  WlrLayershell.namespace: "omarchy-dock-drag"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  function ready(screen, iconSize) {
    stop()
    ghost.screen = screen
    ghost.source = ""
    ghost.size = iconSize
    ghost.mode = "ready"
  }

  function carryFrom(x, y) {
    fromX = x; fromY = y
    armed = false
    mode = "carry"
    liftAnim.restart()
  }

  function moveTo(x, y) { toX = x; toY = y }

  // Back to (x, y), from wherever it is now.
  function flyBack(x, y) {
    var hereX = cx, hereY = cy
    liftAnim.stop()
    lift = 0
    fromX = hereX; fromY = hereY
    toX = x; toY = y
    armed = false
    mode = "return"
    returnAnim.restart()
  }

  function shatter() {
    liftAnim.stop()
    lift = 1
    armed = false
    shards = cut(5)
    sparks = scatter(14)
    mode = "break"
    breakAnim.restart()
  }

  function stop() {
    liftAnim.stop()
    returnAnim.stop()
    breakAnim.stop()
    lift = 0
    t = 0
    armed = false
    mode = ""
    shards = []
    sparks = []
  }

  NumberAnimation { id: liftAnim; target: ghost; property: "lift"; from: 0; to: 1; duration: 110; easing.type: Easing.OutCubic }
  NumberAnimation {
    id: returnAnim
    target: ghost; property: "lift"; from: 0; to: 1; duration: 200; easing.type: Easing.OutCubic
    onFinished: { ghost.stop(); ghost.landed() }
  }

  // ------------------------------------------------------------- shatter
  //
  // The icon is cut along uneven lines into a grid of pieces. After a short
  // flinch they're thrown outward, turn, fall and fade, with a few sparks in
  // the theme's color.
  property real t: 0
  property var shards: []
  property var sparks: []
  readonly property real flinch: 0.12   // share of `t` before it breaks
  readonly property real u: Math.max(0, (t - flinch) / (1 - flinch))

  NumberAnimation {
    id: breakAnim
    target: ghost; property: "t"; from: 0; to: 1; duration: 720
    onFinished: ghost.stop()
  }

  function spread(a, b) { return a + Math.random() * (b - a) }

  function cut(n) {
    var lines = function () {
      var at = [0]
      for (var i = 1; i < n; i++) at.push((i + ghost.spread(-0.28, 0.28)) / n)
      at.push(1)
      return at
    }
    var xs = lines(), out = []
    for (var c = 0; c < n; c++) {
      var ys = lines()   // each column breaks at its own heights
      for (var r = 0; r < n; r++) {
        var mx = (xs[c] + xs[c + 1]) / 2 - 0.5, my = (ys[r] + ys[r + 1]) / 2 - 0.5
        out.push({ x: xs[c], y: ys[r], w: xs[c + 1] - xs[c], h: ys[r + 1] - ys[r],
                   vx: mx * spread(1.6, 3.2) + spread(-0.25, 0.25),
                   vy: my * spread(1.2, 2.4) - spread(0.2, 0.8),
                   spin: spread(-260, 260) })
      }
    }
    return out
  }

  function scatter(n) {
    var out = []
    for (var i = 0; i < n; i++) {
      var a = 2 * Math.PI * (i + spread(-0.3, 0.3)) / n
      out.push({ dx: Math.cos(a), dy: Math.sin(a), far: spread(0.8, 1.7), size: spread(0.05, 0.11) })
    }
    return out
  }

  Item {
    id: icon
    width: ghost.size
    height: ghost.size
    x: ghost.cx - width / 2
    y: ghost.cy - height / 2
    visible: ghost.mode !== "ready"

    Image {
      anchors.fill: parent
      source: ghost.source
      cache: false
      smooth: true
      visible: ghost.mode !== "break" || ghost.t < ghost.flinch
      // The flinch: it swells a little just before it goes.
      scale: ghost.mode === "break" ? 1 + 0.1 * ghost.t / ghost.flinch : 1
      opacity: ghost.armed ? 0.75 : 1
      Behavior on opacity { NumberAnimation { duration: 120 } }
    }

    Repeater {
      model: ghost.shards
      delegate: Item {
        id: shard
        required property var modelData
        visible: ghost.t >= ghost.flinch
        x: ghost.size * (modelData.x + modelData.vx * 0.55 * ghost.u)
        y: ghost.size * (modelData.y + modelData.vy * 0.55 * ghost.u + 1.5 * ghost.u * ghost.u)
        width: ghost.size * modelData.w
        height: ghost.size * modelData.h
        rotation: modelData.spin * ghost.u
        scale: 1 - 0.35 * ghost.u
        opacity: 1 - ghost.u * ghost.u
        clip: true
        Image {
          x: -ghost.size * shard.modelData.x
          y: -ghost.size * shard.modelData.y
          width: ghost.size
          height: ghost.size
          source: ghost.source
          cache: false
          smooth: true
        }
      }
    }

    Repeater {
      model: ghost.sparks
      delegate: Rectangle {
        required property var modelData
        readonly property real out: 1 - Math.pow(1 - ghost.u, 3)
        visible: ghost.t >= ghost.flinch
        width: Math.max(2, ghost.size * modelData.size)
        height: width
        rotation: 45
        color: ghost.dock.iconMain
        x: ghost.size * (0.5 + modelData.dx * modelData.far * out) - width / 2
        y: ghost.size * (0.5 + modelData.dy * modelData.far * out) - height / 2
        scale: 1 - ghost.u
        opacity: 1 - ghost.u
      }
    }
  }

  // The same pill as the dock's hover label.
  BorderSurface {
    visible: opacity > 0
    opacity: ghost.mode === "carry" && ghost.armed ? 1 : 0
    Behavior on opacity { NumberAnimation { duration: 120 } }
    height: ghost.dock.labelHeight
    width: Math.round(removeText.implicitWidth + Style.spacing.xxl * 2)
    x: Math.round(Math.max(Style.spacing.sm, Math.min(ghost.width - width - Style.spacing.sm, ghost.cx - width / 2)))
    y: Math.round(Math.max(Style.spacing.sm, ghost.cy - ghost.size / 2 - height - Style.spacing.sm))
    radius: Math.min(ghost.dock.cardRadius, Math.round(height / 2))
    color: Util.alpha(Commons.Color.background, 0.97)
    borderSpec: ghost.dock.tipBorder

    Text {
      textFormat: Text.PlainText
      id: removeText
      anchors.centerIn: parent
      text: "Remove"
      color: Commons.Color.tooltip.text
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }
}
