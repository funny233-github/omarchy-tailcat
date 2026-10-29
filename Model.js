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

if (typeof module !== "undefined") {
  module.exports = { parseMatrix: parseMatrix }
}
