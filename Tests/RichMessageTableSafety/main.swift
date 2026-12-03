import Foundation

public struct InstantPageTableCell {
    public let colspan: Int32
    public let rowspan: Int32
}
public struct InstantPageTableRow {
    public let cells: [InstantPageTableCell]
}
func cell(_ columns: Int32 = 1, _ rows: Int32 = 1) -> InstantPageTableCell {
    return InstantPageTableCell(colspan: columns, rowspan: rows)
}
func row(_ cells: [InstantPageTableCell]) -> InstantPageTableRow {
    return InstantPageTableRow(cells: cells)
}
func check(_ rows: [InstantPageTableRow], _ expected: Bool, _ description: String) {
    precondition(instantPageTableHasSafeDimensions(rows) == expected, description)
}
check([], true, "Empty table")
check([row([cell(0, 0), cell()])], true, "Zero denotes default span")
check([row([cell(2, 2), cell()]), row([cell()])], true, "Normal merged cells")
check([row([cell(Int32.max)])], false, "Huge colspan must not enter layout loops")
check([row([cell(1, Int32.max)])], false, "Huge rowspan must not allocate span rows")
check([row([cell(Int32.max), cell(Int32.max), cell(2)])], false, "32-bit sum wraps to zero")
check([row([cell(-1), cell()])], false, "Negative colspan must not cancel size checks")
check([row([cell(1, -1)])], false, "Negative rowspan")
check([row(Array(repeating: cell(), count: 10_000))], false, "Many ordinary cells")
check(Array(repeating: row([cell()]), count: 257), false, "Excessive table height")
check([row([cell(1, 2)])], false, "Rowspan outside table")
check([row([cell(64, 2)]), row([cell()])], false, "Inherited span consumes row capacity")
check([row([cell(64)])], true, "Column boundary")
check([row([cell(64), cell()])], false, "Aggregate column overflow")
check([row([cell(), cell(2, 2)]), row([cell(2)])], false, "Overlapping merged cells")
check(Array(repeating: row(Array(repeating: cell(), count: 64)), count: 64), true, "Cell budget boundary")
check(Array(repeating: row(Array(repeating: cell(), count: 64)), count: 65), false, "Cell budget exceeded")
let begin = Date()
for _ in 0 ..< 10_000 {
    check([row([cell(Int32.max)])], false, "Repeated malicious spans")
}
precondition(Date().timeIntervalSince(begin) < 2.0, "Reject oversized spans with bounded work")
print("Rich-message table safety: 17 geometry cases and 10000 oversized inputs passed")
