import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

Item {
  id: service

  property var shell: null
  property var manifest: null
  property string omarchyPath: ""

  readonly property string home: Quickshell.env("HOME")
  readonly property string statePath: home + "/.local/state/omarchy/tetris-widget.json"

  property bool widgetVisible: true
  property string paletteId: "aurora"
  property string glassMode: "frosted"
  property string sizeMode: "mini"     // mini | large
  property bool soundEnabled: false    // muted by default
  property string audioProfile: "off"   // off | pulse | riff | rubber | glassline (needs SuperCollider)
  property bool alwaysOnTop: false
  property int savedX: -1
  property int savedY: -1
  property int highScore: 0
  property bool loaded: false

  function applyStateText(raw) {
    if (!raw || !raw.trim()) {
      loaded = true
      return
    }
    try {
      var data = JSON.parse(raw)
      if (!data || typeof data !== "object") return
      if (typeof data.visible === "boolean") widgetVisible = data.visible
      if (typeof data.paletteId === "string" && data.paletteId.length > 0) paletteId = data.paletteId
      if (typeof data.glassMode === "string" && data.glassMode.length > 0) glassMode = data.glassMode
      if (data.sizeMode === "mini" || data.sizeMode === "large") sizeMode = data.sizeMode
      if (typeof data.soundEnabled === "boolean") soundEnabled = data.soundEnabled
      if (data.audioProfile === "off" || data.audioProfile === "pulse" || data.audioProfile === "riff" || data.audioProfile === "rubber" || data.audioProfile === "glassline") audioProfile = data.audioProfile
      if (typeof data.alwaysOnTop === "boolean") alwaysOnTop = data.alwaysOnTop
      if (typeof data.x === "number" && isFinite(data.x)) savedX = Math.round(data.x)
      if (typeof data.y === "number" && isFinite(data.y)) savedY = Math.round(data.y)
      if (typeof data.highScore === "number" && isFinite(data.highScore) && data.highScore >= 0) {
        highScore = Math.max(highScore, Math.floor(data.highScore))
      }
    } catch (e) {
      console.warn("tonydeagle.tetris: failed to parse state json:", e)
    }
    loaded = true
  }

  function saveState() {
    var payload = {
      visible: widgetVisible,
      paletteId: paletteId,
      glassMode: glassMode,
      sizeMode: sizeMode,
      soundEnabled: soundEnabled,
      audioProfile: audioProfile,
      alwaysOnTop: alwaysOnTop,
      x: savedX,
      y: savedY,
      highScore: highScore
    }
    stateFile.setText(JSON.stringify(payload, null, 2) + "\n")
  }

  function mergeSettings(patch) {
    if (!patch || typeof patch !== "object") return
    if (typeof patch.visible === "boolean") widgetVisible = patch.visible
    if (typeof patch.paletteId === "string") paletteId = patch.paletteId
    if (typeof patch.glassMode === "string") glassMode = patch.glassMode
    if (patch.sizeMode === "mini" || patch.sizeMode === "large") sizeMode = patch.sizeMode
    if (typeof patch.soundEnabled === "boolean") soundEnabled = patch.soundEnabled
    if (patch.audioProfile === "off" || patch.audioProfile === "pulse" || patch.audioProfile === "riff" || patch.audioProfile === "rubber" || patch.audioProfile === "glassline") audioProfile = patch.audioProfile
    if (typeof patch.alwaysOnTop === "boolean") alwaysOnTop = patch.alwaysOnTop
    if (typeof patch.x === "number") savedX = Math.round(patch.x)
    if (typeof patch.y === "number") savedY = Math.round(patch.y)
    if (typeof patch.highScore === "number") highScore = Math.max(highScore, Math.floor(patch.highScore))
    saveState()
  }

  FileView {
    id: stateFile
    path: service.statePath
    watchChanges: false
    printErrors: false
    onLoaded: service.applyStateText(text())
    onLoadFailed: service.loaded = true
  }

  // Mount the widget on the primary/first screen
  TetrisWidget {
    id: widget
    screen: Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
    widgetVisible: service.widgetVisible
    paletteId: service.paletteId
    glassMode: service.glassMode
    sizeMode: service.sizeMode
    soundEnabled: service.soundEnabled
    audioProfile: service.audioProfile
    alwaysOnTop: service.alwaysOnTop
    savedX: service.savedX
    savedY: service.savedY
    highScore: service.highScore
    onSettingsModified: function(patch) { service.mergeSettings(patch) }
  }

  // IPC commands:
  //   omarchy-shell tonydeagle.tetris toggle
  //   omarchy-shell tonydeagle.tetris toggleLayer
  //   omarchy-shell tonydeagle.tetris toggleSound
  //   omarchy-shell tonydeagle.tetris size <mini|large>
  //   omarchy-shell tonydeagle.tetris resetPosition
  //   omarchy-shell tonydeagle.tetris palette <aurora|omarchy|cyber|sunset|frosted>
  //   omarchy-shell tonydeagle.tetris audioProfile <off|pulse|riff|rubber|glassline>
  ShellIpc {
    target: "tonydeagle.tetris"

    function toggle(): string {
      service.mergeSettings({ visible: !service.widgetVisible })
      return service.widgetVisible ? "shown" : "hidden"
    }

    function open(): string {
      service.mergeSettings({ visible: true })
      return "shown"
    }

    function close(): string {
      service.mergeSettings({ visible: false })
      return "hidden"
    }

    function toggleLayer(): string {
      service.mergeSettings({ alwaysOnTop: !service.alwaysOnTop })
      return service.alwaysOnTop ? "top" : "bottom"
    }

    function toggleSound(): string {
      service.mergeSettings({ soundEnabled: !service.soundEnabled })
      return service.soundEnabled ? "on" : "muted"
    }

    function size(mode: string): string {
      var clean = String(mode || "").trim().toLowerCase()
      if (clean !== "mini" && clean !== "large") return "invalid size"
      service.mergeSettings({ sizeMode: clean })
      return clean
    }

    function resetPosition(): string {
      widget.resetPosition()
      return "ok"
    }

    function audioProfile(name: string): string {
      var clean = String(name || "").trim().toLowerCase()
      if (clean !== "off" && clean !== "pulse" && clean !== "riff" && clean !== "rubber" && clean !== "glassline") return "invalid profile"
      service.mergeSettings({ audioProfile: clean })
      return clean
    }

    function palette(name: string): string {
      var clean = String(name || "").trim().toLowerCase()
      if (["aurora", "omarchy", "cyber", "sunset", "frosted"].indexOf(clean) === -1) {
        return "invalid palette"
      }
      service.mergeSettings({ paletteId: clean })
      return clean
    }
  }
}
