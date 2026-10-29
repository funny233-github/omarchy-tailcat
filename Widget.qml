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

  readonly property string stateFile: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy-tailcat/session"
  }

  // Served before anyone types anything: 22 is the machine's own sshd, reached
  // through the tunnel. tailcat forwards, so a low port needs no privileges.
  readonly property string defaultArgs: "serve 22"

  // An entry written by an older manifest can carry args:"" — treat that, and a
  // field the user emptied, as "use the default" rather than "run bare tailcat".
  // Run a different command with no arguments by setting `command`.
  readonly property string storedArgs: String(setting("args", "") || "").trim()
  readonly property string effectiveArgs: storedArgs !== "" ? storedArgs : defaultArgs

  // A command that replaces the bundled wrapper entirely. Blank (the default)
  // runs the wrapper with --qr=off, which keeps the code in this popup instead
  // of spawning the floating overlay.
  readonly property string commandSetting: String(setting("command", "") || "").trim()

  property bool opened: false
  // Read straight off the process: a mirrored boolean is a second copy of a
  // fact Qt already tracks, and every copy is a chance for the button to
  // describe a session that is not there.
  readonly property bool running: runner.running
  property string address: ""
  property string externalAddress: ""
  // Epoch second the session file was last written. A wrapper that is killed
  // outright — a shell reload, a crashed terminal, SIGKILL — never gets to
  // delete the file, so the file alone does not prove anything is listening.
  property double sessionStamp: 0
  // PID of the wrapper that wrote the file, so a session this widget did not
  // start can still be stopped from here.
  property int sessionPid: 0
  // Bumped by the poll timer: Date.now() is not a reactive dependency, so the
  // freshness check below needs something to re-evaluate on.
  property int clockTick: 0
  property string qrAddress: ""
  property var qrRows: []
  property int qrSize: 0
  property string error: ""
  property string lastLine: ""
  property bool copied: false
  // Set while a stop is in flight, so its exit code is not reported as a crash.
  property bool stopping: false
  // Set once this run has printed an address: a session that worked and then
  // ended is a normal end, not a failure.
  property bool producedAddress: false
  // Every address this widget's own runs have printed, last one first. The
  // session file can outlive a run that was killed outright, and offering that
  // address back as "still listening" is the one thing this popup must not do.
  // Deliberately sticky across Start and Stop: a new run's address is always a
  // different one, so nothing is missed by keeping it.
  property string ownAddress: ""

  readonly property bool showingQr: qrSize > 0
  // A session started from the terminal counts too: the wrapper records it in
  // the session file the icon already watches.
  readonly property int heartbeatGrace: 20
  readonly property bool externalLive: externalAddress !== ""
    && externalAddress !== ownAddress
    && clockTick >= 0
    && (Date.now() / 1000 - sessionStamp) < heartbeatGrace
  readonly property string liveAddress: running ? address : (externalLive ? externalAddress : "")
  readonly property bool sessionLive: running || externalLive

  readonly property color foreground: Model.barValue(bar, "foreground", Commons.Color.foreground)
  readonly property color dimForeground: Qt.darker(foreground, 1.55)
  readonly property color urgent: Model.barValue(bar, "urgent", Commons.Color.urgent)
  readonly property string fontFamily: Model.barValue(bar, "fontFamily", Style.fontFamily)

  readonly property string statusText: running
    ? (showingQr ? strings.t("widget.statusListening") : strings.t("widget.statusStarting"))
    : (error !== "" ? strings.t("widget.statusFailed")
      : (externalAddress !== "" ? strings.t("widget.statusExternal") : strings.t("widget.statusIdle")))

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // The shell's PATH decides which tailcat the popup finds, and it is not the
  // terminal's PATH. Logging it once makes a mise/shim mismatch visible.
  Component.onCompleted: console.log("[tailcat] PATH=" + Quickshell.env("PATH"))

  // Every state the button depends on, in one line. The button is a derived
  // opinion about three facts, so a click that does nothing has to be readable
  // from the log alone.
  function snapshot() {
    return "sessionLive=" + root.sessionLive
      + " process=" + root.running
      + " external=" + root.externalLive
      + " address=" + (root.address === "" ? "-" : root.address)
      + " fileAddress=" + (root.externalAddress === "" ? "-" : root.externalAddress)
      + " filePid=" + root.sessionPid
      + " fileAge=" + (root.sessionStamp === 0 ? "never" : Math.round(Date.now() / 1000 - root.sessionStamp) + "s")
      + " ownAddress=" + (root.ownAddress === "" ? "-" : root.ownAddress)
      + " qr=" + (root.qrAddress === "" ? "-" : root.qrAddress)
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

  // --- tailcat -----------------------------------------------------------

  function argvForRun() {
    var argv
    if (root.commandSetting !== "") argv = root.commandSetting.split(/\s+/)
    else argv = ["/bin/bash", root.pluginDir + "/bin/omarchy-tailcat", "--qr=off"]

    var extra = String(argsField.text || "").trim()
    if (extra === "") extra = root.defaultArgs
    if (extra !== "") argv = argv.concat(extra.split(/\s+/))
    return argv
  }

  function start() {
    if (runner.running) {
      dbg("start ignored: the process is already running")
      return
    }
    error = ""
    lastLine = ""
    address = ""
    stopping = false
    producedAddress = false
    var command
    try {
      command = argvForRun()
    } catch (e) {
      error = String(e)
      return
    }
    runner.command = command
    dbg("start: " + command.join(" "))
    runner.running = true
    dbg("start: runner.running set")
    openPanel()
  }

  function stop() {
    dbg("stop clicked")
    if (runner.running) {
      stopping = true
      runner.running = false
    } else if (root.externalLive) {
      // A session this widget did not start: the bar is instantiated once per
      // monitor, and a reload can leave one instance holding a session another
      // one began. The file names that wrapper, so Stop means the same thing
      // here as it does there.
      console.log("[tailcat] stop: SIGTERM to external wrapper pid " + root.sessionPid)
      if (root.sessionPid > 0) Quickshell.execDetached(["kill", "-TERM", String(root.sessionPid)])
      externalAddress = ""
      sessionPid = 0
      sessionStamp = 0
    } else {
      return
    }
    // Stop means stop: waiting for the exit before clearing the popup leaves
    // the code on screen, and the file the wrapper may have left behind would
    // keep it there for the whole grace period. ownAddress stays, so that file
    // is recognised as this run's rather than a session someone is still using.
    address = ""
    syncQr()
  }

  // The wrapper prints the address on stderr; the same handler reads both
  // streams so a port banner or a client message cannot be mistaken for it.
  function handleLine(line) {
    var text = String(line || "")
    console.log("[tailcat] line: " + (text.length > 160 ? text.slice(0, 160) + "…" : text))
    if (text !== "") lastLine = text
    var found = Model.extractAddress(text)
    if (found === "" || found === root.address) return
    console.log("[tailcat] address: " + found)
    root.producedAddress = true
    root.ownAddress = found
    root.address = found
    root.syncQr()
  }

  function onRunnerExited(exitCode) {
    console.log("[tailcat] exited: " + exitCode + (lastLine !== "" ? " (" + lastLine + ")" : ""))
    var deliberate = root.stopping
    var worked = root.producedAddress
    root.stopping = false
    root.producedAddress = false
    address = ""
    if (!deliberate && !worked && root.qrAddress === "" && root.error === "" && root.externalAddress === "") {
      error = root.lastLine !== "" ? root.lastLine : strings.t("widget.failedWith").arg(exitCode)
      // Omarchy puts mise's wrappers first on PATH; outside an activated
      // session they fail with a bare "mise ERROR", which says nothing about
      // what to do next.
      if (/mise/i.test(root.lastLine)) error += " · " + strings.t("widget.miseHint")
    }
    syncQr()
    // The wrapper removes the session file in its own exit path, which may land
    // just after this: re-read so the icon stops claiming a live session.
    Qt.callLater(function() { sessionFile.reload() })
  }

  // --- QR ----------------------------------------------------------------

  function syncQr() {
    // liveAddress, not externalAddress: a stale session file still holds the
    // last address it was written with, and the code for it is worth nothing.
    var target = root.liveAddress
    if (target === root.qrAddress) return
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
    if (parsed.size === 0) error = strings.t("widget.qrFailed")
  }

  function copyAddress() {
    if (root.qrAddress === "") return
    // The address is base64url text, so it needs no shell quoting.
    Quickshell.execDetached(["wl-copy", root.qrAddress])
    copied = true
    copiedReset.restart()
  }

  onAddressChanged: syncQr()
  onExternalAddressChanged: syncQr()
  onRunningChanged: syncQr()
  // The session file going stale is a state change of its own: nothing else
  // fires when the last write ages out.
  onExternalLiveChanged: syncQr()

  // --- processes and state -----------------------------------------------

  Process {
    id: runner
    command: []
    stdout: SplitParser { onRead: function(line) { root.handleLine(line) } }
    stderr: SplitParser { onRead: function(line) { root.handleLine(line) } }
    onRunningChanged: console.log("[tailcat] process running -> " + running)
    onExited: function(exitCode) { root.onRunnerExited(exitCode) }
  }

  Process {
    id: matrixProc
    command: []
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.applyMatrix(text) }
  }

  Timer {
    id: copiedReset
    interval: 1600
    onTriggered: root.copied = false
  }

  FileView {
    id: sessionFile

    path: root.stateFile
    blockLoading: true
    printErrors: false
    watchChanges: true
    onLoaded: root.readSession(text())
    onLoadFailed: root.readSession("")
    onFileChanged: reload()
  }

  Timer {
    // watchChanges cannot see a file that did not exist when the view was
    // created, which is exactly the idle case, so poll as well. The file is
    // two short fields.
    interval: 2000
    repeat: true
    running: true
    onTriggered: {
      // Drives the freshness check even when the file's contents are unchanged.
      root.clockTick++
      sessionFile.reload()
    }
  }

  function readSession(raw) {
    var line = String(raw || "").split("\n")[0]
    var fields = line.split("\t")
    // address, pid, epoch, command. A file written before the timestamp
    // existed only has the first two fields, and its age is unknowable, so it
    // is treated as stale: a wrong icon is worse than a missing one.
    externalAddress = fields.length > 0 ? fields[0].trim() : ""
    sessionPid = fields.length > 1 ? Number(fields[1]) || 0 : 0
    sessionStamp = fields.length > 2 ? Number(fields[2]) || 0 : 0
  }

  // --- bar icon ----------------------------------------------------------

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button

    anchors.fill: parent
    bar: root.bar
    tooltipText: root.sessionLive ? root.liveAddress : strings.t("widget.tooltipIdle")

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
      if (buttonCode === Qt.RightButton) sessionFile.reload()
      else root.toggle()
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
            font.pixelSize: Style.fontToken("body-small", 11)
            verticalPadding: Style.spacingToken("input-padding-y", 7)

            onAccepted: if (!root.running) root.start()
            onEditingFinished: {
              // Persist only while idle: a settings write during a session is a
              // config reload nobody asked for.
              if (root.running) return
              var value = String(text || "").trim()
              if (value === root.storedArgs) return
              Quickshell.execDetached(["omarchy", "bar", "set", "local.tailcat", "args", value])
            }
            Keys.onEscapePressed: root.close()
          }

          Button {
            // The button follows the session, not this widget's own process:
            // once the icon is lit, Start would only be a lie about what is
            // listening.
            text: root.sessionLive ? strings.t("widget.stop") : strings.t("widget.start")
            bordered: true
            fontFamily: root.fontFamily
            fontSize: Style.fontToken("body-small", 11)
            foreground: root.foreground
            onClicked: {
              root.dbg("button clicked, label=" + (root.sessionLive ? "stop" : "start"))
              if (root.sessionLive) root.stop()
              else root.start()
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
          visible: root.showingQr && !root.running
          textFormat: Text.PlainText
          text: strings.t("widget.externalHint")
          color: root.dimForeground
          font.family: root.fontFamily
          font.pixelSize: Style.fontToken("caption", 10)
          wrapMode: Text.Wrap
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
          visible: !root.sessionLive && root.error === ""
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
