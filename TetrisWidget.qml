import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "TetrisEngine.js" as Engine

PanelWindow {
  id: win

  // Persisted settings & state owned by Service.qml
  property bool widgetVisible: true
  property string paletteId: "aurora"
  property string glassMode: "frosted" // clear | frosted | deep
  property string sizeMode: "mini"     // mini | large
  property bool soundEnabled: false    // muted by default
  property string audioProfile: "off"   // off | pulse | riff | rubber | glassline (needs SuperCollider)
  property bool musicMissing: false    // set when the bridge reports sclang is not installed
  readonly property bool musicWanted: widgetVisible && audioProfile !== "off" && !musicMissing
  onAudioProfileChanged: if (audioflo && audioflo.running) audioTrigger("go")
  property bool alwaysOnTop: false
  property int savedX: -1
  property int savedY: -1
  property int highScore: 0

  signal settingsModified(var patch)

  // Internal UI state
  property bool startupSettled: false
  property bool releasingFocus: false
  property bool dragging: false
  property bool styleDrawerOpen: false
  property bool pendingUnmuteChime: false
  property var game: Engine.createGame(win.highScore)
  property int renderTick: 0
  property int lockMoves: 0
  property real clearFlashProgress: 0
  property string bannerText: ""
  property real bannerOpacity: 0

  // Proportional sizing for Mini vs Large (1 size bigger)
  readonly property bool isLarge: sizeMode === "large"
  readonly property int cellSize: isLarge ? 24 : 18
  readonly property int boardW: Engine.COLS * cellSize
  readonly property int boardH: Engine.ROWS * cellSize
  readonly property int sideW: isLarge ? 108 : 82
  readonly property int sideGap: isLarge ? 9 : 7
  readonly property int cardPad: isLarge ? 15 : 12
  readonly property int colGap: isLarge ? 12 : 10
  readonly property int headerH: isLarge ? 30 : 26
  readonly property int controlsH: isLarge ? 34 : 28
  readonly property int headerBtnW: isLarge ? 25 : 20
  readonly property int headerBtnH: isLarge ? 24 : 20
  readonly property int cardW: boardW + sideW + cardPad * 2 + colGap
  readonly property int cardH: boardH + headerH + controlsH + cardPad * 2 + 44
  readonly property int innerW: cardW - cardPad * 2

  // Active color palette (supports both curated glass palettes and live Omarchy sync)
  readonly property var activePalette: Engine.getPalette(paletteId)
  readonly property bool useSystemTheme: !!activePalette.useSystemTheme
  readonly property color surfaceBase: useSystemTheme ? Commons.Color.background : activePalette.surface
  readonly property color wellBase: useSystemTheme ? Qt.darker(Commons.Color.background, 1.35) : activePalette.well
  readonly property color accentColor: useSystemTheme ? Commons.Color.accent : activePalette.accent
  readonly property color accentAltColor: useSystemTheme ? Commons.Color.warning : activePalette.accentAlt
  readonly property color textColor: useSystemTheme ? Commons.Color.foreground : activePalette.text
  readonly property color mutedColor: useSystemTheme ? Commons.Color.muted : activePalette.muted
  readonly property var pieceColors: {
    if (!useSystemTheme) return activePalette.pieces
    return {
      I: Commons.Color.accent.toString(),
      O: Commons.Color.warning.toString(),
      T: Qt.lighter(Commons.Color.accent, 1.25).toString(),
      S: "#4ade80",
      Z: Commons.Color.urgent.toString(),
      J: "#60a5fa",
      L: "#fb923c"
    }
  }
  readonly property real cardAlpha: glassMode === "clear" ? 0.36 : (glassMode === "deep" ? 0.72 : 0.52)
  readonly property real wellAlpha: glassMode === "clear" ? 0.28 : (glassMode === "deep" ? 0.56 : 0.40)

  readonly property string gamePhase: (renderTick >= 0 && game) ? game.phase : "ready"
  readonly property int currentScore: (renderTick >= 0 && game) ? game.score : 0
  readonly property int currentBest: Math.max(highScore, (renderTick >= 0 && game) ? game.highScore : 0)
  readonly property int currentLevel: (renderTick >= 0 && game) ? game.level : 1
  readonly property int currentLines: (renderTick >= 0 && game) ? game.lines : 0
  readonly property string currentHold: (renderTick >= 0 && game) ? game.holdType : ""
  readonly property bool currentHoldUsed: (renderTick >= 0 && game) ? game.holdUsed : false
  readonly property var currentNext: (renderTick >= 0 && game && game.queue) ? game.queue.slice(0, 3) : []
  readonly property bool isFocused: keyCatcher.activeFocus

  visible: widgetVisible
  color: "transparent"
  surfaceFormat.opaque: false
  exclusionMode: ExclusionMode.Normal
  exclusiveZone: 0

  WlrLayershell.namespace: "omarchy-tetris"
  WlrLayershell.layer: alwaysOnTop ? WlrLayer.Top : WlrLayer.Bottom
  WlrLayershell.keyboardFocus: (!widgetVisible || !startupSettled || releasingFocus)
    ? WlrKeyboardFocus.None
    : WlrKeyboardFocus.OnDemand

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }

  mask: Region {
    item: win.dragging ? dragPlane : card
  }

  // Lazy-loaded sound engine — stays unloaded (zero streams) while muted
  Loader {
    id: audioLoader
    active: win.soundEnabled
    source: Qt.resolvedUrl("TetrisAudio.qml")
    onLoaded: {
      if (win.pendingUnmuteChime) {
        win.pendingUnmuteChime = false
        unmuteChimeTimer.restart()
      }
    }
  }

  Timer {
    id: unmuteChimeTimer
    interval: 60
    repeat: false
    onTriggered: win.playSfx("rotate")
  }

  Timer {
    id: levelUpSfxTimer
    interval: 210
    repeat: false
    onTriggered: win.playSfx("levelup")
  }

  function playSfx(kind) {
    if (!soundEnabled || !audioLoader.item) return
    audioLoader.item.play(kind)
  }

  // Optional live music (Audioflo). Off by default; nothing is spawned until a
  // Music track is picked. The bridge exits with code 3 when SuperCollider is missing.
  Process {
    id: audioflo
    command: ["python3", "-u", win.audiofloBridgePath()]
    stdinEnabled: true
    running: win.musicWanted
    onRunningChanged: {
      if (running && win.gamePhase === "playing") win.audioTrigger("go")
    }
    onExited: function(exitCode) {
      if (exitCode === 3) {
        win.musicMissing = true
        audioflo.running = Qt.binding(function() { return win.musicWanted })
        return
      }
      if (win.musicWanted)
        audiofloRestart.restart()
    }
  }

  Timer {
    id: audiofloRestart
    interval: 1500
    repeat: false
    onTriggered: audioflo.running = Qt.binding(function() { return win.musicWanted })
  }

  function audiofloBridgePath() {
    var url = Qt.resolvedUrl("audioflo/bridge.py").toString()
    if (url.indexOf("file://") === 0)
      url = decodeURIComponent(url.substring(7))
    return url
  }

  function audioTrigger(kind, profile) {
    var which = profile || audioProfile
    if (which !== "pulse" && which !== "riff" && which !== "rubber" && which !== "glassline") return
    if (!audioflo.running) return
    var level = currentLevel || 1
    audioflo.write(kind + " " + level + " " + Engine.dropIntervalMs(level) + " " + which + "\n")
  }

  function toggleSound() {
    var next = !soundEnabled
    settingsModified({ soundEnabled: next })
    if (next) {
      if (audioLoader.item) playSfx("rotate")
      else pendingUnmuteChime = true
    }
  }

  // Avoid stealing focus during shell boot
  Timer {
    id: startupSettleTimer
    interval: 260
    running: true
    repeat: false
    onTriggered: win.startupSettled = true
  }

  // Briefly drops keyboardFocus to None when user presses Esc so Hyprland
  // returns focus cleanly to the desktop/apps, then restores OnDemand.
  Timer {
    id: focusReleaseTimer
    interval: 140
    repeat: false
    onTriggered: win.releasingFocus = false
  }

  // Gravity tick — runs ONLY while actively playing
  Timer {
    id: gravityTimer
    interval: Engine.dropIntervalMs(win.currentLevel)
    running: win.visible && win.gamePhase === "playing" && win.game.clearingRows.length === 0
    repeat: true
    onTriggered: win.stepGravity()
  }

  // Modern lock delay (grace period when touching the floor)
  Timer {
    id: lockTimer
    interval: 420
    repeat: false
    onTriggered: win.commitLock()
  }

  // Brief luminous sweep before cleared rows collapse
  Timer {
    id: clearFinishTimer
    interval: 150
    repeat: false
    onTriggered: {
      var prevPhase = win.game.phase
      Engine.finishLineClear(win.game)
      win.clearFlashProgress = 0
      win.lockMoves = 0
      if (prevPhase !== "gameover" && win.game.phase === "gameover") {
        win.playSfx("gameover")
        win.audioTrigger("stop")
      }
      win.syncAndPaint()
    }
  }

  NumberAnimation {
    id: clearFlashAnim
    target: win
    property: "clearFlashProgress"
    from: 0.0
    to: 1.0
    duration: Style.duration(145)
    easing.type: Easing.OutCubic
    onRunningChanged: if (running) boardCanvas.requestPaint()
  }

  onClearFlashProgressChanged: if (game && game.clearingRows.length > 0) boardCanvas.requestPaint()

  SequentialAnimation {
    id: bannerAnim
    NumberAnimation {
      target: win
      property: "bannerOpacity"
      to: 1.0
      duration: Style.duration(130)
      easing.type: Easing.OutCubic
    }
    PauseAnimation { duration: 750 }
    NumberAnimation {
      target: win
      property: "bannerOpacity"
      to: 0.0
      duration: Style.duration(220)
      easing.type: Easing.OutCubic
    }
  }

  onHighScoreChanged: {
    if (game && highScore > game.highScore) {
      game.highScore = highScore
      renderTick++
    }
  }

  onPaletteIdChanged: boardCanvas.requestPaint()
  onGlassModeChanged: boardCanvas.requestPaint()
  onPieceColorsChanged: boardCanvas.requestPaint()
  onSizeModeChanged: {
    reclampCard()
    boardCanvas.requestPaint()
  }
  onSavedXChanged: if (!dragging && width > 0) card.x = savedX >= 0 ? clampX(savedX) : defaultX()
  onSavedYChanged: if (!dragging && height > 0) card.y = savedY >= 0 ? clampY(savedY) : defaultY()
  onWidthChanged: reclampCard()
  onHeightChanged: reclampCard()

  function reclampCard() {
    if (dragging || width <= 0 || height <= 0) return
    card.x = savedX >= 0 ? clampX(savedX) : defaultX()
    card.y = savedY >= 0 ? clampY(savedY) : defaultY()
  }

  function clampX(val) {
    var margin = 16
    var maxX = Math.max(margin, win.width - cardW - margin)
    return Math.round(Math.max(margin, Math.min(maxX, val)))
  }

  function clampY(val) {
    var topMargin = 20
    var bottomMargin = 20
    var maxY = Math.max(topMargin, win.height - cardH - bottomMargin)
    return Math.round(Math.max(topMargin, Math.min(maxY, val)))
  }

  function defaultX() {
    return clampX(win.width - cardW - 44)
  }

  function defaultY() {
    return clampY(Math.round((win.height - cardH) * 0.22))
  }

  function focusWidget() {
    releasingFocus = false
    startupSettled = true
    keyCatcher.forceActiveFocus()
  }

  function releaseFocus() {
    if (game && game.phase === "playing") {
      game.phase = "paused"
      lockTimer.stop()
      audioTrigger("stop")
      syncAndPaint()
    }
    keyCatcher.focus = false
    releasingFocus = true
    focusReleaseTimer.restart()
  }

  function persistHighScoreIfNeeded() {
    if (game && game.highScore > win.highScore) {
      win.settingsModified({ highScore: game.highScore })
    }
  }

  function triggerBanner(text) {
    if (!text) return
    bannerText = text
    bannerAnim.restart()
  }

  function syncAndPaint() {
    persistHighScoreIfNeeded()
    renderTick++
    boardCanvas.requestPaint()
  }

  function handleLockResult(res, prevLevel, prevPhase, wasHardDrop) {
    lockTimer.stop()
    lockMoves = 0
    if (res && res.cleared > 0) {
      playSfx(res.cleared >= 4 ? "tetris" : "clear")
      audioTrigger(res.cleared >= 4 ? "tetris" : "clear")
      if (game.level > prevLevel) levelUpSfxTimer.restart()
      triggerBanner(game.lastBanner)
      clearFlashProgress = 0
      clearFlashAnim.restart()
      clearFinishTimer.restart()
    } else if (prevPhase !== "gameover" && game.phase === "gameover") {
      playSfx("gameover")
      audioTrigger("stop")
    } else if (wasHardDrop) {
      playSfx("drop")
      audioTrigger("drop")
    } else if (res && res.locked) {
      playSfx("lock")
      audioTrigger("lock")
    }
    syncAndPaint()
  }

  function checkGroundLock(resetLock) {
    if (!game || game.phase !== "playing" || game.clearingRows.length > 0) {
      lockTimer.stop()
      return
    }
    if (Engine.isOnGround(game)) {
      if (resetLock && lockMoves < 8) {
        lockMoves++
        lockTimer.restart()
      } else if (!lockTimer.running) {
        lockTimer.restart()
      }
    } else {
      lockTimer.stop()
    }
  }

  function stepGravity() {
    if (!game || game.phase !== "playing" || game.clearingRows.length > 0) return
    var moved = Engine.move(game, 0, 1)
    if (moved) {
      audioTrigger("fall")
      checkGroundLock(false)
      syncAndPaint()
    } else {
      if (!lockTimer.running) lockTimer.restart()
    }
  }

  function commitLock() {
    if (!game || game.phase !== "playing" || game.clearingRows.length > 0) return
    if (!Engine.isOnGround(game)) return
    var prevLevel = game.level
    var prevPhase = game.phase
    var res = Engine.lockCurrent(game)
    handleLockResult(res, prevLevel, prevPhase, false)
  }

  function actionPlayOrResume() {
    focusWidget()
    styleDrawerOpen = false
    if (!game || game.phase === "gameover") {
      game = Engine.restartGame(win.currentBest)
      lockMoves = 0
    } else {
      game = Engine.startGame(game)
    }
    gravityTimer.restart()
    syncAndPaint()
    audioTrigger("go")
  }

  function actionTogglePause() {
    focusWidget()
    if (!game) return
    if (game.phase === "playing") {
      game.phase = "paused"
      lockTimer.stop()
      audioTrigger("stop")
    } else if (game.phase === "paused" || game.phase === "ready") {
      styleDrawerOpen = false
      game = Engine.startGame(game)
      gravityTimer.restart()
      audioTrigger("go")
    } else if (game.phase === "gameover") {
      styleDrawerOpen = false
      game = Engine.restartGame(win.currentBest)
      lockMoves = 0
      gravityTimer.restart()
      audioTrigger("go")
    }
    syncAndPaint()
  }

  function actionRestart() {
    focusWidget()
    styleDrawerOpen = false
    lockTimer.stop()
    clearFinishTimer.stop()
    game = Engine.restartGame(win.currentBest)
    lockMoves = 0
    gravityTimer.restart()
    syncAndPaint()
    audioTrigger("go")
  }

  function actionMove(dx, dy) {
    focusWidget()
    if (game.phase === "ready") actionPlayOrResume()
    if (game.phase !== "playing") return
    if (Engine.move(game, dx, dy)) {
      if (dx !== 0) playSfx("move")
      audioTrigger("key")
      checkGroundLock(dy === 0)
      syncAndPaint()
    }
  }

  function actionRotate(dir) {
    focusWidget()
    if (game.phase === "ready") actionPlayOrResume()
    if (game.phase !== "playing") return
    if (Engine.rotate(game, dir)) {
      playSfx("rotate")
      audioTrigger("key")
      checkGroundLock(true)
      syncAndPaint()
    }
  }

  function actionHardDrop() {
    focusWidget()
    if (game.phase === "ready" || game.phase === "paused") {
      actionPlayOrResume()
      return
    }
    if (game.phase === "gameover") {
      actionRestart()
      return
    }
    if (game.phase !== "playing") return
    var prevLevel = game.level
    var prevPhase = game.phase
    var res = Engine.hardDrop(game)
    handleLockResult(res, prevLevel, prevPhase, true)
  }

  function actionHold() {
    focusWidget()
    if (game.phase !== "playing") return
    var prevPhase = game.phase
    if (Engine.hold(game)) {
      var ended = prevPhase !== "gameover" && game.phase === "gameover"
      playSfx(ended ? "gameover" : "hold")
      audioTrigger(ended ? "stop" : "key")
      lockTimer.stop()
      lockMoves = 0
      syncAndPaint()
    }
  }

  function resetPosition() {
    card.x = defaultX()
    card.y = defaultY()
    settingsModified({ x: -1, y: -1 })
  }

  function actionClose() {
    styleDrawerOpen = false
    if (game && game.phase === "playing") {
      game.phase = "paused"
      lockTimer.stop()
      audioTrigger("stop")
      syncAndPaint()
    }
    keyCatcher.focus = false
    settingsModified({ visible: false })
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // Fullscreen plane used ONLY while actively dragging the card so fast pointer
  // sweeps never outrun the layer-shell input mask.
  Item {
    id: dragPlane
    anchors.fill: parent
  }

  // Main Frosted Glass Widget Card
  Item {
    id: card
    width: win.cardW
    height: win.cardH
    x: 40
    y: 80
    Component.onCompleted: win.reclampCard()

    opacity: win.visible ? 1.0 : 0.0
    scale: win.visible ? 1.0 : 0.96
    Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

    // Click anywhere on card to grab keyboard control
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton
      propagateComposedEvents: true
      onPressed: function(mouse) {
        win.focusWidget()
        mouse.accepted = false
      }
    }

    // Subtle outer accent glow ring when actively focused
    Rectangle {
      anchors.fill: parent
      anchors.margins: -2
      radius: win.isLarge ? 22 : 20
      color: "transparent"
      border.width: win.isFocused ? 2 : 0
      border.color: Util.alpha(win.accentColor, win.isFocused ? 0.34 : 0.0)
      Behavior on border.color { ColorAnimation { duration: Style.duration(160) } }
    }

    // Frosted Glass Shell Body
    Rectangle {
      id: glassBody
      anchors.fill: parent
      radius: win.isLarge ? 20 : 18
      color: Util.alpha(win.surfaceBase, win.cardAlpha)
      border.width: 1
      border.color: win.isFocused
        ? Util.alpha(win.accentColor, 0.72)
        : Qt.rgba(1, 1, 1, 0.22)
      clip: true

      Behavior on border.color { ColorAnimation { duration: Style.duration(160) } }

      // Atmospheric diagonal glass sheen overlay
      Rectangle {
        anchors.fill: parent
        radius: parent.radius
        gradient: Gradient {
          orientation: Gradient.Vertical
          GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 0.14) }
          GradientStop { position: 0.28; color: Qt.rgba(1, 1, 1, 0.03) }
          GradientStop { position: 0.72; color: Qt.rgba(0, 0, 0, 0.04) }
          GradientStop { position: 1.0; color: Util.alpha(win.accentColor, 0.09) }
        }
      }

      // Top glass specular rim highlight
      Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: 1
        anchors.leftMargin: 18
        anchors.rightMargin: 18
        height: 1
        color: Qt.rgba(1, 1, 1, 0.34)
      }

      // Keyboard Focus Scope
      FocusScope {
        id: keyCatcher
        anchors.fill: parent
        focus: true

        onActiveFocusChanged: {
          if (!activeFocus && win.game && win.game.phase === "playing") {
            win.game.phase = "paused"
            lockTimer.stop()
            win.audioTrigger("stop")
            win.syncAndPaint()
          }
        }

        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            if (win.styleDrawerOpen) {
              win.styleDrawerOpen = false
            } else {
              win.releaseFocus()
            }
            event.accepted = true
            return
          }

          if (event.key === Qt.Key_Left || event.key === Qt.Key_A) {
            win.actionMove(-1, 0)
            event.accepted = true
          } else if (event.key === Qt.Key_Right || event.key === Qt.Key_D) {
            win.actionMove(1, 0)
            event.accepted = true
          } else if (event.key === Qt.Key_Down || event.key === Qt.Key_S) {
            win.actionMove(0, 1)
            event.accepted = true
          } else if (event.key === Qt.Key_Up || event.key === Qt.Key_W || event.key === Qt.Key_X) {
            if (!event.isAutoRepeat) win.actionRotate(1)
            event.accepted = true
          } else if (event.key === Qt.Key_Z) {
            if (!event.isAutoRepeat) win.actionRotate(-1)
            event.accepted = true
          } else if (event.key === Qt.Key_Space) {
            if (!event.isAutoRepeat) win.actionHardDrop()
            event.accepted = true
          } else if (event.key === Qt.Key_C || event.key === Qt.Key_Shift) {
            if (!event.isAutoRepeat) win.actionHold()
            event.accepted = true
          } else if (event.key === Qt.Key_P || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (!event.isAutoRepeat) win.actionTogglePause()
            event.accepted = true
          } else if (event.key === Qt.Key_R) {
            if (!event.isAutoRepeat) win.actionRestart()
            event.accepted = true
          } else if (event.key === Qt.Key_M) {
            if (!event.isAutoRepeat) win.toggleSound()
            event.accepted = true
          }
        }

        Column {
          anchors.fill: parent
          anchors.margins: win.cardPad
          spacing: win.isLarge ? 10 : 8

          // ---------------- HEADER BAR (DRAG HANDLE) ----------------
          Item {
            id: headerBar
            width: parent.width
            height: win.headerH

            // Smooth drag-to-reposition anywhere on desktop
            MouseArea {
              id: dragHandle
              anchors.fill: parent
              cursorShape: win.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
              property real grabOffsetX: 0
              property real grabOffsetY: 0

              onPressed: function(mouse) {
                win.focusWidget()
                var pt = mapToItem(win.contentItem, mouse.x, mouse.y)
                grabOffsetX = pt.x - card.x
                grabOffsetY = pt.y - card.y
                win.dragging = true
              }
              onPositionChanged: function(mouse) {
                if (!win.dragging) return
                var pt = mapToItem(win.contentItem, mouse.x, mouse.y)
                card.x = win.clampX(pt.x - grabOffsetX)
                card.y = win.clampY(pt.y - grabOffsetY)
              }
              onReleased: {
                if (!win.dragging) return
                win.dragging = false
                win.settingsModified({ x: Math.round(card.x), y: Math.round(card.y) })
              }
              onCanceled: win.dragging = false
            }

            Row {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: win.isLarge ? 8 : 6

              // Mini 4-tile tetromino logo badge
              Item {
                width: win.isLarge ? 18 : 15
                height: win.isLarge ? 18 : 15
                anchors.verticalCenter: parent.verticalCenter

                readonly property int sq: win.isLarge ? 6 : 5
                Rectangle { x: parent.sq; y: 1; width: parent.sq; height: parent.sq; radius: 1.5; color: win.accentColor }
                Rectangle { x: 0; y: parent.sq + 2; width: parent.sq; height: parent.sq; radius: 1.5; color: win.accentColor; opacity: 0.75 }
                Rectangle { x: parent.sq; y: parent.sq + 2; width: parent.sq; height: parent.sq; radius: 1.5; color: win.accentColor }
                Rectangle { x: parent.sq * 2; y: parent.sq + 2; width: parent.sq; height: parent.sq; radius: 1.5; color: win.accentAltColor }
              }

              PlainText {
                text: strings.t("title")
                color: win.textColor
                font.pixelSize: win.isLarge ? 14 : 12
                font.bold: true
                font.letterSpacing: win.isLarge ? 2.4 : 1.8
                anchors.verticalCenter: parent.verticalCenter
              }

              // Live Focus Pill
              Rectangle {
                height: win.isLarge ? 18 : 16
                width: focusRow.implicitWidth + 10
                radius: 9
                anchors.verticalCenter: parent.verticalCenter
                color: win.isFocused
                  ? Util.alpha(win.accentColor, 0.22)
                  : Qt.rgba(1, 1, 1, 0.08)
                border.width: 1
                border.color: win.isFocused
                  ? Util.alpha(win.accentColor, 0.55)
                  : Qt.rgba(1, 1, 1, 0.12)

                Row {
                  id: focusRow
                  anchors.centerIn: parent
                  spacing: 4

                  Rectangle {
                    width: 5
                    height: 5
                    radius: 2.5
                    anchors.verticalCenter: parent.verticalCenter
                    color: win.isFocused ? win.accentColor : win.mutedColor
                  }

                  PlainText {
                    text: win.isFocused ? strings.t("focusLive") : strings.t("focusIdle")
                    color: win.isFocused ? win.textColor : win.mutedColor
                    font.pixelSize: win.isLarge ? 9 : 8
                    font.bold: true
                    font.letterSpacing: 0.8
                    anchors.verticalCenter: parent.verticalCenter
                  }
                }
              }
            }

            // Header Action Icons
            Row {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: win.isLarge ? 4 : 3

              // Sound Mute / Unmute (muted by default)
              Rectangle {
                width: win.headerBtnW; height: win.headerBtnH; radius: 7
                color: soundArea.containsMouse || win.soundEnabled
                  ? Util.alpha(win.accentColor, win.soundEnabled ? 0.26 : 0.16)
                  : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: win.soundEnabled ? Util.alpha(win.accentColor, 0.55) : Qt.rgba(1, 1, 1, 0.12)
                scale: soundArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                PlainText {
                  anchors.centerIn: parent
                  text: "♪"
                  color: win.soundEnabled ? win.accentColor : win.mutedColor
                  font.pixelSize: win.isLarge ? 12 : 11
                  font.bold: true
                }

                // Crisp diagonal mute slash when muted
                Rectangle {
                  visible: !win.soundEnabled
                  anchors.centerIn: parent
                  width: win.isLarge ? 14 : 12
                  height: 1.5
                  radius: 1
                  rotation: -42
                  color: win.mutedColor
                }

                MouseArea {
                  id: soundArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    win.focusWidget()
                    win.toggleSound()
                  }
                }
              }

              // Pin (Desktop vs On Top)
              Rectangle {
                width: win.headerBtnW; height: win.headerBtnH; radius: 7
                color: pinArea.containsMouse || win.alwaysOnTop
                  ? Util.alpha(win.accentColor, win.alwaysOnTop ? 0.28 : 0.16)
                  : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: win.alwaysOnTop ? Util.alpha(win.accentColor, 0.6) : Qt.rgba(1, 1, 1, 0.12)
                scale: pinArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                PlainText {
                  anchors.centerIn: parent
                  text: win.alwaysOnTop ? "▲" : "▽"
                  color: win.alwaysOnTop ? win.accentColor : win.textColor
                  font.pixelSize: win.isLarge ? 11 : 10
                  font.bold: true
                }
                MouseArea {
                  id: pinArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    win.focusWidget()
                    win.settingsModified({ alwaysOnTop: !win.alwaysOnTop })
                  }
                }
              }

              // Style / Palette / Size Drawer Toggle
              Rectangle {
                width: win.headerBtnW; height: win.headerBtnH; radius: 7
                color: styleArea.containsMouse || win.styleDrawerOpen
                  ? Util.alpha(win.accentColor, win.styleDrawerOpen ? 0.28 : 0.16)
                  : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: win.styleDrawerOpen ? Util.alpha(win.accentColor, 0.6) : Qt.rgba(1, 1, 1, 0.12)
                scale: styleArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                Rectangle {
                  width: win.isLarge ? 10 : 9
                  height: win.isLarge ? 10 : 9
                  radius: 5
                  anchors.centerIn: parent
                  color: win.accentColor
                  border.width: 1
                  border.color: Qt.rgba(1, 1, 1, 0.75)
                }
                MouseArea {
                  id: styleArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    win.focusWidget()
                    win.styleDrawerOpen = !win.styleDrawerOpen
                  }
                }
              }

              // Play / Pause
              Rectangle {
                width: win.headerBtnW; height: win.headerBtnH; radius: 7
                color: pauseArea.containsMouse
                  ? Util.alpha(win.accentColor, 0.22)
                  : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.12)
                scale: pauseArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                PlainText {
                  anchors.centerIn: parent
                  text: win.gamePhase === "playing" ? "❚❚" : "▶"
                  color: win.textColor
                  font.pixelSize: win.gamePhase === "playing" ? (win.isLarge ? 9 : 8) : (win.isLarge ? 10 : 9)
                }
                MouseArea {
                  id: pauseArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: win.actionTogglePause()
                }
              }

              // Restart
              Rectangle {
                width: win.headerBtnW; height: win.headerBtnH; radius: 7
                color: restartArea.containsMouse
                  ? Util.alpha(win.accentColor, 0.22)
                  : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.12)
                scale: restartArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                PlainText {
                  anchors.centerIn: parent
                  text: "↻"
                  color: win.textColor
                  font.pixelSize: win.isLarge ? 13 : 11
                  font.bold: true
                }
                MouseArea {
                  id: restartArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: win.actionRestart()
                }
              }

              // Close widget
              Rectangle {
                width: win.headerBtnW; height: win.headerBtnH; radius: 7
                color: closeArea.containsMouse
                  ? Util.alpha("#fb7185", 0.30)
                  : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: closeArea.containsMouse
                  ? Util.alpha("#fb7185", 0.72)
                  : Qt.rgba(1, 1, 1, 0.12)
                scale: closeArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                PlainText {
                  anchors.centerIn: parent
                  text: "✕"
                  color: closeArea.containsMouse ? "#fecdd3" : win.textColor
                  font.pixelSize: win.isLarge ? 11 : 10
                  font.bold: true
                }
                MouseArea {
                  id: closeArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: win.actionClose()
                }
              }
            }
          }

          // ---------------- MAIN GAME ROW (PLAYFIELD + SIDEBAR) ----------------
          Row {
            width: parent.width
            height: win.boardH
            spacing: win.colGap

            // Recessed Glass Playfield Well
            Rectangle {
              id: boardWell
              width: win.boardW
              height: win.boardH
              radius: win.isLarge ? 14 : 12
              color: Util.alpha(win.wellBase, win.wellAlpha)
              border.width: 1
              border.color: Qt.rgba(1, 1, 1, 0.14)
              clip: true

              Canvas {
                id: boardCanvas
                anchors.fill: parent
                renderStrategy: Canvas.Cooperative

                onPaint: {
                  var ctx = getContext("2d")
                  ctx.clearRect(0, 0, width, height)

                  var cs = win.cellSize
                  var g = win.game
                  var colors = win.pieceColors

                  // Subtle modern frosted grid
                  ctx.strokeStyle = "rgba(255, 255, 255, 0.045)"
                  ctx.lineWidth = 1
                  ctx.beginPath()
                  for (var cx = 1; cx < Engine.COLS; cx++) {
                    var lx = cx * cs + 0.5
                    ctx.moveTo(lx, 0)
                    ctx.lineTo(lx, height)
                  }
                  for (var cy = 1; cy < Engine.ROWS; cy++) {
                    var ly = cy * cs + 0.5
                    ctx.moveTo(0, ly)
                    ctx.lineTo(width, ly)
                  }
                  ctx.stroke()

                  if (!g) return

                  function drawGlassCell(col, row, hex, alpha, isGhost) {
                    if (row < 0 || row >= Engine.ROWS || col < 0 || col >= Engine.COLS) return
                    var pad = cs >= 22 ? 1.6 : 1.3
                    var bx = col * cs + pad
                    var by = row * cs + pad
                    var bw = cs - pad * 2
                    var bh = cs - pad * 2
                    var rad = cs >= 22 ? 5.2 : 4.2

                    ctx.save()
                    ctx.globalAlpha = alpha

                    if (isGhost) {
                      ctx.beginPath()
                      ctx.roundedRect(bx + 0.6, by + 0.6, bw - 1.2, bh - 1.2, rad, rad)
                      ctx.fillStyle = Util.alpha(hex, 0.13).toString()
                      ctx.fill()
                      ctx.strokeStyle = Util.alpha(hex, 0.62).toString()
                      ctx.lineWidth = 1.2
                      ctx.stroke()
                      ctx.restore()
                      return
                    }

                    // Crystal beveled gradient fill
                    ctx.beginPath()
                    ctx.roundedRect(bx, by, bw, bh, rad, rad)
                    var grad = ctx.createLinearGradient(bx, by, bx + bw, by + bh)
                    grad.addColorStop(0.0, Qt.lighter(hex, 1.26).toString())
                    grad.addColorStop(0.5, hex)
                    grad.addColorStop(1.0, Qt.darker(hex, 1.34).toString())
                    ctx.fillStyle = grad
                    ctx.fill()

                    // Inner specular glass glint along upper facet
                    ctx.beginPath()
                    ctx.roundedRect(bx + 1.5, by + 1.5, bw - 3.0, Math.max(3, bh * 0.34), rad * 0.6, rad * 0.6)
                    var shine = ctx.createLinearGradient(bx, by, bx, by + bh * 0.45)
                    shine.addColorStop(0.0, "rgba(255, 255, 255, 0.48)")
                    shine.addColorStop(1.0, "rgba(255, 255, 255, 0.04)")
                    ctx.fillStyle = shine
                    ctx.fill()

                    // Crisp glass edge outline
                    ctx.beginPath()
                    ctx.roundedRect(bx + 0.5, by + 0.5, bw - 1, bh - 1, rad, rad)
                    ctx.strokeStyle = "rgba(255, 255, 255, 0.40)"
                    ctx.lineWidth = 0.95
                    ctx.stroke()

                    ctx.restore()
                  }

                  var clearingMap = {}
                  if (g.clearingRows && g.clearingRows.length > 0) {
                    for (var k = 0; k < g.clearingRows.length; k++) clearingMap[g.clearingRows[k]] = true
                  }

                  // Locked board tiles
                  for (var r = 0; r < Engine.ROWS; r++) {
                    var isClearing = !!clearingMap[r]
                    for (var c = 0; c < Engine.COLS; c++) {
                      var cellType = g.board[r][c]
                      if (!cellType) continue
                      var tileHex = colors[cellType] || "#38e8ff"
                      drawGlassCell(c, r, tileHex, isClearing ? (1.0 - win.clearFlashProgress * 0.5) : 0.92, false)
                    }
                    if (isClearing) {
                      ctx.save()
                      var flashAlpha = Math.sin(win.clearFlashProgress * Math.PI) * 0.85
                      ctx.fillStyle = "rgba(255, 255, 255, " + flashAlpha.toFixed(3) + ")"
                      ctx.fillRect(0, r * cs, width, cs)
                      ctx.restore()
                    }
                  }

                  // Active piece + ghost piece
                  if (g.current && g.phase !== "gameover") {
                    var cur = g.current
                    var curHex = colors[cur.type] || "#38e8ff"
                    var cells = Engine.getPieceCells(cur.type, cur.rotation)
                    var ghostY = Engine.getGhostY(g)

                    if (ghostY > cur.y) {
                      for (var gi = 0; gi < cells.length; gi++) {
                        drawGlassCell(cur.x + cells[gi][0], ghostY + cells[gi][1], curHex, 0.9, true)
                      }
                    }

                    for (var pi = 0; pi < cells.length; pi++) {
                      drawGlassCell(cur.x + cells[pi][0], cur.y + cells[pi][1], curHex, 0.98, false)
                    }
                  }
                }
              }

              // Click on playfield focuses (and resumes if paused/ready)
              MouseArea {
                anchors.fill: parent
                onClicked: {
                  win.focusWidget()
                  if (win.gamePhase === "ready" || win.gamePhase === "paused") {
                    win.actionPlayOrResume()
                  }
                }
              }

              // Floating Line-Clear Score Banner
              Rectangle {
                visible: win.bannerOpacity > 0.01
                opacity: win.bannerOpacity
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.round(parent.height * 0.24 - (1.0 - win.bannerOpacity) * 10)
                width: bannerLbl.implicitWidth + 20
                height: win.isLarge ? 28 : 24
                radius: win.isLarge ? 14 : 12
                color: Util.alpha(win.surfaceBase, 0.84)
                border.width: 1
                border.color: Util.alpha(win.accentColor, 0.75)

                PlainText {
                  id: bannerLbl
                  anchors.centerIn: parent
                  text: win.bannerText
                  color: win.accentColor
                  font.pixelSize: win.isLarge ? 12 : 10
                  font.bold: true
                  font.letterSpacing: 1.0
                }
              }

              // Ready / Paused / Game Over Frosted Overlay
              Rectangle {
                id: stateOverlay
                anchors.fill: parent
                radius: parent.radius
                visible: win.gamePhase !== "playing"
                color: Util.alpha(win.wellBase, 0.62)

                Column {
                  anchors.centerIn: parent
                  spacing: win.isLarge ? 13 : 10
                  width: parent.width - 24

                  PlainText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: win.gamePhase === "gameover"
                      ? strings.t("gameover")
                      : (win.gamePhase === "paused" ? strings.t("paused") : strings.t("title"))
                    color: win.gamePhase === "gameover" ? "#fb7185" : win.textColor
                    font.pixelSize: win.isLarge ? 19 : 15
                    font.bold: true
                    font.letterSpacing: 2.2
                  }

                  PlainText {
                    visible: win.gamePhase === "gameover"
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: strings.t("score") + " " + win.currentScore
                    color: win.accentColor
                    font.pixelSize: win.isLarge ? 14 : 12
                    font.bold: true
                  }

                  // Tactile Glass CTA Button
                  Rectangle {
                    id: ctaBtn
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: win.isLarge ? 136 : 112
                    height: win.isLarge ? 36 : 30
                    radius: win.isLarge ? 18 : 15
                    color: ctaMouse.containsMouse
                      ? Util.alpha(win.accentColor, 0.36)
                      : Util.alpha(win.accentColor, 0.24)
                    border.width: 1
                    border.color: Util.alpha(win.accentColor, 0.78)
                    scale: ctaMouse.pressed ? 0.95 : 1.0
                    Behavior on scale { NumberAnimation { duration: Style.duration(90) } }

                    PlainText {
                      anchors.centerIn: parent
                      text: win.gamePhase === "gameover"
                        ? strings.t("restart")
                        : (win.gamePhase === "paused" ? strings.t("resume") : strings.t("play"))
                      color: win.textColor
                      font.pixelSize: win.isLarge ? 13 : 11
                      font.bold: true
                      font.letterSpacing: 1.5
                    }

                    MouseArea {
                      id: ctaMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        if (win.gamePhase === "gameover") win.actionRestart()
                        else win.actionPlayOrResume()
                      }
                    }
                  }

                  PlainText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: win.gamePhase === "paused"
                      ? strings.t("clickToFocus")
                      : strings.t("readyHint")
                    color: win.mutedColor
                    font.pixelSize: win.isLarge ? 11 : 9
                    horizontalAlignment: Text.AlignHCenter
                    width: parent.width
                    wrapMode: Text.WordWrap
                  }
                }
              }
            }

            // ---------------- RIGHT SIDEBAR (NEXT / HOLD / STATS) ----------------
            Column {
              width: win.sideW
              height: parent.height
              spacing: win.sideGap

              // NEXT 3 Preview Glass Card
              Rectangle {
                width: parent.width
                height: win.isLarge ? 176 : 128
                radius: win.isLarge ? 13 : 11
                color: Qt.rgba(1, 1, 1, 0.06)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.13)

                Column {
                  anchors.fill: parent
                  anchors.margins: win.isLarge ? 8 : 6
                  spacing: win.isLarge ? 5 : 3

                  PlainText {
                    text: strings.t("next")
                    color: win.mutedColor
                    font.pixelSize: win.isLarge ? 10 : 8
                    font.bold: true
                    font.letterSpacing: 1.4
                    anchors.horizontalCenter: parent.horizontalCenter
                  }

                  MiniPiece {
                    width: parent.width
                    height: win.isLarge ? 46 : 32
                    cellSize: win.isLarge ? 13 : 10
                    pieceType: win.currentNext.length > 0 ? win.currentNext[0] : ""
                    pieceColors: win.pieceColors
                  }
                  MiniPiece {
                    width: parent.width
                    height: win.isLarge ? 40 : 28
                    cellSize: win.isLarge ? 11 : 9
                    pieceType: win.currentNext.length > 1 ? win.currentNext[1] : ""
                    pieceColors: win.pieceColors
                    dimmed: false
                  }
                  MiniPiece {
                    width: parent.width
                    height: win.isLarge ? 36 : 26
                    cellSize: win.isLarge ? 10 : 8
                    pieceType: win.currentNext.length > 2 ? win.currentNext[2] : ""
                    pieceColors: win.pieceColors
                    dimmed: true
                  }
                }
              }

              // HOLD Glass Card (clickable!)
              Rectangle {
                width: parent.width
                height: win.isLarge ? 78 : 58
                radius: win.isLarge ? 13 : 11
                color: holdMouse.containsMouse
                  ? Util.alpha(win.accentColor, 0.14)
                  : Qt.rgba(1, 1, 1, 0.06)
                border.width: 1
                border.color: holdMouse.containsMouse
                  ? Util.alpha(win.accentColor, 0.45)
                  : Qt.rgba(1, 1, 1, 0.13)

                Column {
                  anchors.fill: parent
                  anchors.margins: win.isLarge ? 8 : 6
                  spacing: win.isLarge ? 4 : 2

                  PlainText {
                    text: strings.t("hold")
                    color: win.mutedColor
                    font.pixelSize: win.isLarge ? 10 : 8
                    font.bold: true
                    font.letterSpacing: 1.4
                    anchors.horizontalCenter: parent.horizontalCenter
                  }

                  MiniPiece {
                    width: parent.width
                    height: win.isLarge ? 42 : 32
                    cellSize: win.isLarge ? 13 : 10
                    pieceType: win.currentHold
                    pieceColors: win.pieceColors
                    dimmed: win.currentHoldUsed
                  }
                }

                MouseArea {
                  id: holdMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: win.actionHold()
                }
              }

              // SCORE Glass Card
              Rectangle {
                width: parent.width
                height: win.isLarge ? 60 : 46
                radius: win.isLarge ? 12 : 10
                color: Qt.rgba(1, 1, 1, 0.06)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.12)

                Column {
                  anchors.centerIn: parent
                  spacing: win.isLarge ? 2 : 1

                  PlainText {
                    text: strings.t("score")
                    color: win.mutedColor
                    font.pixelSize: win.isLarge ? 10 : 8
                    font.bold: true
                    font.letterSpacing: 1.2
                    anchors.horizontalCenter: parent.horizontalCenter
                  }
                  PlainText {
                    text: String(win.currentScore)
                    color: win.textColor
                    font.pixelSize: win.isLarge ? 17 : 13
                    font.bold: true
                    anchors.horizontalCenter: parent.horizontalCenter
                  }
                }
              }

              // BEST Glass Card
              Rectangle {
                width: parent.width
                height: win.isLarge ? 58 : 44
                radius: win.isLarge ? 12 : 10
                color: Qt.rgba(1, 1, 1, 0.05)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.10)

                Column {
                  anchors.centerIn: parent
                  spacing: win.isLarge ? 2 : 1

                  PlainText {
                    text: strings.t("best")
                    color: win.mutedColor
                    font.pixelSize: win.isLarge ? 10 : 8
                    font.bold: true
                    font.letterSpacing: 1.2
                    anchors.horizontalCenter: parent.horizontalCenter
                  }
                  PlainText {
                    text: String(win.currentBest)
                    color: win.accentColor
                    font.pixelSize: win.isLarge ? 16 : 12
                    font.bold: true
                    anchors.horizontalCenter: parent.horizontalCenter
                  }
                }
              }

              // LEVEL & LINES Glass Card
              Rectangle {
                width: parent.width
                height: win.isLarge ? 72 : 56
                radius: win.isLarge ? 12 : 10
                color: Qt.rgba(1, 1, 1, 0.05)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.10)

                Row {
                  anchors.centerIn: parent
                  spacing: win.isLarge ? 14 : 10

                  Column {
                    spacing: 2
                    PlainText {
                      text: strings.t("level")
                      color: win.mutedColor
                      font.pixelSize: win.isLarge ? 10 : 8
                      font.bold: true
                      anchors.horizontalCenter: parent.horizontalCenter
                    }
                    PlainText {
                      text: String(win.currentLevel)
                      color: win.textColor
                      font.pixelSize: win.isLarge ? 17 : 13
                      font.bold: true
                      anchors.horizontalCenter: parent.horizontalCenter
                    }
                  }

                  Rectangle {
                    width: 1
                    height: win.isLarge ? 32 : 24
                    anchors.verticalCenter: parent.verticalCenter
                    color: Qt.rgba(1, 1, 1, 0.12)
                  }

                  Column {
                    spacing: 2
                    PlainText {
                      text: strings.t("lines")
                      color: win.mutedColor
                      font.pixelSize: win.isLarge ? 10 : 8
                      font.bold: true
                      anchors.horizontalCenter: parent.horizontalCenter
                    }
                    PlainText {
                      text: String(win.currentLines)
                      color: win.textColor
                      font.pixelSize: win.isLarge ? 17 : 13
                      font.bold: true
                      anchors.horizontalCenter: parent.horizontalCenter
                    }
                  }
                }
              }
            }
          }

          // ---------------- TACTILE GLASS CONTROL BAR ----------------
          Row {
            id: controlRow
            width: parent.width
            height: win.controlsH
            spacing: win.isLarge ? 6 : 5

            readonly property int availW: width - spacing * 5
            readonly property int stdW: Math.floor(availW * 0.16)
            readonly property int dropW: Math.floor(availW * 0.19)
            readonly property int holdW: availW - stdW * 4 - dropW

            Repeater {
              model: [
                { id: "left",  label: "◀",    kind: "std" },
                { id: "down",  label: "▼",    kind: "std" },
                { id: "rot",   label: "↻",    kind: "std" },
                { id: "right", label: "▶",    kind: "std" },
                { id: "drop",  label: "⤓",    kind: "drop" },
                { id: "hold",  label: "HOLD", kind: "hold" }
              ]

              delegate: Rectangle {
                required property var modelData
                width: modelData.kind === "drop" ? controlRow.dropW : (modelData.kind === "hold" ? controlRow.holdW : controlRow.stdW)
                height: win.controlsH
                radius: win.isLarge ? 10 : 8
                color: btnArea.containsMouse
                  ? Util.alpha(win.accentColor, modelData.id === "drop" ? 0.34 : 0.20)
                  : (modelData.id === "drop" ? Util.alpha(win.accentColor, 0.16) : Qt.rgba(1, 1, 1, 0.07))
                border.width: 1
                border.color: btnArea.containsMouse || modelData.id === "drop"
                  ? Util.alpha(win.accentColor, 0.45)
                  : Qt.rgba(1, 1, 1, 0.13)
                scale: btnArea.pressed ? 0.93 : 1.0
                Behavior on scale { NumberAnimation { duration: Style.duration(80) } }

                PlainText {
                  anchors.centerIn: parent
                  text: modelData.label
                  color: win.textColor
                  font.pixelSize: modelData.id === "hold" ? (win.isLarge ? 11 : 9) : (win.isLarge ? 14 : 11)
                  font.bold: true
                }

                MouseArea {
                  id: btnArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (modelData.id === "left") win.actionMove(-1, 0)
                    else if (modelData.id === "right") win.actionMove(1, 0)
                    else if (modelData.id === "down") win.actionMove(0, 1)
                    else if (modelData.id === "rot") win.actionRotate(1)
                    else if (modelData.id === "drop") win.actionHardDrop()
                    else if (modelData.id === "hold") win.actionHold()
                  }
                }
              }
            }
          }

          // Subtle micro keybind hint strip
          PlainText {
            width: parent.width
            text: strings.t("keysHint")
            color: win.mutedColor
            font.pixelSize: win.isLarge ? 10 : 9
            horizontalAlignment: Text.AlignHCenter
            opacity: win.isFocused ? 0.92 : 0.62
          }
        }
      }

      // ---------------- SLIDE-DOWN GLASS STYLE DRAWER ----------------
      Rectangle {
        id: styleDrawer
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: win.headerH + win.cardPad + 4
        anchors.leftMargin: win.cardPad - 2
        anchors.rightMargin: win.cardPad - 2
        height: styleContent.implicitHeight + 24
        radius: 14
        visible: opacity > 0.01
        opacity: win.styleDrawerOpen ? 1.0 : 0.0
        scale: win.styleDrawerOpen ? 1.0 : 0.96
        color: Util.alpha(win.surfaceBase, 0.92)
        border.width: 1
        border.color: Util.alpha(win.accentColor, 0.48)

        Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: Style.duration(160); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

        // Absorb clicks so they don't hit the board beneath
        MouseArea { anchors.fill: parent }

        Column {
          id: styleContent
          anchors.fill: parent
          anchors.margins: 12
          spacing: 10

          // Palette Header
          PlainText {
            text: strings.t("palette")
            color: win.mutedColor
            font.pixelSize: 9
            font.bold: true
            font.letterSpacing: 1.2
          }

          // 5 Palette Swatch Pills
          Flow {
            width: parent.width
            spacing: 6

            Repeater {
              model: Engine.PALETTE_ORDER

              delegate: Rectangle {
                required property string modelData
                readonly property var pal: Engine.getPalette(modelData)
                readonly property bool selected: win.paletteId === modelData
                height: 24
                width: palRow.implicitWidth + 14
                radius: 12
                color: selected ? Util.alpha(pal.swatch, 0.28) : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: selected ? pal.swatch : Qt.rgba(1, 1, 1, 0.14)

                Row {
                  id: palRow
                  anchors.centerIn: parent
                  spacing: 5
                  Rectangle {
                    width: 8; height: 8; radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    color: pal.swatch
                  }
                  PlainText {
                    text: pal.label
                    color: win.textColor
                    font.pixelSize: 10
                    font.bold: selected
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    win.settingsModified({ paletteId: modelData })
                  }
                }
              }
            }
          }

          // Glass Opacity Row
          Column {
            width: parent.width
            spacing: 5
            PlainText {
              text: strings.t("glass")
              color: win.mutedColor
              font.pixelSize: 9
              font.bold: true
              font.letterSpacing: 1.2
            }
            Row {
              width: parent.width
              spacing: 6
              Repeater {
                model: [
                  { id: "clear", label: strings.t("glassClear") },
                  { id: "frosted", label: strings.t("glassFrosted") },
                  { id: "deep", label: strings.t("glassDeep") }
                ]
                delegate: Rectangle {
                  required property var modelData
                  readonly property bool selected: win.glassMode === modelData.id
                  width: Math.floor((styleContent.width - 12) / 3)
                  height: 24
                  radius: 8
                  color: selected ? Util.alpha(win.accentColor, 0.26) : Qt.rgba(1, 1, 1, 0.07)
                  border.width: 1
                  border.color: selected ? win.accentColor : Qt.rgba(1, 1, 1, 0.13)

                  PlainText {
                    anchors.centerIn: parent
                    text: modelData.label
                    color: win.textColor
                    font.pixelSize: 10
                    font.bold: selected
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      win.settingsModified({ glassMode: modelData.id })
                    }
                  }
                }
              }
            }
          }

          // Size (Mini / Large) & Sound (Muted / On) Row
          Row {
            width: parent.width
            spacing: 8

            // Size Selector
            Column {
              width: Math.floor((parent.width - 8) * 0.56)
              spacing: 5

              PlainText {
                text: strings.t("size")
                color: win.mutedColor
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 1.2
              }

              Row {
                width: parent.width
                spacing: 5

                Repeater {
                  model: [
                    { id: "mini",  label: strings.t("sizeMini") },
                    { id: "large", label: strings.t("sizeLarge") }
                  ]
                  delegate: Rectangle {
                    required property var modelData
                    readonly property bool selected: win.sizeMode === modelData.id
                    width: Math.floor((parent.width - 5) / 2)
                    height: 24
                    radius: 8
                    color: selected ? Util.alpha(win.accentColor, 0.26) : Qt.rgba(1, 1, 1, 0.07)
                    border.width: 1
                    border.color: selected ? win.accentColor : Qt.rgba(1, 1, 1, 0.13)

                    PlainText {
                      anchors.centerIn: parent
                      text: modelData.label
                      color: win.textColor
                      font.pixelSize: 10
                      font.bold: selected
                    }
                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        win.settingsModified({ sizeMode: modelData.id })
                      }
                    }
                  }
                }
              }
            }

            // Sound Toggle
            Column {
              width: Math.floor((parent.width - 8) * 0.44)
              spacing: 5

              PlainText {
                text: strings.t("sound")
                color: win.mutedColor
                font.pixelSize: 9
                font.bold: true
                font.letterSpacing: 1.2
              }

              Rectangle {
                width: parent.width
                height: 24
                radius: 8
                color: win.soundEnabled ? Util.alpha(win.accentColor, 0.26) : Qt.rgba(1, 1, 1, 0.07)
                border.width: 1
                border.color: win.soundEnabled ? win.accentColor : Qt.rgba(1, 1, 1, 0.13)

                PlainText {
                  anchors.centerIn: parent
                  text: win.soundEnabled ? ("♪ " + strings.t("soundOn")) : strings.t("soundOff")
                  color: win.textColor
                  font.pixelSize: 10
                  font.bold: win.soundEnabled
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: win.toggleSound()
                }
              }
            }
          }

          // Music track. Off by default; the tracks need SuperCollider (sclang).
          Column {
            width: parent.width
            spacing: 5

            PlainText {
              text: strings.t("music")
              color: win.mutedColor
              font.pixelSize: 9
              font.bold: true
              font.letterSpacing: 1.2
            }

            Row {
              width: parent.width
              spacing: 5

              Repeater {
                model: [
                  { id: "off", label: strings.t("musicOff") },
                  { id: "pulse", label: strings.t("profilePulse") },
                  { id: "riff", label: strings.t("profileRiff") },
                  { id: "rubber", label: strings.t("profileRubber") },
                  { id: "glassline", label: strings.t("profileGlassline") }
                ]
                delegate: Rectangle {
                  required property var modelData
                  readonly property bool selected: win.audioProfile === modelData.id
                  width: Math.floor((parent.width - 20) / 5)
                  height: 24
                  radius: 8
                  color: selected ? Util.alpha(win.accentColor, 0.26) : Qt.rgba(1, 1, 1, 0.07)
                  border.width: 1
                  border.color: selected ? win.accentColor : Qt.rgba(1, 1, 1, 0.13)

                  PlainText {
                    anchors.centerIn: parent
                    width: parent.width - 6
                    horizontalAlignment: Text.AlignHCenter
                    fontSizeMode: Text.HorizontalFit
                    minimumPixelSize: 7
                    text: modelData.label
                    color: win.textColor
                    font.pixelSize: 9
                    font.bold: selected
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      win.musicMissing = false
                      win.settingsModified({ audioProfile: modelData.id })
                      win.audioTrigger("go", modelData.id)
                    }
                  }
                }
              }
            }

            PlainText {
              visible: win.musicMissing && win.audioProfile !== "off"
              width: parent.width
              wrapMode: Text.WordWrap
              text: strings.t("musicNeedsSc")
              color: win.mutedColor
              font.pixelSize: 9
            }
          }

          // Layer & Reset Position Row
          Row {
            width: parent.width
            spacing: 6

            Rectangle {
              width: Math.floor((parent.width - 6) * 0.54)
              height: 26
              radius: 8
              color: Qt.rgba(1, 1, 1, 0.08)
              border.width: 1
              border.color: win.alwaysOnTop ? win.accentColor : Qt.rgba(1, 1, 1, 0.15)

              PlainText {
                anchors.centerIn: parent
                text: strings.t("layer") + ": " + (win.alwaysOnTop ? strings.t("layerFloat") : strings.t("layerDesktop"))
                color: win.textColor
                font.pixelSize: 10
                font.bold: true
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  win.settingsModified({ alwaysOnTop: !win.alwaysOnTop })
                }
              }
            }

            Rectangle {
              width: Math.floor((parent.width - 6) * 0.46)
              height: 26
              radius: 8
              color: Qt.rgba(1, 1, 1, 0.08)
              border.width: 1
              border.color: Qt.rgba(1, 1, 1, 0.15)

              PlainText {
                anchors.centerIn: parent
                text: strings.t("resetPos")
                color: win.textColor
                font.pixelSize: 10
              }
              MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  win.resetPosition()
                  win.styleDrawerOpen = false
                }
              }
            }
          }
        }
      }
    }
  }
}
