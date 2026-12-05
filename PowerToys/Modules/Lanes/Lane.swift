import CoreGraphics

/// One display's row of windows, left to right, and how far along it's scrolled. The row is made
/// of columns: a window on its own, or several stacked top to bottom and sharing a width.
/// Windows are known by the numbers the window system gives them. Distances are in points.
nonisolated struct Lane: Equatable {
    struct Column: Equatable {
        /// Top to bottom.
        var ids: [Int]
        var width: CGFloat
        /// The width the column had before a display too narrow for it made it narrower, which
        /// it has again once there's room, as when a display comes back at its full size.
        var wanted: CGFloat? = nil
        /// The width of the display that made it narrower. A window there can settle a little
        /// narrower still, as one sizing in steps does, which it keeps rather than being asked
        /// again for the display's width.
        var narrowedFor: CGFloat? = nil
    }

    enum Side: Equatable {
        case left, right
    }

    /// Whether a window is in view, or out of sight on one side.
    enum Placement: Equatable {
        case shown(x: CGFloat)
        case hidden(Side)
    }

    /// Where a window goes across: `x` points from the display's left edge, on screen or off.
    struct Place: Equatable {
        let id: Int
        let width: CGFloat
        let x: CGFloat
        let placement: Placement
    }

    /// Where a window sat, to put it back there after it's been away.
    struct Seat: Equatable {
        /// The other windows in its column, and which row it had.
        let mates: [Int]
        let row: Int
        /// The windows in the columns to its left, nearest first, and to its right.
        let before: [Int]
        let after: [Int]
        let width: CGFloat
    }

    let displayKey: String
    private(set) var columns: [Column] = []
    /// The window the row scrolls to keep in view.
    private(set) var focus: Int?
    /// The distance from the start of the row to the display's left edge.
    private(set) var offset: CGFloat = 0

    init(displayKey: String) {
        self.displayKey = displayKey
    }

    var ids: [Int] { columns.flatMap(\.ids) }
    var isEmpty: Bool { columns.isEmpty }

    func contains(_ id: Int) -> Bool {
        column(of: id) != nil
    }

    func width(of id: Int) -> CGFloat? {
        column(of: id).map { columns[$0].width }
    }

    private func column(of id: Int) -> Int? {
        columns.firstIndex { $0.ids.contains(id) }
    }

    // MARK: Changes

    /// Adds a window as a column of its own just right of `anchor`'s, or at the end of the row without one.
    mutating func insert(_ id: Int, width: CGFloat, after anchor: Int?) {
        guard !contains(id) else { return }
        let index = anchor.flatMap(column(of:)).map { $0 + 1 } ?? columns.count
        columns.insert(Column(ids: [id], width: width), at: index)
        if focus == nil { focus = id }
    }

    /// Where a window sits now.
    func seat(of id: Int) -> Seat? {
        guard let index = column(of: id), let row = columns[index].ids.firstIndex(of: id) else { return nil }
        return Seat(
            mates: columns[index].ids.filter { $0 != id }, row: row,
            before: columns[..<index].reversed().flatMap(\.ids), after: columns[(index + 1)...].flatMap(\.ids),
            width: columns[index].wanted ?? columns[index].width)
    }

    /// Whether any window a seat was among is in this row, so the seat means something here.
    func knows(_ seat: Seat) -> Bool {
        (seat.mates + seat.before + seat.after).contains(where: contains)
    }

    /// Puts a window back where it sat: into its old stack if any of it is left, or else right
    /// of the nearest window that was on its left. Without either it goes beside `anchor`, unless
    /// it was the first in the row, which it is again.
    mutating func insert(_ id: Int, at seat: Seat, orAfter anchor: Int?) {
        guard !contains(id) else { return }
        if let index = seat.mates.compactMap(column(of:)).first {
            columns[index].ids.insert(id, at: min(seat.row, columns[index].ids.count))
        } else if let left = seat.before.first(where: contains) {
            insert(id, width: seat.width, after: left)
        } else if seat.before.isEmpty {
            columns.insert(Column(ids: [id], width: seat.width), at: 0)
        } else {
            insert(id, width: seat.width, after: anchor)
        }
        if focus == nil { focus = id }
    }

    /// Puts `other` where `id` is, in its column and row, with the focus if `id` had it.
    mutating func replace(_ id: Int, with other: Int) {
        guard !contains(other), let index = column(of: id), let row = columns[index].ids.firstIndex(of: id) else { return }
        columns[index].ids[row] = other
        if focus == id { focus = other }
    }

    /// Takes a window out. If it had the focus, that goes to the window that takes its place in
    /// its stack, or else to the column on its left, or else to the new first window.
    mutating func remove(_ id: Int) {
        guard let index = column(of: id), let row = columns[index].ids.firstIndex(of: id) else { return }
        columns[index].ids.remove(at: row)
        let stack = columns[index].ids
        if stack.isEmpty { columns.remove(at: index) }
        guard focus == id else { return }
        if !stack.isEmpty {
            focus = stack[min(row, stack.count - 1)]
        } else {
            focus = columns.isEmpty ? nil : columns[max(index - 1, 0)].ids.first
        }
    }

    mutating func setFocus(_ id: Int) {
        if contains(id) { focus = id }
    }

    /// Sets the width of a window's column, and so of everything stacked with it. `keepingWanted`
    /// is for a width the window took on a display too narrow for the column, which still gets
    /// its own width back on a wider one, unless this one is wider still.
    mutating func setWidth(_ width: CGFloat, of id: Int, keepingWanted: Bool = false) {
        guard let index = column(of: id) else { return }
        columns[index].width = width
        if !keepingWanted || width >= columns[index].wanted ?? 0 {
            columns[index].wanted = nil
            columns[index].narrowedFor = nil
        }
    }

    /// Makes every column `factor` times as wide, to the nearest point.
    mutating func scaleWidths(by factor: CGFloat) {
        for index in columns.indices {
            columns[index].width = (columns[index].width * factor).rounded()
            columns[index].wanted = columns[index].wanted.map { ($0 * factor).rounded() }
            // Made narrower for a display of another width now, so for it again.
            columns[index].narrowedFor = nil
        }
    }

    /// The top window of the column `step` places along from `id`'s; nil past either end of the row.
    func neighbor(of id: Int, step: Int) -> Int? {
        guard let index = column(of: id), columns.indices.contains(index + step) else { return nil }
        return columns[index + step].ids.first
    }

    /// The window `step` places down `id`'s stack; nil past its top or bottom.
    func stackNeighbor(of id: Int, step: Int) -> Int? {
        guard let index = column(of: id), let row = columns[index].ids.firstIndex(of: id),
            columns[index].ids.indices.contains(row + step)
        else { return nil }
        return columns[index].ids[row + step]
    }

    /// Swaps a window's column with the one `step` places along. Says whether anything moved.
    @discardableResult
    mutating func move(_ id: Int, by step: Int) -> Bool {
        guard let index = column(of: id), columns.indices.contains(index + step) else { return false }
        columns.swapAt(index, index + step)
        return true
    }

    /// Moves a window to the bottom of the column on its left. Says whether anything moved.
    @discardableResult
    mutating func stack(_ id: Int) -> Bool {
        guard let index = column(of: id), index > 0 else { return false }
        columns[index].ids.removeAll { $0 == id }
        columns[index - 1].ids.append(id)
        if columns[index].ids.isEmpty { columns.remove(at: index) }
        return true
    }

    /// Moves a window out of its stack into a column of its own on the right. Says whether anything moved.
    @discardableResult
    mutating func unstack(_ id: Int) -> Bool {
        guard let index = column(of: id), columns[index].ids.count > 1 else { return false }
        columns[index].ids.removeAll { $0 == id }
        var column = columns[index]
        column.ids = [id]
        columns.insert(column, at: index + 1)
        return true
    }

    /// Moves a window to where it was dropped, spanning `left` to `right` points from the
    /// display's left edge, as a column of its own at `dropIndex`. Says whether the row changed.
    @discardableResult
    mutating func drop(_ id: Int, from left: CGFloat, to right: CGFloat) -> Bool {
        guard let index = column(of: id), let target = dropIndex(of: id, from: left, to: right) else { return false }
        let before = columns
        var column = columns[index]
        column.ids = [id]
        columns[index].ids.removeAll { $0 == id }
        if columns[index].ids.isEmpty { columns.remove(at: index) }
        columns.insert(column, at: target)
        return columns != before
    }

    /// Which column a window dropped spanning `left` to `right` points from the display's left
    /// edge becomes, once it's out of its own. It passes a column once its leading edge is past
    /// that column's middle: its right edge for one on its right, its left edge for one on its
    /// left. Between windows of a width, that's once it covers more than half of its neighbour.
    func dropIndex(of id: Int, from left: CGFloat, to right: CGFloat) -> Int? {
        guard let own = column(of: id) else { return nil }
        let left = left + offset
        let right = right + offset
        var start: CGFloat = 0
        var target = 0
        for (index, column) in columns.enumerated() {
            let middle = start + column.width / 2
            start += column.width
            let staysBefore =
                if index < own {
                    middle <= left
                } else if index > own {
                    middle < right
                } else {
                    // Its own column counts while anything else is stacked in it: the window
                    // pulled out goes to whichever side of it its middle is.
                    column.ids != [id] && middle < (left + right) / 2
                }
            if staysBefore { target += 1 }
        }
        return target
    }

    // MARK: Layout

    /// Scrolls the row along by `distance`; `fit` then keeps it within its ends.
    mutating func scroll(by distance: CGFloat) {
        offset += distance
    }

    /// Makes the row fit a display `viewWidth` wide: no column is wider than the display, though
    /// one made narrower for that gets its width back on a wider one, and the row never scrolls
    /// past either end. Unless `followsFocus` is off, as for the overview following a swipe, the
    /// focused window is wholly in view after the shortest scroll that gets it there.
    mutating func fit(viewWidth: CGFloat, followsFocus: Bool = true) {
        for index in columns.indices {
            let wanted = columns[index].wanted ?? columns[index].width
            if wanted <= viewWidth {
                columns[index].width = wanted
                columns[index].wanted = nil
                columns[index].narrowedFor = nil
            } else if columns[index].narrowedFor != viewWidth || columns[index].width > viewWidth {
                columns[index].width = viewWidth
                columns[index].wanted = wanted
                columns[index].narrowedFor = viewWidth
            }
        }
        var start: CGFloat = 0
        for column in columns {
            if followsFocus, let focus, column.ids.contains(focus) {
                if start < offset {
                    offset = start
                } else if start + column.width > offset + viewWidth {
                    offset = start + column.width - viewWidth
                }
            }
            start += column.width
        }
        offset = max(0, min(offset, start - viewWidth))
    }

    /// Where each window goes on a display `viewWidth` wide. A column partly past an edge shows
    /// only if that edge lets windows hang over it; otherwise it's hidden on that side.
    func placements(viewWidth: CGFloat, peeksLeft: Bool, peeksRight: Bool) -> [Place] {
        var start: CGFloat = 0
        return columns.flatMap { column in
            let x = start - offset
            let end = x + column.width
            start += column.width
            let placement: Placement =
                if end <= 0 || (x < 0 && !peeksLeft) {
                    .hidden(.left)
                } else if x >= viewWidth || (end > viewWidth && !peeksRight) {
                    .hidden(.right)
                } else {
                    .shown(x: x)
                }
            return column.ids.map { id in
                Place(id: id, width: column.width, x: x, placement: placement)
            }
        }
    }

    // MARK: Widths

    /// The widths a window steps through, as parts of the display's width.
    static let widths: [CGFloat] = [1.0 / 3, 0.5, 2.0 / 3, 1]

    /// The next width up from `width`, going back to the narrowest after the widest.
    static func nextWidth(after width: CGFloat, viewWidth: CGFloat) -> CGFloat {
        let options = widths.map { ($0 * viewWidth).rounded() }
        // Apps round sizes to their own steps, so a window a few points short of a width is at it.
        return options.first { $0 > width + 8 } ?? options[0]
    }
}
