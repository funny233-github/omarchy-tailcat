// Parses the module matrix printed by `omarchy-tailcat-qr --matrix`: one row of
// "0"/"1" per QR row, quiet zone included. A malformed matrix returns empty
// rather than rendering a code that cannot scan.
function parseMatrix(raw) {
  var rows = String(raw || "").trim().split(/\r?\n/).filter(function(row) { return row !== "" })
  if (rows.length === 0) return { rows: [], size: 0 }

  var size = rows[0].length
  if (size !== rows.length) return { rows: [], size: 0 }

  for (var i = 0; i < rows.length; i++) {
    if (rows[i].length !== size || !/^[01]+$/.test(rows[i])) return { rows: [], size: 0 }
  }

  return { rows: rows, size: size }
}

// The address tailcat prints on stderr:
//   # 🐈 Server listening with new address: tc...
//   # 🐈 Server listening with saved key "default": tc...
// Matched on its own shape rather than the wording around it, which the Go
// reference and the Rust port share but may reflow. The leading group keeps a
// longer word from swallowing the start of the address.
var ADDRESS_PATTERN = /(?:^|[^0-9A-Za-z_-])(tc[0-9A-Za-z_-]{32,})/

function extractAddress(line) {
  var match = String(line || "").match(ADDRESS_PATTERN)
  return match ? match[1] : ""
}

// The shell declares `property QtObject bar` on every bar widget, so its
// members cannot be resolved statically and reading them in QML would warn on
// the whole missing-property category. Looking them up here keeps the binding
// reactive (the read happens during evaluation) without that noise.
function barValue(bar, name, fallback) {
  return bar && bar[name] !== undefined ? bar[name] : fallback
}

if (typeof module !== "undefined") {
  module.exports = {
    parseMatrix: parseMatrix,
    extractAddress: extractAddress,
    barValue: barValue
  }
}
