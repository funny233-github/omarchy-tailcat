pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Tailcat in the bar: click the icon, press Start, and the address tailcat
// prints on stderr arrives as a QR code in this popup, with the argument field
// above it so the command can be changed without editing a file.
//
// The process lives at this root rather than inside the popup, so closing the
// popup leaves the session listening; the icon stays accent-coloured while it
// does. The bundled wrapper (bin/omarchy-tailcat --qr=off) does the launching
// and the address printing, so the bar and the terminal agree on one
// implementation.
BarWidget {
  id: root

  moduleName: "local.tailcat"

  // A bar widget is handed settings and the bar, not the manifest, so the
  // plugin directory comes from this file's own URL.
  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, ""))

  readonly property string stateDir: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy-tailcat"
  }

  // Where systemd puts tailcat's stderr. One writer (systemd, via the unit's
  // StandardError=), one reader (this widget). Nothing in between has to create
  // a directory, resolve a path, or write a file that could end up elsewhere.
  readonly property string logFile: stateDir + "/stderr.log"

  // Served before anyone types anything: 22 is the machine's own sshd, reached
  // through the tunnel. tailcat forwards, so a low port needs no privileges.
  readonly property string defaultArgs: "serve 22"

  // An entry written by an older manifest can carry args:"" — treat that, and a
  // field the user emptied, as "use the default" rather than "run bare tailcat".
  // The service reads the same setting when the unit starts.
  readonly property string storedArgs: String(setting("args", "") || "").trim()
  readonly property string effectiveArgs: storedArgs !== "" ? storedArgs : defaultArgs

  property bool opened: false

  // The only two facts. `serviceActive` comes from systemd, which owns the
  // process; `address` comes from the file the wrapper writes. Everything the
  // popup shows is derived from these.
  property bool serviceActive: false
  property bool actionPending: false
  property string address: ""
  property string qrAddress: ""
  property var qrRows: []
  property int qrSize: 0
  property string error: ""
  property bool copied: false
  // The unit is up and still has not printed an address: either tailcat is
  // picking a relay very slowly, or it is failing somewhere the bar cannot
  // see (that output goes to the unit's journal).
  property bool stalled: false

  // One state, derived from the two facts. Everything the popup shows is a
  // projection of this: no third boolean to drift, no per-widget bookkeeping.
  //
  //   idle      the unit is down (and nothing failed)
  //   failed    the unit is down because something said why
  //   starting  the unit is up, the address has not arrived yet
  //   ready     the unit is up and there is an address to show
  readonly property string state: !serviceActive
    ? (error !== "" ? "failed" : "idle")
    : (address !== "" ? "ready" : "starting")

  readonly property bool showingQr: state === "ready" && qrSize > 0
  // An address file left behind by a stopped unit must never look live:
  // systemd decides whether anything is listening, the file only says which
  // address it is.
  readonly property string liveAddress: state === "ready" ? address : ""
  // "Starting" still counts as a session: the unit is up, the address is the
  // only thing missing, and the icon should not pretend otherwise for the two
  // to four seconds tailcat spends picking a relay.
  readonly property bool sessionLive: serviceActive

  readonly property color foreground: Model.barValue(bar, "foreground", Commons.Color.foreground)
  readonly property color dimForeground: Qt.darker(foreground, 1.55)
  readonly property color urgent: Model.barValue(bar, "urgent", Commons.Color.urgent)
  readonly property string fontFamily: Model.barValue(bar, "fontFamily", Style.fontFamily)

  readonly property string statusText: {
    if (root.state === "failed") return strings.t("widget.statusFailed")
    if (root.state === "ready") return strings.t("widget.statusListening")
    if (root.state === "starting") return strings.t("widget.statusStarting")
    return strings.t("widget.statusIdle")
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // The shell's PATH decides which tailcat the popup finds, and it is not the
  // terminal's PATH. Logging it once makes a mise/shim mismatch visible.
  Component.onCompleted: console.log("[tailcat] PATH=" + Quickshell.env("PATH"))

  // One line per event, because the popup shows a derivation and a toggle that
  // does nothing has to be readable from the journal alone.
  function snapshot() {
    return "state=" + root.state
      + " active=" + root.serviceActive
      + " pending=" + root.actionPending
      + " address=" + (root.address === "" ? "-" : root.address)
      + " qr=" + (root.qrAddress === "" ? "-" : root.qrAddress)
      + " error=" + (root.error === "" ? "-" : root.error)
  }

  function dbg(what) {
    console.log("[tailcat] " + what + " | " + root.snapshot())
  }

  // --- panel -------------------------------------------------------------

  function openPanel() {
    opened = true
    syncQr()
    Qt.callLater(function() {
      if (root.opened) panelContent.forceActiveFocus()
    })
  }

  function close() {
    opened = false
  }

  function toggle() {
    if (opened) close()
    else openPanel()
  }

  // Bar popout coordination asks the owner to hand over an open popup; there is
  // nothing to animate here, so a close is the whole hand-over.
  readonly property bool popoutSwitchClosing: false
  function closeForPopoutSwitch() {
    close()
  }

  // --- the service -------------------------------------------------------

  // systemd owns the process: it knows whether the unit is up, kills the whole
  // cgroup on stop, and gives up after TimeoutStopSec instead of waiting for
  // tailcat to finish draining. The widget only asks and observes.
  //
  // The unit is transient — created by systemd-run the moment the lever goes
  // up, collected when it goes down — so there is no unit file to install,
  // copy, or keep in sync with the plugin directory.
  readonly property string unit: "omarchy-tailcat"

  function runAction(argv) {
    if (actionPending) return false
    actionPending = true
    error = ""
    dbg("action: " + argv.join(" "))
    actionProc.command = argv
    actionProc.running = true
    return true
  }

  function start() {
    error = ""
    // A run's address arrives seconds later; until then the previous one must
    // not be offered as if it were current.
    address = ""
    syncQr()

    var argv = [
      "systemd-run", "--user", "--collect", "--unit=" + unit,
      "--description=Tailcat tunnel",
      // Stop is bounded: the whole cgroup goes, and tailcat's drain cannot
      // keep the unit alive for half a minute.
      "--property=KillMode=control-group",
      "--property=TimeoutStopSec=3",
      // The user manager's PATH is not the session's, and the wrapper needs it
      // to find the real tailcat behind mise's shims.
      "--setenv=PATH=" + Quickshell.env("PATH"),
      // tailcat prints the address on stderr; truncate: empties the log on every
      // start, so a previous run's address can never be read as this one's.
      "--property=StandardError=truncate:" + root.logFile,
      "/bin/bash", root.pluginDir + "/bin/omarchy-tailcat", "--qr=off"
    ]
    var extra = String(argsField.text || "").trim()
    if (extra === "") extra = root.defaultArgs
    argv = argv.concat(extra.split(/\s+/))

    if (runAction(argv)) openPanel()
  }

  // The lever has one job: push systemd the other way.
  function toggleService() {
    if (root.actionPending) return
    if (root.serviceActive) root.stop()
    else root.start()
  }

  function stop() {
    error = ""
    // The address is meaningless the moment the unit is asked to go down.
    address = ""
    syncQr()
    runAction(["systemctl", "--user", "stop", unit])
  }

  function poll() {
    if (pollProc.running) return
    pollProc.running = true
  }

  function onPolled(raw) {
    var state = String(raw || "").trim()
    var active = state === "active" || state === "activating" || state === "reloading"
    if (active !== root.serviceActive) {
      console.log("[tailcat] service " + (active ? "up" : "down") + " (" + state + ")")
      root.serviceActive = active
      if (!active) {
        root.address = ""
        syncQr()
      } else if (root.error !== "") {
        // The unit is up: whatever the last attempt complained about is stale.
        root.error = ""
      }
    }
  }

  // --- QR ----------------------------------------------------------------

  function syncQr() {
    // liveAddress, not externalAddress: a stale session file still holds the
    // last address it was written with, and the code for it is worth nothing.
    var target = root.liveAddress
    if (target === root.qrAddress) return
    console.log("[tailcat] qr " + (target === "" ? "cleared" : "rendering"))
    root.qrAddress = target
    root.qrSize = 0
    root.qrRows = []
    root.copied = false
    if (target === "") return
    matrixProc.command = ["/bin/bash", root.pluginDir + "/bin/omarchy-tailcat-qr", "--matrix", target]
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
    qrRows = parsed.rows
    qrSize = parsed.size
    // A matrix that parsed proves the whole pipeline works, so any pending
    // failure message (about this QR or about the start that produced it) is
    // stale by definition. No string comparison against the message it might
    // be replacing.
    if (parsed.size > 0) root.error = ""
    console.log("[tailcat] matrix " + parsed.size + "x" + parsed.rows.length
      + " modules=" + (parsed.size * parsed.size))
    if (parsed.size === 0) error = strings.t("widget.qrFailed")
  }

  function copyAddress() {
    if (root.qrAddress === "") return
    // The address is base64url text, so it needs no shell quoting.
    Quickshell.execDetached(["wl-copy", root.qrAddress])
    copied = true
    copiedReset.restart()
  }

  onLiveAddressChanged: syncQr()

  // --- processes and state -----------------------------------------------

  // is-active prints one word. A failed unit prints "failed", which is still a
  // reason to show the icon dark and let the user look at the log.
  Process {
    id: pollProc
    command: ["systemctl", "--user", "is-active", root.unit]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onPolled(text) }
    stderr: StdioCollector { waitForEnd: true }
  }

  Process {
    id: actionProc
    command: []
    stderr: StdioCollector { waitForEnd: true }
    // Covers a spawn that never produced an exit event.
    onRunningChanged: if (!running) root.actionPending = false
    onExited: function(exitCode) {
      root.actionPending = false
      if (exitCode !== 0) {
        var why = String(stderr.text || "").trim()
        root.error = why !== "" ? why : strings.t("widget.failedWith").arg(exitCode)
        console.log("[tailcat] systemctl failed: " + root.error)
      }
      root.poll()
      if (!addressProc.running) addressProc.running = true
    }
  }

  Process {
    id: matrixProc
    command: []
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyMatrix(text) }
  }

  Timer {
    id: stallTimer
    // Long enough for a slow relay pick, short enough to be useful: if the unit
    // has been up this long with no address, the reason is in its journal.
    interval: 20000
    running: root.state === "starting"
    onRunningChanged: if (!running) root.stalled = false
    onTriggered: root.stalled = root.state === "starting"
  }

  // The only thing that moves the two facts. Faster while a start is in
  // flight, because that is when both change; slower once the code is on
  // screen, because then nothing does.
  Timer {
    interval: root.actionPending || root.state === "starting" ? 500 : 2000
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: {
      root.poll()
      if (!addressProc.running) addressProc.running = true
    }
  }

  Timer {
    id: copiedReset
    interval: 1600
    onTriggered: root.copied = false
  }

  // One read per tick, rather than a watcher: `truncate:` replaces the file at
  // every start, and a watch registered on the old inode would follow it into
  // the void.
  Process {
    id: addressProc
    command: ["/bin/cat", root.logFile]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.onAddressRead(text) }
    stderr: StdioCollector { waitForEnd: true }
  }

  // The last address in the log is the one this run is listening on. Scanned
  // from the end so an older line (a client message, a restart banner) cannot
  // win over the newest one.
  function onAddressRead(raw) {
    var lines = String(raw || "").split("\n")
    var found = ""
    for (var i = lines.length - 1; i >= 0; i--) {
      var candidate = Model.extractAddress(lines[i])
      if (candidate !== "") { found = candidate; break }
    }
    if (found === root.address) return
    console.log("[tailcat] address: " + (found === "" ? "-" : found))
    root.address = found
  }

  // --- bar icon ----------------------------------------------------------

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button

    anchors.fill: parent
    bar: root.bar
    tooltipText: root.sessionLive
      ? (root.liveAddress !== "" ? root.liveAddress : root.statusText)
      : strings.t("widget.tooltipIdle")

    iconComponent: Component {
      Item {
        QrGlyph {
          x: (parent.width - width) / 2
          y: (parent.height - height) / 2
          iconSize: button.iconSize
          color: root.sessionLive ? Commons.Color.accent : root.foreground
          opacity: root.sessionLive ? 1.0 : 0.7
        }
      }
    }

    onPressed: function(buttonCode) {
      root.toggle()
    }
  }

  // --- popup -------------------------------------------------------------

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panelContent
    contentWidth: panel.fittedContentWidth(Style.space(320))
    contentHeight: panel.fittedContentHeight(panelContent.implicitHeight)

    Item {
      id: panelContent
      anchors.fill: parent
      implicitHeight: column.implicitHeight
      focus: true

      Keys.onEscapePressed: root.close()

      ColumnLayout {
        id: column
        anchors.fill: parent
        spacing: Style.space(10)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            text: strings.t("widget.title").toUpperCase()
            color: root.dimForeground
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
            font.bold: true
            font.letterSpacing: 2
          }

          Item { Layout.fillWidth: true }

          Text {
            textFormat: Text.PlainText
            text: root.statusText
            color: root.error !== "" ? root.urgent : root.dimForeground
            font.family: root.fontFamily
            font.pixelSize: Style.fontToken("caption", 10)
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          // Bound to the widget's inline shell.json setting, so a change made
          // with `omarchy bar set` shows up here, and typing then Enter (or
          // leaving the field) writes it back.
          TextField {
            id: argsField
            Layout.fillWidth: true
            text: root.effectiveArgs
            placeholderText: strings.t("widget.argsPlaceholder")
            // The service reads these when it starts, so editing them mid-run
            // would only look like it changed something.
            readOnly: root.serviceActive
            opacity: root.serviceActive ? 0.55 : 1.0
            font.pixelSize: Style.fontToken("body-small", 11)
            verticalPadding: Style.spacingToken("input-padding-y", 7)

            onAccepted: root.toggleService()
            onEditingFinished: {
              // A write while the unit is up is a config reload nobody asked
              // for; the new arguments take effect on the next start.
              if (root.serviceActive) return
              var value = String(text || "").trim()
              if (value === root.storedArgs) return
              Quickshell.execDetached(["omarchy", "bar", "set", "local.tailcat", "args", value])
            }
            Keys.onEscapePressed: root.close()
          }

          // The lever: up means the unit is up. It reads systemd's answer, so
          // it cannot describe a session that is not there.
          RowLayout {
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: strings.t("widget.serve")
              color: root.dimForeground
              font.family: root.fontFamily
              font.pixelSize: Style.fontToken("caption", 10)
            }

            ToggleSwitch {
              checked: root.serviceActive
              busy: root.actionPending
              foreground: root.foreground
              accent: Commons.Color.accent
              onToggled: {
                root.dbg("lever flipped (was " + (root.serviceActive ? "up" : "down") + ")")
                root.toggleService()
              }
            }
          }
        }

        // Every QR module is an integer-sized native rectangle: crisp, and no
        // temporary file or image cache to race.
        Rectangle {
          id: qrCanvas
          readonly property int moduleSize: root.qrSize > 0
            ? Math.max(3, Math.floor(Style.space(236) / root.qrSize))
            : 0

          visible: root.showingQr
          // A layout owns width/height: hand it the natural size instead of
          // assigning the properties the layout is going to overwrite.
          implicitWidth: root.qrSize * moduleSize
          implicitHeight: implicitWidth
          color: Commons.Color.background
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
                color: root.moduleOn(matrixRow, matrixColumn) ? root.foreground : "transparent"
              }
            }
          }
        }

        Text {
          visible: root.qrAddress !== ""
          textFormat: Text.PlainText
          text: root.qrAddress
          color: root.dimForeground
          font.family: root.fontFamily
          font.pixelSize: Style.fontToken("caption", 10)
          wrapMode: Text.WrapAnywhere
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.copyAddress()
          }
        }

        Text {
          visible: root.qrAddress !== ""
          textFormat: Text.PlainText
          text: root.copied ? strings.t("widget.copied") : strings.t("widget.copyHint")
          color: root.copied ? root.foreground : root.dimForeground
          font.family: root.fontFamily
          font.pixelSize: Style.fontToken("caption", 10)
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
        }

        Text {
          visible: root.error !== ""
          textFormat: Text.PlainText
          text: root.error
          color: root.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.fontToken("caption", 10)
          wrapMode: Text.Wrap
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
        }

        Text {
          visible: root.stalled && root.error === ""
          textFormat: Text.PlainText
          text: strings.t("widget.stalledHint")
          color: root.dimForeground
          font.family: root.fontFamily
          font.pixelSize: Style.fontToken("caption", 10)
          wrapMode: Text.Wrap
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
        }

        Text {
          visible: !root.serviceActive && root.error === ""
          textFormat: Text.PlainText
          text: strings.t("widget.idleHint")
          color: root.dimForeground
          opacity: 0.75
          font.family: root.fontFamily
          font.pixelSize: Style.fontToken("caption", 10)
          wrapMode: Text.Wrap
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
        }
      }
    }
  }
}
