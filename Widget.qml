import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon for the tailcat QR overlay. A click shows the code for the running
// tailcat session when there is one, and for the address on the clipboard
// otherwise; the icon lights up in the accent colour while a session's address
// is known.
//
// The session file is written by bin/omarchy-tailcat (the tailcat wrapper) and
// holds "address<TAB>command", so the widget does not have to ask tailcat
// anything itself.
BarWidget {
  id: root

  moduleName: "local.tailcat"

  // The plugin directory, for calling this plugin's own bin/ helper. A bar
  // widget is not handed the manifest, so derive it from this file's URL.
  readonly property string pluginDir: decodeURIComponent(String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, ""))

  readonly property string stateFile: {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome) stateHome = Quickshell.env("HOME") + "/.local/state"
    return stateHome + "/omarchy-tailcat/session"
  }

  property string sessionAddress: ""
  property string sessionCommand: ""
  readonly property bool hasSession: sessionAddress !== ""
  readonly property color iconColor: hasSession
    ? (bar ? bar.urgent : Commons.Color.urgent)
    : (bar ? bar.barForeground : Commons.Color.foreground)

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function readSession(raw) {
    var line = String(raw || "").split("\n")[0]
    var tab = line.indexOf("\t")
    if (tab < 0) {
      sessionAddress = ""
      sessionCommand = ""
      return
    }
    sessionAddress = line.slice(0, tab).trim()
    sessionCommand = line.slice(tab + 1).trim()
  }

  function clearSession() {
    sessionAddress = ""
    sessionCommand = ""
  }

  function showQr() {
    var command = ["bash", root.pluginDir + "/bin/omarchy-tailcat-qr"]
    if (root.hasSession) command.push(root.sessionAddress)
    Quickshell.execDetached(command)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  FileView {
    id: sessionFile

    path: root.stateFile
    blockLoading: true
    printErrors: false
    watchChanges: true
    onLoaded: root.readSession(text())
    onLoadFailed: root.clearSession()
    onFileChanged: reload()
  }

  Timer {
    // watchChanges cannot see a file that did not exist when the view was
    // created, which is exactly the idle case, so poll as well. The file is
    // two short fields.
    interval: 2000
    repeat: true
    running: true
    onTriggered: sessionFile.reload()
  }

  BarIconButton {
    id: button

    anchors.fill: parent
    bar: root.bar
    tooltipText: root.hasSession ? root.sessionAddress : strings.t("widget.idle")

    iconComponent: Component {
      Item {
        QrGlyph {
          x: (parent.width - width) / 2
          y: (parent.height - height) / 2
          iconSize: button.iconSize
          color: root.iconColor
          opacity: root.hasSession ? 1.0 : 0.7
        }
      }
    }

    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) sessionFile.reload()
      else root.showQr()
    }
  }
}
