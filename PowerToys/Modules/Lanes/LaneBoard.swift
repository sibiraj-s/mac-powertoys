import Foundation

/// A display, in Accessibility coordinates.
nonisolated struct LaneDisplay: Equatable {
    let key: String
    let frame: CGRect
    /// The part windows can use, without the menu bar and Dock.
    let area: CGRect
}

/// What's on screen at one moment.
nonisolated struct LaneSnapshot {
    struct Window: Equatable {
        let id: Int
        let frame: CGRect
        /// The process it belongs to, when that's known.
        var owner: pid_t? = nil
    }

    var displays: [LaneDisplay]
    /// The windows that can be arranged and are on the Spaces showing now.
    var windows: [Window]
    /// The window with the keyboard, if it's one of `windows`.
    var focused: Int?
    /// The display with the keyboard.
    var mainDisplay: String?
    /// Where the pointer is, when that's known.
    var pointer: CGPoint?
}

/// Where a window goes down its display: its top, and how tall it is.
nonisolated struct LaneSpan: Equatable {
    let top: CGFloat
    let height: CGFloat
}

/// A window to move, and whether its size changes too.
nonisolated struct LaneMove: Equatable {
    /// The way a window's top left travels as the row scrolls, which can start or end off screen.
    struct Slide: Equatable {
        let from: CGPoint
        let to: CGPoint
    }

    let id: Int
    /// Where the window comes to rest. For a hidden one that's its corner, not its place in the row.
    let frame: CGRect
    let resizes: Bool
    /// nil when the window jumps straight to `frame`.
    var slide: Slide?
}

