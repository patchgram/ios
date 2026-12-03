import Foundation

/// Bounds table layout work before allocating columns or expanding untrusted cell spans.
/// Used at presentation boundaries so pages already stored in Postbox are checked too.
public func instantPageTableHasSafeDimensions(_ rows: [InstantPageTableRow]) -> Bool {
    let maximumRows = 256
    let maximumColumns = 64
    let maximumCells = 4096
    guard rows.count <= maximumRows else {
        return false
    }

    var remainingCells = maximumCells
    for (rowIndex, row) in rows.enumerated() {
        guard row.cells.count <= remainingCells else {
            return false
        }
        remainingCells -= row.cells.count
        var remainingColumns = maximumColumns
        for cell in row.cells {
            guard cell.colspan >= 0, cell.rowspan >= 0 else {
                return false
            }
            let colspan = max(1, Int(cell.colspan))
            let rowspan = max(1, Int(cell.rowspan))
            // Compare against the remaining budget before adding/multiplying any spans.
            guard colspan <= remainingColumns, rowspan <= rows.count - rowIndex else {
                return false
            }
            remainingColumns -= colspan
        }
    }

    // Include columns occupied by preceding rows' merged cells. Allocation and every
    // loop below are bounded by the validated dimensions, independent of wire integers.
    var occupied = Array(repeating: Array(repeating: false, count: maximumColumns), count: rows.count)
    for (rowIndex, row) in rows.enumerated() {
        var column = 0
        for cell in row.cells {
            while column < maximumColumns && occupied[rowIndex][column] {
                column += 1
            }
            let colspan = max(1, Int(cell.colspan))
            let rowspan = max(1, Int(cell.rowspan))
            guard colspan <= maximumColumns - column else {
                return false
            }
            for r in rowIndex ..< rowIndex + rowspan {
                for c in column ..< column + colspan {
                    guard !occupied[r][c] else {
                        return false
                    }
                    occupied[r][c] = true
                }
            }
            column += colspan
        }
    }
    return true
}
