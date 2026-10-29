pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Centered tailcat address overlay: no card, just the code floating on a heavy
// scrim so it scans off any wallpaper. Esc or the scrim dismisses it.
//
// Summoned by omarchy-tailcat-qr (and therefore by omarchy-tailcat, which
// watches tailcat's stderr for the address it prints). The payload may carry
// {"address": "tc...", "command": "tailcat serve 8080"}: the address is
// encoded, the command is only labelled, never run.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property string omarchyPath: ""

  // The plugin directory, for calling this plugin's own bin/ helpers. The
  // registry records the source directory; the URL fallback covers a plugin
  // loaded straight from disk during development.
  readonly property string pluginDir: {
    var dir = root.manifest && root.manifest.__sourceDir ? String(root.manifest.__sourceDir) : ""
    if (dir !== "") return dir.replace(/\/$/, "")
    return decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, ""))
  }

  property bool opened: false
  property string address: ""
  property string command: ""
  property var qrRows: []
  property int qrSize: 0
  property string error: ""
  property bool loading: false
  property bool copied: false
  property string pendingAddress: ""

  readonly property bool showingQr: qrSize > 0 && error === ""

  // The scrim is a fixed near-black regardless of theme, so text on it needs a
  // fixed light palette, not the themed foreground.
  readonly property color onScrim: "white"
  readonly property color onScrimDim: Qt.rgba(1, 1, 1, 0.55)
  readonly property color onScrimUrgent: "#ff6b6b"
  readonly property string fontFamily: Style.fontFamily

  // Strings ship as catalogs beside this file and follow the shell language
  // live, without a restart.
  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) {}
    root.opened = true
    root.command = payload.command !== undefined ? String(payload.command) : ""
    root.copied = false
    root.error = ""
    root.qrSize = 0
    root.qrRows = []
    root.loading = false
    root.pendingAddress = ""

    var address = payload.address !== undefined ? String(payload.address).trim() : ""
    if (address === "") {
      root.address = ""
      root.error = strings.t("panel.noAddress")
    } else {
      root.generate(address)
    }

    // The window.maps hidden, so the content's `focus: true` is evaluated
    // before the surface exists and Escape would land nowhere. Re-acquire
    // after mapping.
    Qt.callLater(function() {
      if (root.opened) keyCatcher.forceActiveFocus()
    })
  }

  function close() {
    root.opened = false
    root.pendingAddress = ""
    if (matrixProc.running) matrixProc.running = false
    root.address = ""
    root.command = ""
    root.qrSize = 0
    root.qrRows = []
    root.error = ""
    root.loading = false
    root.copied = false
  }

  function dismiss() {
    // Clear local state first, then tell the host, because the host's hide()
    // calls close() and may unload this item.
    var host = root.shell && typeof root.shell.hide === "function" ? root.shell : null
    var id = (root.manifest && root.manifest.id) || "local.tailcat"
    root.close()
    if (host) host.hide(id)
  }

  function generate(address) {
    if (matrixProc.running) {
      // A run in flight belongs to an earlier summon: drop its output and let
      // onExited start this one.
      root.pendingAddress = address
      if (matrixProc.running) matrixProc.running = false
      return
    }
    root.address = address
    root.qrSize = 0
    root.qrRows = []
    root.error = ""
    root.loading = true
    // Through bash so a checkout that lost the executable bit still works.
    matrixProc.command = ["/bin/bash", root.pluginDir + "/bin/omarchy-tailcat-qr", "--matrix", address]
    matrixProc.running = true
  }

  // A delegate can be evaluated while the matrix is being replaced, so read
  // defensively instead of trusting the row to be there.
  function moduleOn(row, column) {
    var line = root.qrRows[row]
    return typeof line === "string" && line.charAt(column) === "1"
  }

  function applyMatrix(raw) {
    var parsed = Model.parseMatrix(raw)
    root.qrRows = parsed.rows
    root.qrSize = parsed.size
    if (parsed.size > 0) root.error = ""
  }

  function copyAddress() {
    if (root.address === "") return
    // The address is base64url text, so it needs no shell quoting.
    Quickshell.execDetached(["wl-copy", root.address])
    root.copied = true
    copiedReset.restart()
  }

  Timer {
    id: copiedReset
    interval: 1600
    onTriggered: root.copied = false
  }

  // The helper owns the QR encoding (and the quiet zone), so the shell only
  // has to draw the matrix it prints.
  Process {
    id: matrixProc
    command: []
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (root.opened && root.pendingAddress === "") root.applyMatrix(text)
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (root.opened && root.pendingAddress === "" && root.qrSize === 0) root.error = String(text || "").trim()
    }
    onExited: function(exitCode) {
      root.loading = false
      if (root.pendingAddress !== "") {
        var next = root.pendingAddress
        root.pendingAddress = ""
        Qt.callLater(function() { if (root.opened) root.generate(next) })
        return
      }
      if (!root.opened) return
      if (exitCode !== 0 || root.qrSize === 0) {
        root.qrSize = 0
        root.qrRows = []
        if (root.error === "") root.error = strings.t("panel.qrFailed")
      }
    }
  }

  OverlayWindow {
    shown: root.opened
    WlrLayershell.namespace: "omarchy-tailcat-qr"

    // Deep scrim: the floating code needs the backdrop to carry the contrast
    // on any wallpaper.
    Rectangle {
      anchors.fill: parent
      color: Qt.rgba(0, 0, 0, 0.78)

      MouseArea {
        anchors.fill: parent
        onClicked: root.dismiss()
      }
    }

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true

      Keys.onEscapePressed: root.dismiss()
      Keys.onReturnPressed: root.copyAddress()
      Keys.onEnterPressed: root.copyAddress()

      Item {
        anchors.centerIn: parent
        width: content.implicitWidth
        height: content.implicitHeight
        // Narrow or heavily scaled outputs: shrink the whole card rather than
        // clipping it at the screen edge.
        scale: Math.min(1,
          (keyCatcher.width - Style.space(32)) / Math.max(1, width),
          (keyCatcher.height - Style.space(32)) / Math.max(1, height))

        // Swallow clicks so only the scrim outside the content dismisses.
        MouseArea { anchors.fill: parent; onClicked: {} }

        ColumnLayout {
          id: content
          anchors.fill: parent
          spacing: Style.space(12)

          Text {
            textFormat: Text.PlainText
            text: strings.t("panel.title").toUpperCase()
            color: root.onScrimDim
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
            font.bold: true
            font.letterSpacing: 2
            Layout.maximumWidth: Style.space(320)
            Layout.alignment: Qt.AlignHCenter
            horizontalAlignment: Text.AlignHCenter
          }

          // Every QR module is an integer-sized native rectangle. This stays
          // crisp, needs no temporary files, and cannot race an image cache.
          // Only dark modules paint, so the white canvas keeps its rounded
          // corners; the quiet zone baked into the matrix keeps the code clear
          // of them.
          Rectangle {
            id: qrCanvas
            readonly property int moduleSize: root.qrSize > 0
              ? Math.max(4, Math.floor(Style.space(248) / root.qrSize))
              : 0

            visible: root.showingQr
            // A layout owns width/height: hand it the natural size instead of
            // assigning the properties the layout is going to overwrite.
            implicitWidth: root.qrSize * moduleSize
            implicitHeight: implicitWidth
            color: "white"
            radius: Style.cornerRadius
            Layout.alignment: Qt.AlignHCenter

            Grid {
              anchors.fill: parent
              columns: root.qrSize
              // A mirrored QR code does not scan: modules stay left to right in
              // right-to-left languages too.
              LayoutMirroring.enabled: false

              Repeater {
                model: root.qrSize * root.qrSize

                Rectangle {
                  required property int index
                  readonly property int matrixRow: Math.floor(index / root.qrSize)
                  readonly property int matrixColumn: index % root.qrSize

                  width: qrCanvas.moduleSize
                  height: qrCanvas.moduleSize
                  color: root.moduleOn(matrixRow, matrixColumn) ? "#111111" : "transparent"
                }
              }
            }
          }

          Text {
            visible: root.loading && !root.showingQr
            text: strings.t("panel.loading")
            textFormat: Text.PlainText
            color: root.onScrimDim
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("body-small", 11)
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
          }

          Text {
            visible: root.error !== ""
            text: root.error
            textFormat: Text.PlainText
            color: root.onScrimUrgent
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("body-small", 11)
            wrapMode: Text.Wrap
            Layout.fillWidth: true
            Layout.maximumWidth: Style.space(320)
            horizontalAlignment: Text.AlignHCenter
          }

          Text {
            visible: root.showingQr
            text: strings.t("panel.scan")
            textFormat: Text.PlainText
            color: root.onScrimDim
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("body-small", 11)
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
          }

          // The address doubles as the copy target: sharing it by hand is the
          // other half of what the code is for.
          Text {
            id: addressText
            visible: root.address !== ""
            textFormat: Text.PlainText
            text: root.address
            color: root.onScrim
            opacity: 0.75
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
            wrapMode: Text.WrapAnywhere
            Layout.fillWidth: true
            Layout.maximumWidth: Style.space(320)
            horizontalAlignment: Text.AlignHCenter

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.copyAddress()
            }
          }

          Text {
            visible: root.address !== ""
            textFormat: Text.PlainText
            text: root.copied ? strings.t("panel.copied") : strings.t("panel.copyHint")
            color: root.copied ? root.onScrim : root.onScrimDim
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
          }

          Text {
            visible: root.command !== ""
            textFormat: Text.PlainText
            text: root.command
            color: root.onScrimDim
            opacity: 0.8
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
            elide: Text.ElideMiddle
            Layout.fillWidth: true
            Layout.maximumWidth: Style.space(320)
            horizontalAlignment: Text.AlignHCenter
          }

          Text {
            visible: root.showingQr
            textFormat: Text.PlainText
            text: strings.t("panel.closeHint")
            color: root.onScrimDim
            opacity: 0.55
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
          }
        }
      }
    }
  }
}
