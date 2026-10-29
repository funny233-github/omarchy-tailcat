pragma ComponentBehavior: Bound

import QtQuick
import qs.Commons

// A QR code drawn as modules, so the bar icon needs no font glyph: three
// finder squares plus a handful of data modules on an eight-module grid.
Item {
  id: root

  property real iconSize: Style.fontToken("icon", 13)
  property color color: "white"

  width: iconSize
  height: iconSize
  readonly property real unit: width / 8

  // Finder patterns: 3x3 module frames at three corners of the symbol.
  Repeater {
    model: [[0, 0], [5, 0], [0, 5]]

    Item {
      required property var modelData
      readonly property var at: modelData
      x: at[0] * root.unit
      y: at[1] * root.unit
      width: 3 * root.unit
      height: 3 * root.unit

      Rectangle {
        anchors.fill: parent
        color: "transparent"
        border.width: Math.max(1, root.unit * 0.4)
        border.color: root.color
      }

      Rectangle {
        anchors.centerIn: parent
        width: Math.max(1, root.unit)
        height: width
        color: root.color
      }
    }
  }

  // Data modules, roughly where a real symbol puts them.
  Repeater {
    model: [[3, 3], [4, 4], [6, 4], [3, 5], [5, 5], [7, 5], [4, 6], [6, 6], [5, 7], [7, 7]]

    Rectangle {
      required property var modelData
      readonly property var at: modelData
      x: at[0] * root.unit
      y: at[1] * root.unit
      width: Math.max(1, root.unit)
      height: width
      color: root.color
    }
  }
}