/// Every lane and where its windows belong. A display has a lane for each Space it has shown
/// windows on; macOS doesn't name Spaces, so a display's lane for the Space showing now is the
/// one whose windows are on screen.
nonisolated struct LaneBoard {
    enum Step: Equatable {
        /// Focus the window this many places along the row.
        case focus(Int)
        /// Focus the window this many places down the focused one's stack.
        case focusStack(Int)
        /// Swap the focused window's column with the one this many places along.
        case move(Int)
        case cycleWidth
        /// Put the focused window under the one on its left.
        case stack
        /// Take the focused window out of its stack, into a column of its own.
        case unstack
    }

    private(set) var lanes: [Lane] = []
    /// Whether windows are made as tall as the display allows. Off, each keeps a height of
    /// its own, at the top of the display, and a stack's windows go one below the other.
    var fillsHeight = true
    /// The space around and between windows, in points. Set with `setGap`.
    private(set) var gap: CGFloat = 0
    /// Where each window was before it joined a lane, to put it back.
    private(set) var originals: [Int: CGRect] = [:]
    /// Windows that kept going back to where they were, and are left alone.
    private(set) var ignored: Set<Int> = []

    /// Each display's lane for the Space showing now, as an index into `lanes`.
    private var active: [String: Int] = [:]
    /// The lanes of displays that went away, kept whole, order, widths and all, to be put back
    /// when their display is found again, as when a monitor is turned off and on.
    private var parked: [Parked] = []

    private struct Parked {
        var lane: Lane
        let since: Date
        /// How wide the part of its display that windows can use was, to keep its widths in
        /// proportion when the gap changes; nil when that wasn't known.
        let areaWidth: CGFloat?
    }

    /// How long a display's lanes are kept once it's gone, in seconds: a day, as for a laptop
    /// away from its desk. One that comes back later, or a display macOS put up for a moment
    /// that's found again, mustn't take windows from the rows they've been in since.
    static let parkedLife: TimeInterval = 24 * 60 * 60
    /// The width of the part of each display windows can use, as last seen, by display.
    private var areaWidths: [String: CGFloat] = [:]
    /// Windows of a lane put back while they were in another display's row, which they were left
    /// in: the display and where they sat there, for when macOS moves them back to it. Kept as
    /// long as a parked lane, and only until the user moves the window.
    private var homecoming: [Int: (display: String, seat: Lane.Seat, since: Date)] = [:]
    /// Until when macOS may be moving and resizing windows by itself, as it does while displays
    /// come and go and after waking: a change found to a window then isn't the user's or its app's.
    private var reshuffleEnds = Date.distantPast
    /// The frame last asked of each window, and the one it took.
    private var requested: [Int: CGRect] = [:]
    private var settled: [Int: CGRect] = [:]
    /// How often a window was sent to the same frame, and since when.
    private var tries: [Int: (since: Date, count: Int)] = [:]
    /// Where each window was in its row at the last layout: in view, or out of it at a place it
    /// can slide back from (nil when it can only jump).
    private var last: [Int: Spot] = [:]

    /// Where windows sat when they left the screen, by being minimized or hidden with their
    /// app, to put them back there when they return.
    private var seats: [Int: Lane.Seat] = [:]
    /// Windows that closed lately in a showing row: where each sat, on which display, where it
    /// was and whose it was. They're out of their rows already; a tab of the same app shown just
    /// where one was takes its seat, as a tab switched to takes the place of the one before it.
    /// An app can take a moment to show the next tab, so a seat is kept for `vacancyGrace`.
    private var vacated: [Int: Vacancy] = [:]

    private struct Vacancy {
        let seat: Lane.Seat
        let display: String
        let frame: CGRect
        let owner: pid_t
        let closed: Date
    }

    /// How long a closed window's seat is kept for a tab of its app to take, in seconds.
    static let vacancyGrace: TimeInterval = 1

    /// The width a window took when asked for another, for as long as it hasn't since taken
    /// the width asked.
    private var insists: [Int: CGFloat] = [:]
    /// The size a window took when asked for another: what was asked and what it took.
    private var refused: [Int: (asked: CGSize, took: CGSize)] = [:]
    /// The height a window was given by hand while `fillsHeight` is off. Until then its own
    /// height is the one it had before it joined a lane.
    private var heights: [Int: CGFloat] = [:]

    /// The displays there were at the last look.
    private var displays: [LaneDisplay] = []
    /// Where each window on screen was at the last look, and whose it was.
    private var seen: [Int: CGRect] = [:]
    private var owners: [Int: pid_t] = [:]

    private enum Spot {
        case shown
        case hidden(row: CGPoint?)
    }

    func lane(on displayKey: String) -> Lane? {
        active[displayKey].map { lanes[$0] }
    }

    /// The part of a display a row is laid out in: its usable area less half the gap all
    /// round. Each window keeps the other half inside its own place, so there's a whole gap
    /// between windows and at the edges. Column widths include the gap.
    func rowArea(of display: LaneDisplay) -> CGRect {
        display.area.insetBy(dx: gap / 2, dy: gap / 2)
    }

    // MARK: Following the screen

    /// Says macOS may move and resize windows by itself until `end`. Only a window being dragged
    /// counts as moved till then; the rest are put back in their rows.
    mutating func expectReshuffle(until end: Date) {
        reshuffleEnds = max(reshuffleEnds, end)
    }

    private func isReshuffling(at now: Date) -> Bool {
        now < reshuffleEnds
    }

    /// Whether a lane's display isn't among those there are now. Waking the Mac, or a display
    /// being found again, can leave one out for a moment; looking at the windows then would put
    /// its rows away and have its windows join another display's for that moment.
    func isMissingADisplay(in snapshot: LaneSnapshot) -> Bool {
        lanes.contains { lane in !snapshot.displays.contains { $0.key == lane.displayKey } }
    }

    /// Brings the lanes in line with what's on screen: windows that opened, closed, were resized
    /// or moved to another display, and which window has the keyboard. `afterDrag` says the
    /// mouse was used since the last look: only then, and only for a window the pointer is
    /// still on and that went some way, is a change of place within its display taken as a drag
    /// and not as its app nudging it.
    mutating func sync(_ snapshot: LaneSnapshot, afterDrag: Bool = false, now: Date = .now) {
        displays = snapshot.displays
        let windows = snapshot.windows.filter { !ignored.contains($0.id) }
        let seenBefore = seen
        let ownersBefore = owners
        seen = Dictionary(windows.map { ($0.id, $0.frame) }) { first, _ in first }
        owners = Dictionary(windows.compactMap { window in window.owner.map { (window.id, $0) } }) { first, _ in first }
        let present = Set(windows.map(\.id))
        // A display's lanes leave with it, but are kept for when it's back.
        let isShown = { (lane: Lane) in snapshot.displays.contains { $0.key == lane.displayKey } }
        parked += lanes.filter { !$0.isEmpty && !isShown($0) }.map { lane in
            Parked(lane: lane, since: now, areaWidth: areaWidths[lane.displayKey])
        }
        parked.removeAll { now.timeIntervalSince($0.since) > Self.parkedLife }
        homecoming = homecoming.filter { now.timeIntervalSince($0.value.since) <= Self.parkedLife }
        lanes.removeAll { $0.isEmpty || !isShown($0) }
        for display in snapshot.displays {
            areaWidths[display.key] = display.area.width
        }
        unpark(snapshot, now: now)

        // A window that isn't where it was put was moved by hand or by its app, unless macOS is
        // moving windows about, when only one being dragged was, or one macOS has put back on
        // the display whose row it sat in.
        let reshuffling = isReshuffling(at: now)
        for window in windows {
            let display = Self.home(of: window.frame, in: snapshot.displays)
            let byHand = !reshuffling || (afterDrag && Self.isUnderPointer(window.frame, in: snapshot))
            let homeward = !byHand && display != nil && homecoming[window.id]?.display == display?.key
            guard let was = settled[window.id], !Self.near(window.frame, was), byHand || homeward,
                let index = lanes.firstIndex(where: { $0.contains(window.id) })
            else { continue }
            // Moved by the user, it's where they want it now.
            let back = homecoming.removeValue(forKey: window.id)
            if let display, display.key != lanes[index].displayKey {
                // Put back by macOS on the display whose row it was in before, it goes back to
                // its place there.
                if homeward, let back { seats[window.id] = back.seat }
                lanes[index].remove(window.id)
                requested[window.id] = nil
                settled[window.id] = nil
                last[window.id] = nil
            } else if case (let wider, let taller) = (wider(window, than: was), taller(window, than: was)), wider || taller {
                if wider { lanes[index].setWidth(window.frame.width + gap, of: window.id) }
                if taller { heights[window.id] = window.frame.height }
            } else if afterDrag,
                let display = dragDisplay(of: window.id, at: window.frame, in: lanes[index], pointer: snapshot.pointer)
            {
                // Dragged without being resized: it's dropped into the row where it was let go.
                let area = rowArea(of: display)
                lanes[index].drop(
                    window.id, from: window.frame.minX - gap / 2 - area.minX, to: window.frame.maxX + gap / 2 - area.minX)
            }
        }

        // More than one lane has windows on screen when some were moved between Spaces. They
        // joined the Space showing now, so its lane is the one with the fewest windows away.
        active = [:]
        for display in snapshot.displays {
            var best: (index: Int, away: Int, shared: Int)?
            for index in lanes.indices where lanes[index].displayKey == display.key {
                let shared = lanes[index].ids.count { present.contains($0) }
                let away = lanes[index].ids.count - shared
                guard shared > 0 else { continue }
                if best.map({ (away, -shared) < ($0.away, -$0.shared) }) ?? true { best = (index, away, shared) }
            }
            if let best { active[display.key] = best.index }
        }
        // A showing lane loses windows that left the screen; another Space's lane loses any that came to this one.
        let showing = Set(active.values)
        var unplaced = windows.filter { window in !lanes.contains { $0.contains(window.id) } }
        for index in lanes.indices {
            let leaving = lanes[index].ids.filter { present.contains($0) != showing.contains(index) }
            if showing.contains(index) {
                for id in leaving {
                    // A tab is a window of its own, and the one switched to shows just where the
                    // one before it was: it takes that one's place in the row, and nothing moves.
                    let places = [settled[id], seenBefore[id]].compactMap(\.self)
                    if let owner = ownersBefore[id],
                        let tab = unplaced.firstIndex(where: { window in
                            window.owner == owner && places.contains { Self.near(window.frame, $0) }
                        })
                    {
                        hand(id, to: unplaced.remove(at: tab), in: index)
                        continue
                    }
                    // Minimized, or hidden with its app: its place is kept for when it's back.
                    seats[id] = lanes[index].seat(of: id)
                }
            }
            for id in leaving {
                lanes[index].remove(id)
                last[id] = nil
            }
        }

        // Windows that were away go back to their places, leftmost first so each finds the ones
        // it sat beside. New ones open beside the focused window, and a lane's first windows
        // keep their left-to-right order.
        let known = Set(lanes.flatMap(\.ids))
        var anchors: [Int: Int] = [:]
        let fresh = windows.filter { !known.contains($0.id) }.sorted { a, b in
            switch (seats[a.id], seats[b.id]) {
            case (let a?, let b?): a.before.count < b.before.count
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): a.frame.minX < b.frame.minX
            }
        }
        for window in fresh {
            // One that's on no display at all joins the first.
            guard let display = Self.home(of: window.frame, in: snapshot.displays) ?? snapshot.displays.first else { continue }
            let index: Int
            if let existing = active[display.key] {
                index = existing
            } else {
                lanes.append(Lane(displayKey: display.key))
                index = lanes.count - 1
                active[display.key] = index
            }
            // A seat from another row, as when the window was moved to another Space, means nothing here.
            if let seat = seats.removeValue(forKey: window.id), lanes[index].knows(seat) {
                if originals[window.id] == nil { originals[window.id] = window.frame }
                lanes[index].insert(window.id, at: seat, orAfter: anchors[index] ?? lanes[index].focus)
            } else if let closed = vacancy(for: window, on: display.key, in: lanes[index]) {
                // The tab goes back where the closed window was before it joined the row.
                lanes[index].insert(window.id, at: closed.seat, orAfter: anchors[index] ?? lanes[index].focus)
                inherit(window, from: closed.id)
                if originals[window.id] == nil { originals[window.id] = window.frame }
            } else {
                if originals[window.id] == nil { originals[window.id] = window.frame }
                lanes[index].insert(
                    window.id, width: min(window.frame.width + gap, rowArea(of: display).width),
                    after: anchors[index] ?? lanes[index].focus)
                anchors[index] = window.id
            }
        }

        // A closed window no tab took the place of in time is gone for good.
        for (id, vacancy) in vacated where now.timeIntervalSince(vacancy.closed) > Self.vacancyGrace {
            forget(id)
        }

        if let focused = snapshot.focused, let index = lanes.firstIndex(where: { $0.contains(focused) }) {
            lanes[index].setFocus(focused)
        }
    }

    /// Puts back the parked lanes of displays found again, as they were. A window in no other
    /// display's row comes back with them, as do ones macOS has already put back on the display.
    /// One in another display's row, where the user may have arranged it since, stays there
    /// until macOS moves it back, when it takes its place again.
    private mutating func unpark(_ snapshot: LaneSnapshot, now: Date) {
        let isShown = { (lane: Lane) in snapshot.displays.contains { $0.key == lane.displayKey } }
        let back = parked.map(\.lane).filter(isShown)
        guard !back.isEmpty else { return }
        parked.removeAll { isShown($0.lane) }
        for var lane in back {
            let seatsThere = Dictionary(lane.ids.compactMap { id in lane.seat(of: id).map { (id, $0) } }) { first, _ in first }
            for id in lane.ids {
                // In another row, unless macOS has already put it back on this display.
                let isElsewhere =
                    lanes.contains { $0.contains(id) }
                    && seen[id].map { Self.home(of: $0, in: snapshot.displays)?.key != lane.displayKey } ?? true
                if isElsewhere {
                    lane.remove(id)
                    if let seat = seatsThere[id] { homecoming[id] = (lane.displayKey, seat, now) }
                    continue
                }
                for index in lanes.indices { lanes[index].remove(id) }
                for index in parked.indices { parked[index].lane.remove(id) }
                // Where it was in the row it leaves means nothing in this one.
                seats[id] = nil
                homecoming[id] = nil
                last[id] = nil
                requested[id] = nil
                tries[id] = nil
            }
            lanes.removeAll(where: \.isEmpty)
            if !lane.isEmpty { lanes.append(lane) }
        }
        parked.removeAll { $0.lane.isEmpty }
    }

    /// The closed window whose seat a window just shown in `lane` takes: one of the same app,
    /// on the same display, that was just where it is, and that sat among this row's windows,
    /// or alone in its row.
    private func vacancy(for window: LaneSnapshot.Window, on display: String, in lane: Lane) -> (id: Int, seat: Lane.Seat)? {
        guard let owner = window.owner else { return nil }
        return vacated.sorted { $0.key < $1.key }.first { _, vacancy in
            let seat = vacancy.seat
            return vacancy.display == display && vacancy.owner == owner && Self.near(window.frame, vacancy.frame)
                && (lane.knows(seat) || (seat.mates + seat.before + seat.after).isEmpty)
        }.map { ($0.key, $0.value.seat) }
    }

    /// Whether a window was made wider or narrower than where it was put.
    private func wider(_ window: LaneSnapshot.Window, than was: CGRect) -> Bool {
        abs(window.frame.width - was.width) > 1
    }

    /// Whether a window keeping its own height was given another one. One in a stack sharing
    /// the height takes it too: made short enough, the stack fits with each at its own.
    private func taller(_ window: LaneSnapshot.Window, than was: CGRect) -> Bool {
        !fillsHeight && abs(window.frame.height - was.height) > 1
    }

    /// Changes the lane with the keyboard. Returns the window to bring forward, when the step
    /// changes which one is focused.
    mutating func perform(_ step: Step, in snapshot: LaneSnapshot) -> Int? {
        guard let focused = snapshot.focused, let index = active.values.first(where: { lanes[$0].contains(focused) }) else {
            // A window outside the lanes has the keyboard: go back to the lane's own.
            guard case .focus = step, let key = snapshot.mainDisplay else { return nil }
            return lane(on: key)?.focus
        }
        switch step {
        case .focus(let places):
            guard let next = lanes[index].neighbor(of: focused, step: places) else { return nil }
            lanes[index].setFocus(next)
            return next
        case .focusStack(let places):
            guard let next = lanes[index].stackNeighbor(of: focused, step: places) else { return nil }
            lanes[index].setFocus(next)
            return next
        case .move(let places):
            lanes[index].move(focused, by: places)
        case .stack:
            lanes[index].stack(focused)
        case .unstack:
            lanes[index].unstack(focused)
        case .cycleWidth:
            guard let width = lanes[index].width(of: focused),
                let display = snapshot.displays.first(where: { $0.key == lanes[index].displayKey })
            else { return nil }
            lanes[index].setWidth(Lane.nextWidth(after: width, viewWidth: rowArea(of: display).width), of: focused)
        }
        return nil
    }

    /// Moves the focus `places` along a display's row, whichever display has the keyboard.
    /// Returns the window to bring forward.
    mutating func stepFocus(by places: Int, on displayKey: String) -> Int? {
        guard let index = active[displayKey], let focus = lanes[index].focus,
            let next = lanes[index].neighbor(of: focus, step: places)
        else { return nil }
        lanes[index].setFocus(next)
        return next
    }

    // MARK: Placing windows

    /// The windows that aren't where their lane puts them. Call after `sync`, and tell `settle`
    /// where each one ended up. `afterDrag` says the mouse was used since the last layout, so a
    /// window that isn't where it was put may have been moved by hand.
    mutating func layout(_ snapshot: LaneSnapshot, afterDrag: Bool = false, now: Date = .now) -> [LaneMove] {
        let frames = Dictionary(snapshot.windows.map { ($0.id, $0.frame) }) { first, _ in first }
        // A window macOS keeps moving about isn't one whose app won't stay put.
        let reshuffling = isReshuffling(at: now)
        var released: [LaneMove] = []
        while true {
            let targets = targets(in: snapshot, frames: frames)
            let pending = targets.filter { target in
                requested[target.id] != target.frame || !(settled[target.id].map { Self.near(target.current, $0) } ?? false)
            }
            // Sent to the same frame before and it didn't stay, with nobody dragging it: its app
            // put it back. One that does so over and over is left alone, back where it started.
            let stubborn = pending.filter { target in
                !reshuffling && !(afterDrag && Self.isUnderPointer(target.current, in: snapshot))
                    && requested[target.id] == target.frame && recentTries(of: target.id, now: now) >= 4
            }
            guard stubborn.isEmpty else {
                for target in stubborn {
                    if let move = release(target.id) { released.append(move) }
                    ignored.insert(target.id)
                }
                // The rest close the gap, so they're placed again.
                continue
            }
            let moves = pending.map { target in
                if requested[target.id] != target.frame {
                    tries[target.id] = nil
                } else if !reshuffling, !(afterDrag && Self.isUnderPointer(target.current, in: snapshot)) {
                    tries[target.id] = (now, recentTries(of: target.id, now: now) + 1)
                }
                requested[target.id] = target.frame
                settled[target.id] = target.frame
                return LaneMove(
                    id: target.id, frame: target.frame, resizes: needsResize(target), slide: slide(for: target))
            }
            for target in targets {
                last[target.id] = target.isShown ? .shown : .hidden(row: target.slides ? target.row : nil)
            }
            return released + moves
        }
    }

    /// Whether a window has to be given a size as well as a place. One that took another size
    /// than the one asked, a height of its app's own for one, would only do so again.
    private func needsResize(_ target: Target) -> Bool {
        guard !Self.sizeNear(target.current.size, target.frame.size) else { return false }
        guard let refused = refused[target.id] else { return true }
        return !(Self.sizeNear(refused.asked, target.frame.size) && Self.sizeNear(refused.took, target.current.size))
    }

    /// How a window travels to its new place. One in view, or new, starts where it is; one out
    /// of view starts where it sat in the row. Nothing slides between two places out of view.
    private func slide(for target: Target) -> LaneMove.Slide? {
        let from: CGPoint?
        switch last[target.id] {
        case .hidden(let row): from = target.isShown ? row : nil
        case .shown: from = target.current.origin
        case nil: from = target.isShown ? target.current.origin : nil
        }
        guard let from, target.isShown || target.slides else { return nil }
        guard abs(from.x - target.row.x) > 1 || abs(from.y - target.row.y) > 1 else { return nil }
        return LaneMove.Slide(from: from, to: target.row)
    }

    /// How many times in a row, and lately, a window was sent to the frame it's being sent to again.
    private func recentTries(of id: Int, now: Date) -> Int {
        guard let attempt = tries[id], now.timeIntervalSince(attempt.since) <= 2 else { return 0 }
        return attempt.count
    }

    private struct Target {
        let id: Int
        /// Where it comes to rest.
        let frame: CGRect
        let current: CGRect
        /// Its place in the row, on screen or off.
        let row: CGPoint
        let isShown: Bool
        /// Whether it can travel to or from its place in the row without showing on another display.
        let slides: Bool
    }

    /// Where every window in a showing lane belongs, with where it is now.
    private mutating func targets(in snapshot: LaneSnapshot, frames: [Int: CGRect]) -> [Target] {
        var targets: [Target] = []
        for display in snapshot.displays {
            guard let index = active[display.key] else { continue }
            let others = snapshot.displays.filter { $0.key != display.key }.map(\.frame)
            let (peeksLeft, peeksRight) = Self.peeks(of: display.frame, besides: others)
            let area = rowArea(of: display)
            lanes[index].fit(viewWidth: area.width)
            var spans: [Int: LaneSpan] = [:]
            for column in lanes[index].columns {
                place(column.ids, in: area, frames: frames, into: &spans)
            }
            for place in lanes[index].placements(viewWidth: area.width, peeksLeft: peeksLeft, peeksRight: peeksRight) {
                guard let current = frames[place.id], let span = spans[place.id] else { continue }
                let row = CGPoint(x: area.minX + place.x + gap / 2, y: span.top)
                switch place.placement {
                case .shown:
                    let size = CGSize(width: max(place.width - gap, 1), height: max(span.height, 1))
                    targets.append(
                        Target(
                            id: place.id, frame: CGRect(origin: row, size: size), current: current, row: row, isShown: true, slides: true))
                case .hidden(let side):
                    let origin = Self.tuckOrigin(
                        size: current.size, side: side, display: display.frame, top: display.area.minY, others: others)
                    targets.append(
                        Target(
                            id: place.id, frame: CGRect(origin: origin, size: current.size), current: current, row: row, isShown: false,
                            slides: side == .left ? peeksLeft : peeksRight))
                }
            }
        }
        return targets
    }

    /// Where a window goes down its display: its top, and how tall it is.
    /// Where each window of a column, top to bottom, goes down a row laid out in `area`. When
    /// the display's height isn't filled, they keep their own heights, one below the other
    /// from the top; if they don't all fit, they're made shorter in proportion. Filling it, or
    /// with a height not known, they share the height evenly. Made to fit, the bottom one
    /// takes what's left over.
    private func place(_ ids: [Int], in area: CGRect, frames: [Int: CGRect], into spans: inout [Int: LaneSpan]) {
        guard !ids.isEmpty else { return }
        let room = area.height - gap * CGFloat(ids.count)
        let own = fillsHeight ? [] : ids.compactMap { ownHeight(of: $0, now: frames[$0]) }
        let wanted = own.count == ids.count ? own : Array(repeating: room / CGFloat(ids.count), count: ids.count)
        let total = wanted.reduce(0, +)
        // Shared evenly, they're made to fit too, for whole points.
        let fits = own.count == ids.count && total <= room
        var top = area.minY
        for (row, (id, height)) in zip(ids, wanted).enumerated() {
            let height =
                fits ? height : row == ids.count - 1 ? area.maxY - top - gap : (height * room / max(total, 1)).rounded(.down)
            spans[id] = LaneSpan(top: top + gap / 2, height: height)
            top += height + gap
        }
    }

    /// Where each window of `lane` goes down `display`, from the top of the part the row is
    /// laid out in, for a picture of the row.
    func spans(of lane: Lane, on display: LaneDisplay) -> [Int: LaneSpan] {
        let area = rowArea(of: display)
        var spans: [Int: LaneSpan] = [:]
        for column in lane.columns {
            place(column.ids, in: area, frames: seen, into: &spans)
        }
        return spans.mapValues { LaneSpan(top: $0.top - area.minY, height: $0.height) }
    }

    /// Changes the space around and between windows. Columns keep their share of the row,
    /// so windows set to half the display's width still are, and still fit side by side.
    mutating func setGap(_ gap: CGFloat) {
        let old = self.gap
        self.gap = gap
        guard old != gap else { return }
        for index in lanes.indices {
            guard let display = displays.first(where: { $0.key == lanes[index].displayKey }) else { continue }
            let before = display.area.width - old
            let after = display.area.width - gap
            guard before > 0, after > 0 else { continue }
            lanes[index].scaleWidths(by: after / before)
        }
        for index in parked.indices {
            guard let width = parked[index].areaWidth, width - old > 0, width - gap > 0 else { continue }
            parked[index].lane.scaleWidths(by: (width - gap) / (width - old))
        }
    }

    /// The height a window keeps when it doesn't fill its display's, if it's known.
    private func ownHeight(of id: Int, now current: CGRect?) -> CGFloat? {
        heights[id] ?? originals[id]?.height ?? current?.height
    }

    /// Takes back a move that couldn't be made, so the window is sent there again at the next layout.
    mutating func missed(_ id: Int) {
        requested[id] = nil
        settled[id] = nil
    }

    /// Records where a window ended up after a move. An app can refuse a width, by having a
    /// narrowest or widest one or sizing in steps; the lane takes the width it got, and this
    /// returns true because the windows after it then belong somewhere else. In a stack, where
    /// windows share a width, one that insists on a width another there won't take is moved out
    /// into a column of its own: together they'd be resized back and forth for good.
    @discardableResult
    mutating func settle(_ id: Int, at actual: CGRect) -> Bool {
        guard let asked = requested[id] else { return false }
        settled[id] = actual
        refused[id] = Self.sizeNear(actual.size, asked.size) ? nil : (asked.size, actual.size)
        // Keeping its own height, one that won't take the height asked has the one it took, so
        // a window stacked below it goes below that and not over it.
        if !fillsHeight, abs(actual.height - asked.height) > 1 { heights[id] = actual.height }
        guard abs(actual.width - asked.width) > 1, let index = lanes.firstIndex(where: { $0.contains(id) }) else {
            insists[id] = nil
            return false
        }
        insists[id] = actual.width
        let mates = lanes[index].seat(of: id)?.mates ?? []
        if mates.contains(where: { mate in insists[mate].map { abs($0 - actual.width) > 1 } ?? false }) {
            lanes[index].unstack(id)
        }
        // On a display too narrow for the column, the window's own width there says nothing of
        // the column's on a wider one.
        lanes[index].setWidth(actual.width + gap, of: id, keepingWanted: true)
        return true
    }

    /// Gives a window's place in a lane, and what's known of how it takes being moved, to the
    /// tab of the same app shown instead of it; the window itself is forgotten. Its tab, shown
    /// again later, is handed the place back the same way.
    private mutating func hand(_ id: Int, to tab: LaneSnapshot.Window, in index: Int) {
        lanes[index].replace(id, with: tab.id)
        inherit(tab, from: id)
    }

    /// Gives a tab what's known of how the window it took the place of takes being moved, and
    /// forgets that window.
    private mutating func inherit(_ tab: LaneSnapshot.Window, from id: Int) {
        settled[tab.id] = settled[id] ?? tab.frame
        requested[tab.id] = requested[id] ?? tab.frame
        if originals[tab.id] == nil { originals[tab.id] = originals[id] }
        insists[tab.id] = insists[id]
        refused[tab.id] = refused[id]
        heights[tab.id] = heights[id]
        last[tab.id] = last[id]
        // Its place in the row of a display that's gone, for when that's back.
        for index in parked.indices {
            parked[index].lane.replace(id, with: tab.id)
        }
        forget(id)
    }

    /// A window has closed. It leaves its row at once, so nothing steps to it or shows it. If
    /// that row is showing, its seat, and what's known about it, are kept a moment for a tab
    /// shown in its place to take.
    mutating func close(_ id: Int, now: Date = .now) {
        guard let index = lanes.firstIndex(where: { $0.contains(id) }), active[lanes[index].displayKey] == index,
            let seat = lanes[index].seat(of: id), let frame = settled[id] ?? seen[id], let owner = owners[id]
        else {
            forget(id)
            return
        }
        vacated[id] = Vacancy(seat: seat, display: lanes[index].displayKey, frame: frame, owner: owner, closed: now)
        seats[id] = nil
        lanes[index].remove(id)
    }

    /// Drops everything known about a window.
    mutating func forget(_ id: Int) {
        vacated[id] = nil
        for index in lanes.indices {
            lanes[index].remove(id)
        }
        for index in parked.indices {
            parked[index].lane.remove(id)
        }
        parked.removeAll { $0.lane.isEmpty }
        homecoming[id] = nil
        originals[id] = nil
        requested[id] = nil
        settled[id] = nil
        tries[id] = nil
        last[id] = nil
        seen[id] = nil
        owners[id] = nil
        seats[id] = nil
        insists[id] = nil
        refused[id] = nil
        heights[id] = nil
        ignored.remove(id)
    }

    /// Lets go of a window that's being left out of the lanes. Returns the move that puts it
    /// back where it was before it joined one.
    mutating func release(_ id: Int) -> LaneMove? {
        let original = originals[id]
        forget(id)
        return original.map { LaneMove(id: id, frame: Self.onScreen($0, displays: displays), resizes: true, slide: nil) }
    }

    /// The moves that put every window back where it was before it joined a lane, those that
    /// are minimized or hidden with their app for now included.
    func restorations() -> [LaneMove] {
        originals.filter { vacated[$0.key] == nil }.sorted { $0.key < $1.key }.map {
            LaneMove(id: $0.key, frame: Self.onScreen($0.value, displays: displays), resizes: true, slide: nil)
        }
    }

    /// `frame` as it is if enough of it shows on a display to take hold of. One that doesn't,
    /// as when its display was unplugged, or it was hidden at an edge when an earlier run went
    /// away, is moved onto its display, or else the nearest, and made to fit it.
    static func onScreen(_ frame: CGRect, displays: [LaneDisplay]) -> CGRect {
        guard !displays.isEmpty else { return frame }
        let shows = displays.contains { display in
            let visible = display.frame.intersection(frame)
            return !visible.isNull && visible.width >= min(frame.width, Self.grip) && visible.height >= min(frame.height, Self.grip)
        }
        guard !shows else { return frame }
        func distance(_ display: LaneDisplay) -> CGFloat {
            hypot(display.frame.midX - frame.midX, display.frame.midY - frame.midY)
        }
        guard let nearest = (home(of: frame, in: displays) ?? displays.min(by: { distance($0) < distance($1) }))?.area else {
            return frame
        }
        let size = CGSize(width: min(frame.width, nearest.width), height: min(frame.height, nearest.height))
        return CGRect(
            x: min(max(frame.minX, nearest.minX), nearest.maxX - size.width),
            y: min(max(frame.minY, nearest.minY), nearest.maxY - size.height), width: size.width, height: size.height)
    }

    /// Where each arranged window was put, with where it was before, to recover from if the
    /// app goes away without putting them back.
    var records: [(id: Int, placed: CGRect, original: CGRect)] {
        originals.filter { vacated[$0.key] == nil }.sorted { $0.key < $1.key }.compactMap { id, original in
            settled[id].map { (id, $0, original) }
        }
    }

    /// Takes `original` as where a window was before it joined a lane, for one found already
    /// arranged from before.
    mutating func adopt(_ original: CGRect, for id: Int) {
        if originals[id] == nil { originals[id] = original }
    }

    // MARK: Dragging

    /// The display of `lane`, when its window `id`, found at `frame`, counts as dragged along
    /// it: it's some way from where it was put, the same size, under the pointer, and was in
    /// view; and it hasn't gone to another display, which takes it out of the row instead.
    /// `sync` and `dropTarget` both go by this, so what's shown during a drag is what letting
    /// go does. The displays are those of the last look.
    private func dragDisplay(of id: Int, at frame: CGRect, in lane: Lane, pointer: CGPoint?) -> LaneDisplay? {
        guard let was = settled[id], !Self.near(frame, was), Self.sizeNear(frame.size, was.size),
            hypot(frame.minX - was.minX, frame.minY - was.minY) >= Self.dragDistance,
            Self.isUnderPointer(frame, pointer: pointer), case .shown = last[id],
            Self.home(of: frame, in: displays).map({ $0.key == lane.displayKey }) ?? true
        else { return nil }
        return displays.first { $0.key == lane.displayKey }
    }

    /// The place a window being dragged to `frame` would be sent if let go now, worked out by
    /// letting go on a copy of the board: every other window where it was put, and this one
    /// with the keyboard, as it has while dragged. An app that limits its window's size may
    /// have it come to rest smaller. nil while it doesn't count as dragged along its row.
    func dropTarget(of id: Int, at frame: CGRect, pointer: CGPoint?, now: Date = .now) -> CGRect? {
        guard let index = lanes.firstIndex(where: { $0.contains(id) }),
            dragDisplay(of: id, at: frame, in: lanes[index], pointer: pointer) != nil
        else { return nil }
        // Only the windows of the rows showing now: those of other Spaces' rows would be taken
        // for windows that came to this one. One left out would be taken for gone, so one whose
        // move didn't go through is where it was last seen.
        var frames: [Int: CGRect] = [:]
        for lane in active.values {
            for other in lanes[lane].ids {
                frames[other] = settled[other] ?? seen[other]
            }
        }
        frames[id] = frame
        let snapshot = LaneSnapshot(
            displays: displays,
            windows: frames.sorted { $0.key < $1.key }.map { LaneSnapshot.Window(id: $0.key, frame: $0.value) },
            focused: id, mainDisplay: nil, pointer: pointer)
        var board = self
        board.sync(snapshot, afterDrag: true, now: now)
        return board.targets(in: snapshot, frames: frames).first { $0.id == id && $0.isShown }?.frame
    }

    // MARK: Geometry

    /// Whether windows may hang over a display's left and right edges: only where there's no
    /// display next to it, among the `others`, which they'd show on.
    static func peeks(of display: CGRect, besides others: [CGRect]) -> (left: Bool, right: Bool) {
        let beside = others.filter { $0.minY < display.maxY && $0.maxY > display.minY }
        return (!beside.contains { $0.midX < display.minX }, !beside.contains { $0.midX > display.maxX })
    }

    /// How far a window has to have gone for it to count as dragged, in points.
    static let dragDistance: CGFloat = 20

    /// Whether the pointer is on a window, as it is on one just dragged. True when it isn't
    /// known where the pointer is.
    static func isUnderPointer(_ frame: CGRect, in snapshot: LaneSnapshot) -> Bool {
        isUnderPointer(frame, pointer: snapshot.pointer)
    }

    static func isUnderPointer(_ frame: CGRect, pointer: CGPoint?) -> Bool {
        pointer.map(frame.contains) ?? true
    }

    /// Whether two frames match to within a point, as frames read back from apps do.
    static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    /// The display holding most of `frame`; nil when it's on none of them.
    static func display(holding frame: CGRect, in displays: [LaneDisplay]) -> LaneDisplay? {
        let best = displays.max { area(of: $0.frame.intersection(frame)) < area(of: $1.frame.intersection(frame)) }
        guard let best, area(of: best.frame.intersection(frame)) > 0 else { return nil }
        return best
    }

    /// Where a hidden window's top left goes. macOS keeps windows from leaving the screen
    /// altogether, so one point of it stays at a bottom corner of its display: the corner on the
    /// side it scrolled off, unless less of it would show on another display from the other.
    /// With a display below as well, it hangs off a side instead, showing a line one point wide.
    static func tuckOrigin(size: CGSize, side: Lane.Side, display: CGRect, top: CGFloat, others: [CGRect]) -> CGPoint {
        let candidates = tuckOrigins(size: size, nearSide: side, display: display, top: top)
        func spill(_ origin: CGPoint) -> CGFloat {
            others.reduce(0) { $0 + area(of: $1.intersection(CGRect(origin: origin, size: size))) }
        }
        // The first of those that show least elsewhere.
        return candidates.min { spill($0) < spill($1) } ?? candidates[0]
    }

    /// Everywhere a hidden window of a display may be put, the likeliest first.
    private static func tuckOrigins(size: CGSize, nearSide: Lane.Side, display: CGRect, top: CGFloat) -> [CGPoint] {
        let left = display.minX + 1 - size.width
        let right = display.maxX - 1
        let (near, far) = nearSide == .left ? (left, right) : (right, left)
        return [
            CGPoint(x: near, y: display.maxY - 1), CGPoint(x: far, y: display.maxY - 1),
            CGPoint(x: near, y: top), CGPoint(x: far, y: top),
        ]
    }

    /// The display a window belongs to: the one it's hidden at the edge of, if it's where a
    /// hidden window would be, or else the one holding most of it. A hidden window has only a
    /// point on its own display, and can have more than that on the one next to it.
    static func home(of frame: CGRect, in displays: [LaneDisplay]) -> LaneDisplay? {
        displays.first { isTucked(frame, at: $0, among: displays) } ?? display(holding: frame, in: displays)
    }

    /// Whether `frame` is where a hidden window of `display` goes, or went: macOS pulls one
    /// left at a bottom corner partly back up in time, so that strip of it shows. One pulled up
    /// counts only while it's on no other display, as hidden windows are wherever they can be,
    /// so that a window simply at the edge of the display next door isn't taken for one.
    private static func isTucked(_ frame: CGRect, at display: LaneDisplay, among displays: [LaneDisplay]) -> Bool {
        tuckOrigins(size: frame.size, nearSide: .left, display: display.frame, top: display.area.minY).contains { origin in
            guard abs(origin.x - frame.minX) <= 1 else { return false }
            if abs(origin.y - frame.minY) <= 1 { return true }
            return origin.y == display.frame.maxY - 1 && frame.minY < origin.y && frame.minY >= display.frame.maxY - Self.pullBack
                && !displays.contains { $0.key != display.key && area(of: $0.frame.intersection(frame)) > 0 }
        }
    }

    /// Whether a window found at `frame` is one an earlier run put at `placed`: there still,
    /// or hidden at the same edge, where macOS may have moved it up or down since.
    static func isSamePlace(_ placed: CGRect, _ frame: CGRect, in displays: [LaneDisplay]) -> Bool {
        near(placed, frame)
            || (abs(placed.minX - frame.minX) <= 1 && sizeNear(placed.size, frame.size)
                && displays.contains { isTucked(placed, at: $0, among: displays) && isTucked(frame, at: $0, among: displays) })
    }

    /// How far macOS may have pulled a window hidden at a bottom corner back up, in points.
    private static let pullBack: CGFloat = 200

    /// How much of a window has to show, across and down, for it to be taken hold of, in points.
    private static let grip: CGFloat = 40

    static func sizeNear(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
    }

    private static func area(of rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }
}
