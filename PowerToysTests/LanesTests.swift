import CoreGraphics
import Foundation
import Testing

@testable import PowerToys

struct LaneTests {
    private func lane(_ widths: [CGFloat], focus: Int? = nil) -> Lane {
        var lane = Lane(displayKey: "A")
        for (index, width) in widths.enumerated() {
            lane.insert(index + 1, width: width, after: nil)
        }
        if let focus { lane.setFocus(focus) }
        return lane
    }

    @Test func newWindowGoesBesideItsAnchorOrToTheEnd() {
        var lane = lane([400, 400, 400])
        lane.insert(9, width: 300, after: 1)
        lane.insert(8, width: 300, after: nil)
        lane.insert(9, width: 300, after: 3)  // already there
        #expect(lane.ids == [1, 9, 2, 3, 8])
        #expect(lane.focus == 1)
    }

    @Test func closingTheFocusedWindowFocusesItsLeftNeighbour() {
        var lane = lane([400, 400, 400], focus: 2)
        lane.remove(2)
        #expect(lane.focus == 1)
        lane.remove(1)
        #expect(lane.focus == 3)
        lane.remove(3)
        #expect(lane.focus == nil)
        #expect(lane.isEmpty)
    }

    @Test func closingAnotherWindowKeepsTheFocus() {
        var lane = lane([400, 400, 400], focus: 3)
        lane.remove(1)
        #expect(lane.focus == 3)
    }

    @Test func neighboursStopAtTheEnds() {
        let lane = lane([400, 400, 400])
        #expect(lane.neighbor(of: 1, step: 1) == 2)
        #expect(lane.neighbor(of: 1, step: -1) == nil)
        #expect(lane.neighbor(of: 3, step: 1) == nil)
        #expect(lane.neighbor(of: 7, step: 1) == nil)
    }

    @Test func movingSwapsWithTheNeighbour() {
        var lane = lane([400, 500, 600])
        let moved = lane.move(1, by: 1)
        #expect(moved)
        #expect(lane.ids == [2, 1, 3])
        let movedPastTheEnd = lane.move(3, by: 1)
        #expect(!movedPastTheEnd)
        #expect(lane.ids == [2, 1, 3])
    }

    @Test func scrollsJustFarEnoughToShowTheFocusedWindow() {
        var lane = lane([600, 600, 600, 600], focus: 1)
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 0)
        lane.setFocus(2)  // spans 600...1200
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 200)
        lane.setFocus(3)  // spans 1200...1800
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 800)
        lane.setFocus(2)  // already in view: no scroll
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 600)
    }

    @Test func neverScrollsPastTheEndsOfTheRow() {
        var lane = lane([600, 600, 600], focus: 3)
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 800)
        lane.remove(3)
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 200)
        lane.remove(2)  // the row is now narrower than the display
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 0)
    }

    @Test func noWindowIsWiderThanTheDisplay() {
        var lane = lane([1600, 400])
        lane.fit(viewWidth: 1000)
        #expect(lane.width(of: 1) == 1000)
    }

    @Test func windowsPastAnEdgeAreHiddenOnThatSide() {
        var lane = lane([600, 600, 600, 600], focus: 3)
        lane.fit(viewWidth: 1000)  // offset 800: 1 is gone, 2 hangs over the left edge, 4 is past the right
        let peeking = lane.placements(viewWidth: 1000, peeksLeft: true, peeksRight: true).map(\.placement)
        #expect(peeking == [.hidden(.left), .shown(x: -200), .shown(x: 400), .hidden(.right)])
        let tidy = lane.placements(viewWidth: 1000, peeksLeft: false, peeksRight: false).map(\.placement)
        #expect(tidy == [.hidden(.left), .hidden(.left), .shown(x: 400), .hidden(.right)])
    }

    @Test func windowHangingOverTheRightEdgeNeedsThatEdgeFree() {
        var lane = lane([600, 600], focus: 1)
        lane.fit(viewWidth: 1000)
        #expect(lane.placements(viewWidth: 1000, peeksLeft: false, peeksRight: true).map(\.placement) == [.shown(x: 0), .shown(x: 600)])
        #expect(lane.placements(viewWidth: 1000, peeksLeft: true, peeksRight: false).map(\.placement) == [.shown(x: 0), .hidden(.right)])
    }

    @Test func scrollingWithoutFollowingTheFocusLeavesItBehind() {
        var lane = lane([600, 600, 600], focus: 1)
        lane.scroll(by: 500)
        lane.fit(viewWidth: 1000, followsFocus: false)
        #expect(lane.offset == 500)
        // Never past either end.
        lane.scroll(by: 5000)
        lane.fit(viewWidth: 1000, followsFocus: false)
        #expect(lane.offset == 800)
        lane.scroll(by: -5000)
        lane.fit(viewWidth: 1000, followsFocus: false)
        #expect(lane.offset == 0)
        // Following the focus again brings it back.
        lane.scroll(by: 700)
        lane.fit(viewWidth: 1000)
        #expect(lane.offset == 0)
    }

    @Test func stackingPutsAWindowUnderItsLeftNeighbour() {
        var lane = lane([400, 500, 600], focus: 2)
        let stacked = lane.stack(2)
        #expect(stacked)
        #expect(lane.columns.map(\.ids) == [[1, 2], [3]])
        #expect(lane.width(of: 2) == 400)
        #expect(lane.focus == 2)
        let first = lane.stack(1)  // nothing on its left
        #expect(!first)
        lane.stack(3)
        #expect(lane.columns.map(\.ids) == [[1, 2, 3]])
        let places = lane.placements(viewWidth: 1000, peeksLeft: true, peeksRight: true)
        #expect(places.map(\.id) == [1, 2, 3])
        #expect(places.allSatisfy { $0.x == 0 })
    }

    @Test func unstackingGivesAWindowItsOwnColumnOnTheRight() {
        var lane = lane([400, 500, 600])
        lane.stack(2)
        let moved = lane.unstack(1)
        #expect(moved)
        #expect(lane.columns.map(\.ids) == [[2], [1], [3]])
        #expect(lane.width(of: 1) == 400)
        let alone = lane.unstack(3)
        #expect(!alone)
    }

    @Test func focusMovesThroughAStackAndAcrossColumns() {
        var lane = lane([400, 500, 600, 300])
        lane.stack(3)  // [1], [2, 3], [4]
        #expect(lane.stackNeighbor(of: 2, step: 1) == 3)
        #expect(lane.stackNeighbor(of: 3, step: 1) == nil)
        #expect(lane.stackNeighbor(of: 3, step: -1) == 2)
        #expect(lane.stackNeighbor(of: 1, step: 1) == nil)
        // Across columns, focus lands on the top of the stack.
        #expect(lane.neighbor(of: 4, step: -1) == 2)
        #expect(lane.neighbor(of: 3, step: 1) == 4)
        // A stack moves along the row as one.
        lane.move(3, by: 1)
        #expect(lane.columns.map(\.ids) == [[1], [4], [2, 3]])
    }

    @Test func closingAStackedWindowFocusesTheOneThatTakesItsPlace() {
        var lane = lane([400, 500, 600])
        lane.stack(2)
        lane.stack(3)  // [1, 2, 3]
        lane.setFocus(2)
        lane.remove(2)
        #expect(lane.focus == 3)
        lane.remove(3)
        #expect(lane.focus == 1)
    }

    @Test func droppedWindowGoesBetweenTheColumnsThere() {
        // Each 400 wide: 1 at 0, 2 at 400, 3 at 800.
        var lane = lane([400, 400, 400])
        // Dragged right until it covers just under half of the next window: it stays.
        let stayed = lane.drop(1, from: 190, to: 590)
        #expect(!stayed)
        #expect(lane.ids == [1, 2, 3])
        // Just over half: it takes that window's place.
        let passed = lane.drop(1, from: 210, to: 610)
        #expect(passed)
        #expect(lane.ids == [2, 1, 3])
        // Over half of the last one: it goes to the end.
        lane.drop(1, from: 610, to: 1010)
        #expect(lane.ids == [2, 3, 1])
        // Dragged left, its left edge decides: just over half of the window there.
        lane.drop(1, from: 590, to: 990)
        #expect(lane.ids == [2, 1, 3])
        lane.drop(1, from: -20, to: 380)
        #expect(lane.ids == [1, 2, 3])
        // Not over half of either neighbour: nothing changes.
        let still = lane.drop(2, from: 210, to: 610)
        #expect(!still)
        // Dragged out of a stack, it gets a column of its own.
        lane.stack(2)
        lane.drop(2, from: 450, to: 850)
        #expect(lane.columns.map(\.ids) == [[1], [3], [2]])
    }

    @Test func dropIndexIsWhereADropPutsTheWindow() {
        let lane = lane([400, 400, 400])
        for (id, start) in [(1, CGFloat(0)), (2, 400), (3, 800)] {
            for shift: CGFloat in [-700, -450, -210, -190, -50, 0, 50, 190, 210, 450, 610, 700] {
                var dropped = lane
                dropped.drop(id, from: start + shift, to: start + shift + 400)
                #expect(
                    lane.dropIndex(of: id, from: start + shift, to: start + shift + 400)
                        == dropped.columns.firstIndex { $0.ids == [id] })
            }
        }
        #expect(lane.dropIndex(of: 9, from: 0, to: 100) == nil)
    }

    @Test func windowGoesBackToTheSeatItLeft() {
        var lane = lane([400, 500, 600, 300])
        lane.stack(3)  // [1], [2, 3], [4]
        let first = lane.seat(of: 1)!
        let stacked = lane.seat(of: 3)!
        let last = lane.seat(of: 4)!
        #expect(stacked == Lane.Seat(mates: [2], row: 1, before: [1], after: [4], width: 500))
        lane.remove(1)
        lane.remove(3)
        lane.remove(4)
        lane.insert(4, at: last, orAfter: nil)
        lane.insert(3, at: stacked, orAfter: nil)
        lane.insert(1, at: first, orAfter: nil)
        #expect(lane.columns.map(\.ids) == [[1], [2, 3], [4]])
        #expect(lane.width(of: 4) == 300)
    }

    @Test func seatFallsBackWhenItsNeighboursAreGone() {
        var lane = lane([400, 500, 600])
        let seat = lane.seat(of: 3)!  // sat right of 2, then 1
        lane.remove(3)
        lane.remove(2)
        lane.insert(3, at: seat, orAfter: nil)
        #expect(lane.ids == [1, 3])
        lane.remove(3)
        lane.remove(1)
        lane.insert(7, width: 200, after: nil)
        lane.insert(8, width: 200, after: nil)
        lane.insert(3, at: seat, orAfter: 7)  // nobody it knew is left: beside the given window
        #expect(lane.ids == [7, 3, 8])
    }

    @Test func widthsStepUpAndWrap() {
        #expect(Lane.nextWidth(after: 300, viewWidth: 1200) == 400)
        #expect(Lane.nextWidth(after: 400, viewWidth: 1200) == 600)
        #expect(Lane.nextWidth(after: 600, viewWidth: 1200) == 800)
        #expect(Lane.nextWidth(after: 800, viewWidth: 1200) == 1200)
        #expect(Lane.nextWidth(after: 1200, viewWidth: 1200) == 400)
        // A terminal a few points short of a half is at the half.
        #expect(Lane.nextWidth(after: 595, viewWidth: 1200) == 800)
    }

    @Test func columnNarrowedForASmallDisplayGetsItsWidthBack() {
        var lane = lane([900, 300])
        // The display comes back at a smaller size for a moment.
        lane.fit(viewWidth: 600)
        #expect(lane.columns.map(\.width) == [600, 300])
        #expect(lane.seat(of: 1)?.width == 900)
        lane.fit(viewWidth: 1000)
        #expect(lane.columns.map(\.width) == [900, 300])
        // A width given on purpose is the one kept.
        lane.fit(viewWidth: 600)
        lane.setWidth(400, of: 1)
        lane.fit(viewWidth: 1000)
        #expect(lane.columns.map(\.width) == [400, 300])
    }

    @Test func windowSettlingNarrowerOnANarrowDisplayIsntAskedForItsWidthAgain() {
        var lane = lane([1500, 300])
        lane.fit(viewWidth: 1000)
        #expect(lane.columns.map(\.width) == [1000, 300])
        // Its app sizes it in steps, and it took a little less.
        lane.setWidth(996, of: 1, keepingWanted: true)
        lane.fit(viewWidth: 1000)
        #expect(lane.columns.map(\.width) == [996, 300])
        // A display of another width asks again, and one wide enough gives it its width back.
        lane.fit(viewWidth: 1200)
        #expect(lane.columns.map(\.width) == [1200, 300])
        lane.fit(viewWidth: 1600)
        #expect(lane.columns.map(\.width) == [1500, 300])
    }

    @Test func narrowedColumnKeepsItsWidthThroughAWindowsOwnWidthAndAnUnstack() {
        var lane = lane([900, 300])
        lane.insert(3, at: Lane.Seat(mates: [1], row: 1, before: [], after: [2], width: 900), orAfter: nil)
        lane.fit(viewWidth: 600)
        // The window won't go as narrow as the small display has it.
        lane.setWidth(650, of: 1, keepingWanted: true)
        lane.unstack(3)
        lane.fit(viewWidth: 1000)
        #expect(lane.columns.map(\.width) == [900, 900, 300])
    }
}

struct LaneBoardTests {
    /// A display 1000 wide with a 25-point menu bar.
    private let main = LaneDisplay(
        key: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 800), area: CGRect(x: 0, y: 25, width: 1000, height: 775))
    private let right = LaneDisplay(
        key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))

    /// Each window is of an app of its own, unless `owners` says otherwise, as for a tab.
    private func snapshot(
        _ frames: [Int: CGRect], focused: Int? = nil, displays: [LaneDisplay]? = nil, owners: [Int: pid_t] = [:]
    ) -> LaneSnapshot {
        LaneSnapshot(
            displays: displays ?? [main],
            windows: frames.sorted { $0.key < $1.key }.map {
                LaneSnapshot.Window(id: $0.key, frame: $0.value, owner: owners[$0.key] ?? pid_t($0.key))
            },
            focused: focused, mainDisplay: "A")
    }

    /// Syncs and lays out, moving every window where it's sent, as a well-behaved app would.
    private func arrange(
        _ board: inout LaneBoard, _ frames: inout [Int: CGRect], focused: Int? = nil, displays: [LaneDisplay]? = nil,
        afterDrag: Bool = false
    ) {
        let snapshot = snapshot(frames, focused: focused, displays: displays)
        board.sync(snapshot, afterDrag: afterDrag)
        for move in board.layout(snapshot) {
            frames[move.id] = move.frame
            _ = board.settle(move.id, at: move.frame)
        }
    }

    @Test func windowsOnScreenBecomeARowInLeftToRightOrder() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 500, y: 100, width: 400, height: 300),
            2: CGRect(x: 50, y: 200, width: 300, height: 500),
        ]
        let before = frames
        arrange(&board, &frames, focused: 2)
        #expect(board.lane(on: "A")?.ids == [2, 1])
        #expect(frames[2] == CGRect(x: 0, y: 25, width: 300, height: 775))
        #expect(frames[1] == CGRect(x: 300, y: 25, width: 400, height: 775))
        #expect(board.originals == before)
    }

    @Test func windowKeepsItsOwnHeightAtTheTopWhenNotFillingTheDisplay() {
        var board = LaneBoard()
        board.fillsHeight = false
        var frames: [Int: CGRect] = [
            1: CGRect(x: 500, y: 100, width: 400, height: 300),
            2: CGRect(x: 50, y: 200, width: 300, height: 900),
        ]
        arrange(&board, &frames, focused: 2)
        #expect(frames[2] == CGRect(x: 0, y: 25, width: 300, height: 775))
        #expect(frames[1] == CGRect(x: 300, y: 25, width: 400, height: 300))
    }

    @Test func heightGivenByHandIsKeptUntilTheDisplayIsFilledAgain() {
        var board = LaneBoard()
        board.fillsHeight = false
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 300), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        // Dragged from its top edge: taller, and no longer at the top.
        frames[1] = CGRect(x: 0, y: 125, width: 400, height: 500)
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 500))
        #expect(frames[2] == CGRect(x: 400, y: 25, width: 400, height: 300))
        board.fillsHeight = true
        arrange(&board, &frames, focused: 1)
        #expect(frames[1]?.height == 775)
        #expect(frames[2]?.height == 775)
        board.fillsHeight = false
        arrange(&board, &frames, focused: 1)
        #expect(frames[1]?.height == 500)
        #expect(frames[2]?.height == 300)
    }

    @Test func stackedWindowsGoOneBelowTheOtherAtTheirOwnHeightsWhenTheyFit() {
        var board = LaneBoard()
        board.fillsHeight = false
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 200), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 200))
        #expect(frames[2] == CGRect(x: 0, y: 225, width: 400, height: 300))
    }

    @Test func stackedWindowsTooTallTogetherShareTheHeight() {
        var board = LaneBoard()
        board.fillsHeight = false
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 500), 2: CGRect(x: 500, y: 25, width: 400, height: 500)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 387))
        #expect(frames[2] == CGRect(x: 0, y: 412, width: 400, height: 388))
        // Made short enough by hand, the other keeps its own height below it.
        frames[1] = CGRect(x: 0, y: 25, width: 400, height: 250)
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 250))
        #expect(frames[2] == CGRect(x: 0, y: 275, width: 400, height: 500))
    }

    @Test func stackTooTallForTheDisplayIsMadeShorterInProportion() {
        var board = LaneBoard()
        board.fillsHeight = false
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 200), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        // Made twice as tall as the one below it, it stays twice as tall.
        frames[1] = CGRect(x: 0, y: 25, width: 400, height: 600)
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 516))
        #expect(frames[2] == CGRect(x: 0, y: 541, width: 400, height: 259))
    }

    @Test func stackedWindowThatWontBeAsShortAsAskedHasTheOneBelowItMovedDown() {
        var board = LaneBoard()
        board.fillsHeight = false
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 100), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        // Its app won't make the top one shorter than 300, though it's asked for 100.
        frames[1] = CGRect(x: 0, y: 25, width: 400, height: 300)
        _ = board.settle(1, at: frames[1]!)
        for _ in 0..<2 {
            let snapshot = snapshot(frames, focused: 2)
            board.sync(snapshot)
            for move in board.layout(snapshot) {
                var frame = move.frame
                if move.id == 1 { frame.size.height = max(frame.height, 300) }
                frames[move.id] = frame
                _ = board.settle(move.id, at: frame)
            }
        }
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 300))
        #expect(frames[2] == CGRect(x: 0, y: 325, width: 400, height: 300))
    }

    @Test func changingTheGapKeepsHalfWidthWindowsSideBySide() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 300, height: 300), 2: CGRect(x: 500, y: 25, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        // A third, then a half.
        for id in [1, 1, 2, 2] {
            _ = board.perform(.cycleWidth, in: snapshot(frames, focused: id))
        }
        arrange(&board, &frames, focused: 1)
        #expect(frames[2] == CGRect(x: 500, y: 25, width: 500, height: 775))
        board.setGap(8)
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 8, y: 33, width: 488, height: 759))
        #expect(frames[2] == CGRect(x: 504, y: 33, width: 488, height: 759))
    }

    @Test func stackedWindowsAtTheirOwnHeightsKeepTheGapBetweenThem() {
        var board = LaneBoard()
        board.fillsHeight = false
        board.setGap(8)
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 200), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        #expect(frames[1] == CGRect(x: 8, y: 33, width: 400, height: 200))
        #expect(frames[2] == CGRect(x: 8, y: 241, width: 400, height: 300))
    }

    @Test func fillingTheDisplayStackedWindowsShareTheHeightHoweverShort() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 200), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 387))
        #expect(frames[2] == CGRect(x: 0, y: 412, width: 400, height: 388))
    }

    @Test func gapGoesAroundAndBetweenWindows() {
        var board = LaneBoard()
        board.setGap(8)
        var frames: [Int: CGRect] = [
            1: CGRect(x: 500, y: 100, width: 400, height: 300),
            2: CGRect(x: 50, y: 200, width: 300, height: 500),
        ]
        arrange(&board, &frames, focused: 2)
        // Eight points from the top of the usable area and from the display's left and bottom edges.
        #expect(frames[2] == CGRect(x: 8, y: 33, width: 300, height: 759))
        #expect(frames[1] == CGRect(x: 316, y: 33, width: 400, height: 759))
        // Widths are kept as they are, not shrunk by the gap each time.
        let snapshot = snapshot(frames, focused: 2)
        board.sync(snapshot)
        #expect(board.layout(snapshot).isEmpty)
    }

    @Test func gapGoesBetweenStackedWindows() {
        var board = LaneBoard()
        board.setGap(8)
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 300), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        #expect(frames[1] == CGRect(x: 8, y: 33, width: 400, height: 375))
        #expect(frames[2] == CGRect(x: 8, y: 416, width: 400, height: 376))
    }

    @Test func widthGivenByHandIsKeptWithAGap() {
        var board = LaneBoard()
        board.setGap(8)
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 400, height: 300), 2: CGRect(x: 500, y: 25, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        frames[1] = CGRect(x: 8, y: 33, width: 500, height: 759)
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 8, y: 33, width: 500, height: 759))
        #expect(frames[2]?.minX == 516)
    }

    @Test func halfWidthWindowsFitSideBySideWithAGap() {
        var board = LaneBoard()
        board.setGap(8)
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 25, width: 300, height: 300), 2: CGRect(x: 500, y: 25, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        // A third, then a half.
        for id in [1, 1, 2, 2] {
            _ = board.perform(.cycleWidth, in: snapshot(frames, focused: id))
        }
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 8, y: 33, width: 488, height: 759))
        #expect(frames[2] == CGRect(x: 504, y: 33, width: 488, height: 759))
    }

    @Test func settledWindowsAreNotMovedAgain() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 400, height: 300), 2: CGRect(x: 500, y: 0, width: 400, height: 300)]
        arrange(&board, &frames, focused: 1)
        let snapshot = snapshot(frames, focused: 1)
        board.sync(snapshot)
        let moves = board.layout(snapshot)
        #expect(moves.isEmpty)
    }

    @Test func newWindowOpensBesideTheFocusedOne() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 400, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        frames[3] = CGRect(x: 200, y: 200, width: 250, height: 200)
        arrange(&board, &frames, focused: 3)
        #expect(board.lane(on: "A")?.ids == [1, 3, 2])
        #expect(board.lane(on: "A")?.focus == 3)
        #expect(frames[3] == CGRect(x: 300, y: 25, width: 250, height: 775))
        #expect(frames[2] == CGRect(x: 550, y: 25, width: 300, height: 775))
    }

    @Test func closingAWindowClosesTheGap() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 400, y: 0, width: 300, height: 300),
            3: CGRect(x: 800, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        frames[2] = nil
        board.forget(2)
        arrange(&board, &frames, focused: 1)
        #expect(board.lane(on: "A")?.ids == [1, 3])
        #expect(frames[3]?.minX == 300)
        #expect(board.originals[2] == nil)
    }

    @Test func resizingByHandKeepsTheNewWidth() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        frames[1] = CGRect(x: 0, y: 25, width: 450, height: 775)
        arrange(&board, &frames, focused: 1)
        #expect(board.lane(on: "A")?.width(of: 1) == 450)
        #expect(frames[2]?.minX == 450)
    }

    @Test func draggedWindowGoesBackToItsPlace() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        frames[2] = CGRect(x: 600, y: 200, width: 300, height: 775)
        arrange(&board, &frames, focused: 2)
        #expect(frames[2] == CGRect(x: 300, y: 25, width: 300, height: 775))
    }

    @Test func draggingToAnotherDisplayJoinsItsRow() {
        var board = LaneBoard()
        let displays = [main, right]
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 400, y: 0, width: 300, height: 300),
            3: CGRect(x: 1200, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: displays)
        #expect(board.lane(on: "A")?.ids == [1, 2])
        #expect(board.lane(on: "B")?.ids == [3])
        frames[2] = CGRect(x: 1500, y: 100, width: 300, height: 775)
        arrange(&board, &frames, focused: 2, displays: displays)
        #expect(board.lane(on: "A")?.ids == [1])
        #expect(board.lane(on: "B")?.ids == [3, 2])
        #expect(frames[2] == CGRect(x: 1300, y: 25, width: 300, height: 775))
    }

    @Test func eachSpaceHasItsOwnRow() {
        var board = LaneBoard()
        var first: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &first, focused: 2)
        // Another Space shows other windows; the first Space's aren't listed while it's away.
        var second: [Int: CGRect] = [3: CGRect(x: 100, y: 0, width: 500, height: 300)]
        arrange(&board, &second, focused: 3)
        #expect(board.lane(on: "A")?.ids == [3])
        #expect(board.lanes.map(\.ids) == [[1, 2], [3]])
        // Back on the first Space, its row is as it was.
        arrange(&board, &first, focused: 2)
        #expect(board.lane(on: "A")?.ids == [1, 2])
        #expect(board.lane(on: "A")?.focus == 2)
        #expect(board.lanes.map(\.ids) == [[1, 2], [3]])
    }

    @Test func windowMovedToAnotherSpaceChangesRows() {
        var board = LaneBoard()
        var first: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &first, focused: 1)
        var second: [Int: CGRect] = [3: CGRect(x: 100, y: 0, width: 500, height: 300)]
        arrange(&board, &second, focused: 3)
        second[2] = first.removeValue(forKey: 2)
        arrange(&board, &second, focused: 3)
        #expect(board.lanes.map(\.ids) == [[1], [3, 2]])
    }

    @Test func emptiedRowsAreDropped() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300)]
        arrange(&board, &frames)
        frames = [:]
        board.forget(1)
        arrange(&board, &frames)
        #expect(board.lanes.isEmpty)
        #expect(board.lane(on: "A") == nil)
    }

    @Test func windowsScrolledOffAreTuckedIntoABottomCorner() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 600, height: 300),
            2: CGRect(x: 100, y: 0, width: 600, height: 300),
            3: CGRect(x: 200, y: 0, width: 600, height: 300),
            4: CGRect(x: 300, y: 0, width: 600, height: 300),
        ]
        arrange(&board, &frames, focused: 3)
        // Scrolled 800 along: 2 hangs over the left edge, 3 fills the rest, 1 and 4 are out of sight.
        #expect(frames[2] == CGRect(x: -200, y: 25, width: 600, height: 775))
        #expect(frames[3] == CGRect(x: 400, y: 25, width: 600, height: 775))
        #expect(frames[1]?.origin == CGPoint(x: -599, y: 799))
        #expect(frames[4]?.origin == CGPoint(x: 999, y: 799))
        // Hidden windows keep their size, ready to come back.
        #expect(frames[4]?.size == CGSize(width: 600, height: 300))
    }

    @Test func nothingHangsOverOntoADisplayNextDoor() {
        var board = LaneBoard()
        let displays = [main, right]
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 600, height: 300),
            2: CGRect(x: 100, y: 0, width: 600, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: displays)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 600, height: 775))
        // It would show 200 points of itself on the other display, so it waits in the far corner.
        #expect(frames[2]?.origin == CGPoint(x: -599, y: 799))
    }

    @Test func tuckedWindowPrefersTheSideItScrolledOff() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let size = CGSize(width: 400, height: 300)
        func tuck(_ side: Lane.Side, others: [CGRect]) -> CGPoint {
            LaneBoard.tuckOrigin(size: size, side: side, display: display, top: 25, others: others)
        }
        #expect(tuck(.left, others: []) == CGPoint(x: -399, y: 799))
        #expect(tuck(.right, others: []) == CGPoint(x: 999, y: 799))
        // A display below and to the right: the left corner shows nothing there.
        #expect(tuck(.right, others: [CGRect(x: 500, y: 800, width: 1000, height: 800)]) == CGPoint(x: -399, y: 799))
        // A wider display below both corners: it hangs off a side instead, clear of the one below.
        #expect(tuck(.right, others: [CGRect(x: -500, y: 800, width: 2000, height: 800)]) == CGPoint(x: 999, y: 25))
    }

    @Test func rowTakesTheWidthAnAppInsistsOn() {
        var board = LaneBoard()
        let frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        let snapshot = snapshot(frames, focused: 1)
        board.sync(snapshot)
        let moves = board.layout(snapshot)
        #expect(moves.map(\.id) == [1, 2])
        // The first window won't go narrower than 500.
        let shiftsTheRest = board.settle(1, at: CGRect(x: 0, y: 25, width: 500, height: 775))
        let secondShifts = board.settle(2, at: moves[1].frame)
        #expect(shiftsTheRest)
        #expect(!secondShifts)
        let after = self.snapshot([1: CGRect(x: 0, y: 25, width: 500, height: 775), 2: moves[1].frame], focused: 1)
        board.sync(after)
        let again = board.layout(after)
        #expect(again.first { $0.id == 2 }?.frame.minX == 500)
    }

    @Test func windowThatKeepsGoingBackIsLeftAlone() {
        var board = LaneBoard()
        let stuck = CGRect(x: 700, y: 300, width: 300, height: 300)
        var frames: [Int: CGRect] = [1: stuck, 2: CGRect(x: 0, y: 0, width: 300, height: 300)]
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var rounds = 0
        // The second window goes where it's sent; the first is back where it was every time.
        while !board.ignored.contains(1), rounds < 20 {
            let snapshot = snapshot(frames, focused: 2)
            board.sync(snapshot)
            for move in board.layout(snapshot, now: start.addingTimeInterval(Double(rounds) * 0.1)) {
                if move.id == 2 { frames[2] = move.frame }
                _ = board.settle(move.id, at: move.frame)
            }
            rounds += 1
        }
        #expect(board.ignored == [1])
        #expect(rounds <= 6)
        // It's no longer anything to put back: it's where its app wants it.
        #expect(board.restorations().map(\.id) == [2])
        #expect(board.lane(on: "A")?.ids == [2])
        // The gap it left is closed, and it stays left alone.
        #expect(frames[2] == CGRect(x: 0, y: 25, width: 300, height: 775))
        board.sync(snapshot(frames, focused: 2))
        #expect(board.lane(on: "A")?.ids == [2])
    }

    @Test func occasionalDragsAreNotMistakenForAStubbornApp() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300)]
        arrange(&board, &frames)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        for drag in 1...8 {
            let dragged = snapshot([1: CGRect(x: 400, y: 300, width: 300, height: 775)])
            board.sync(dragged)
            let moves = board.layout(dragged, now: start.addingTimeInterval(Double(drag) * 5))
            #expect(moves.count == 1)
            for move in moves { _ = board.settle(move.id, at: move.frame) }
        }
        #expect(board.ignored.isEmpty)
    }

    @Test func focusStepsAlongTheRowAndStopsAtTheEnds() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        let right = board.perform(.focus(1), in: snapshot(frames, focused: 1))
        #expect(right == 2)
        #expect(board.lane(on: "A")?.focus == 2)
        let pastTheEnd = board.perform(.focus(1), in: snapshot(frames, focused: 2))
        #expect(pastTheEnd == nil)
        let left = board.perform(.focus(-1), in: snapshot(frames, focused: 2))
        #expect(left == 1)
    }

    @Test func focusComesBackToTheRowFromAWindowOutsideIt() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &frames, focused: 2)
        let back = board.perform(.focus(1), in: snapshot(frames, focused: nil))
        #expect(back == 2)
        let moved = board.perform(.move(1), in: snapshot(frames, focused: nil))
        #expect(moved == nil)
        #expect(board.lane(on: "A")?.ids == [1, 2])
    }

    @Test func movingAndWidthsChangeTheFocusedWindow() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.move(1), in: snapshot(frames, focused: 1))
        #expect(board.lane(on: "A")?.ids == [2, 1])
        _ = board.perform(.cycleWidth, in: snapshot(frames, focused: 1))
        #expect(board.lane(on: "A")?.width(of: 1) == 333)
        arrange(&board, &frames, focused: 1)
        #expect(frames[1] == CGRect(x: 300, y: 25, width: 333, height: 775))
    }

    @Test func scrollingSlidesWindowsAlongTheRow() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 600, height: 300),
            2: CGRect(x: 100, y: 0, width: 600, height: 300),
            3: CGRect(x: 200, y: 0, width: 600, height: 300),
        ]
        arrange(&board, &frames, focused: 1)  // 1 at 0, 2 hangs over the right edge, 3 is out of view
        let snapshot = snapshot(frames, focused: 3)
        board.sync(snapshot)
        let slides = Dictionary(uniqueKeysWithValues: board.layout(snapshot).map { ($0.id, $0.slide) })
        // Scrolled 800 along. The first leaves to its place off the left, the last comes in from off the right.
        #expect(slides[1] == LaneMove.Slide(from: CGPoint(x: 0, y: 25), to: CGPoint(x: -800, y: 25)))
        #expect(slides[2] == LaneMove.Slide(from: CGPoint(x: 600, y: 25), to: CGPoint(x: -200, y: 25)))
        #expect(slides[3] == LaneMove.Slide(from: CGPoint(x: 1200, y: 25), to: CGPoint(x: 400, y: 25)))
    }

    @Test func switchingTabsLeavesTheRowAsItIs() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 2)
        let arranged = frames
        // The second window's app shows another tab: a window of its own, just where it was.
        frames[4] = frames[2]
        frames[2] = nil
        let switched = snapshot(frames, focused: 4, owners: [4: 2])
        board.sync(switched)
        #expect(board.lane(on: "A")?.ids == [1, 4, 3])
        #expect(board.lane(on: "A")?.focus == 4)
        let moves = board.layout(switched)
        #expect(moves.isEmpty)
        // And back.
        frames[2] = frames[4]
        frames[4] = nil
        let back = snapshot(frames, focused: 2, owners: [4: 2])
        board.sync(back)
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
        #expect(board.layout(back).isEmpty)
        #expect(frames == arranged)
    }

    @Test func closingATabLeavesTheRowAsItIs() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 3)
        let arranged = frames
        // The second window's tab is closed, said before the next look, and another of its tabs
        // shows just where it was, with the keyboard.
        frames[4] = frames[2]
        frames[2] = nil
        board.close(2)
        // Out of the row at once, so nothing steps to it before the next look.
        #expect(board.lane(on: "A")?.ids == [1, 3])
        let shown = snapshot(frames, focused: 4, owners: [4: 2])
        board.sync(shown)
        #expect(board.lane(on: "A")?.ids == [1, 4, 3])
        #expect(board.lane(on: "A")?.focus == 4)
        #expect(board.layout(shown).isEmpty)
        #expect(frames[1] == arranged[1])
        #expect(frames[3] == arranged[3])
        #expect(board.originals[2] == nil)
    }

    @Test func closedWindowWithNoTabInItsPlaceClosesTheGap() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 400, y: 0, width: 300, height: 300),
            3: CGRect(x: 800, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 2)
        frames[2] = nil
        let closed = Date.now
        board.close(2, now: closed)
        // Out of the row at once, and not put back on the way out while its seat is kept.
        #expect(board.lane(on: "A")?.ids == [1, 3])
        #expect(!board.restorations().contains { $0.id == 2 })
        arrange(&board, &frames, focused: 1)
        #expect(frames[3]?.minX == 300)
        // Once no tab has taken it in time, nothing is kept of it.
        board.sync(snapshot(frames, focused: 1), now: closed.addingTimeInterval(LaneBoard.vacancyGrace + 1))
        #expect(board.originals[2] == nil)
        // A window opening later anywhere else goes beside the focused one, as any new one does.
        frames[5] = CGRect(x: 900, y: 300, width: 200, height: 200)
        arrange(&board, &frames, focused: 1)
        #expect(board.lane(on: "A")?.ids == [1, 5, 3])
    }

    @Test func tabShownAMomentAfterItsWindowClosedStillTakesItsPlace() {
        var board = LaneBoard()
        let start = Date(timeIntervalSince1970: 1000)
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 2)
        let place = frames[2]
        frames[2] = nil
        board.close(2, now: start)
        // The app hasn't shown its next tab at the first look.
        board.sync(snapshot(frames, focused: 1), now: start.addingTimeInterval(0.05))
        #expect(board.lane(on: "A")?.ids == [1, 3])
        // There it is.
        frames[4] = place
        board.sync(snapshot(frames, focused: 4, owners: [4: 2]), now: start.addingTimeInterval(0.4))
        #expect(board.lane(on: "A")?.ids == [1, 4, 3])
    }

    @Test func closedWindowsSeatIsGivenUpInTime() {
        var board = LaneBoard()
        let start = Date(timeIntervalSince1970: 1000)
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        let place = frames[2]
        frames[2] = nil
        board.close(2, now: start)
        board.sync(snapshot(frames, focused: 1), now: start.addingTimeInterval(LaneBoard.vacancyGrace + 0.1))
        // A window of the same app opening there later is a new one, beside the focused window.
        frames[4] = place
        board.sync(snapshot(frames, focused: 1, owners: [4: 2]), now: start.addingTimeInterval(5))
        #expect(board.lane(on: "A")?.ids == [1, 4, 3])
        #expect(board.lane(on: "A")?.focus == 1)
    }

    @Test func tabTakingAClosedWindowsPlaceGoesBackWhereThatWindowWas() throws {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 100, y: 100, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 2)
        frames[4] = frames[2]
        frames[2] = nil
        board.close(2)
        board.sync(snapshot(frames, focused: 4, owners: [4: 2]))
        let back = try #require(board.restorations().first { $0.id == 4 })
        #expect(back.frame == CGRect(x: 100, y: 100, width: 300, height: 300))
    }

    @Test func onlyATabOfTheSameAppTakesAClosedWindowsPlace() {
        var board = LaneBoard()
        func look(_ windows: [LaneSnapshot.Window], focused: Int) -> LaneSnapshot {
            LaneSnapshot(displays: [main], windows: windows, focused: focused, mainDisplay: "A")
        }
        let start = look(
            [
                .init(id: 1, frame: CGRect(x: 0, y: 25, width: 300, height: 775), owner: 10),
                .init(id: 2, frame: CGRect(x: 300, y: 25, width: 300, height: 775), owner: 20),
                .init(id: 3, frame: CGRect(x: 600, y: 25, width: 300, height: 775), owner: 10),
            ], focused: 3)
        board.sync(start)
        for move in board.layout(start) { _ = board.settle(move.id, at: move.frame) }
        // The second window closes as another app opens one just where it was: that's a new
        // window, beside the focused one.
        board.close(2)
        board.sync(
            look(
                [
                    .init(id: 1, frame: CGRect(x: 0, y: 25, width: 300, height: 775), owner: 10),
                    .init(id: 3, frame: CGRect(x: 600, y: 25, width: 300, height: 775), owner: 10),
                    .init(id: 4, frame: CGRect(x: 300, y: 25, width: 300, height: 775), owner: 30),
                ], focused: 3))
        #expect(board.lane(on: "A")?.ids == [1, 3, 4])
    }

    @Test func onlyATabOfTheSameAppTakesAWindowsPlace() {
        var board = LaneBoard()
        let frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 25, width: 300, height: 775),
            2: CGRect(x: 300, y: 25, width: 300, height: 775),
        ]
        func look(_ windows: [LaneSnapshot.Window], focused: Int) -> LaneSnapshot {
            LaneSnapshot(displays: [main], windows: windows, focused: focused, mainDisplay: "A")
        }
        let start = look(
            [.init(id: 1, frame: frames[1]!, owner: 10), .init(id: 2, frame: frames[2]!, owner: 20)], focused: 2)
        board.sync(start)
        for move in board.layout(start) { _ = board.settle(move.id, at: move.frame) }
        // The second window is minimized as another app opens one just where it was.
        let other = look(
            [.init(id: 1, frame: frames[1]!, owner: 10), .init(id: 3, frame: frames[2]!, owner: 30)], focused: 3)
        board.sync(other)
        #expect(board.lane(on: "A")?.ids == [1, 3])
        // Back from the Dock, it takes its own place again, not the new window's.
        let back = look(
            [
                .init(id: 1, frame: frames[1]!, owner: 10), .init(id: 3, frame: frames[2]!, owner: 30),
                .init(id: 2, frame: frames[2]!, owner: 20),
            ], focused: 2)
        board.sync(back)
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
    }

    @Test func tabTakesOverWhatItsWindowWasFoundToDo() throws {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 100, y: 0, width: 300, height: 300),
            3: CGRect(x: 500, y: 0, width: 300, height: 300),
        ]
        let first = snapshot(frames, focused: 1)
        board.sync(first)
        let moves = board.layout(first)
        #expect(try #require(moves.first { $0.id == 1 }).resizes)
        for move in moves {
            frames[move.id] = move.frame
            _ = board.settle(move.id, at: move.frame)
        }
        // A terminal takes a height a few points short, in whole lines, then shows another tab.
        frames[1] = CGRect(x: 0, y: 25, width: 300, height: 770)
        _ = board.settle(1, at: frames[1]!)
        frames[2] = frames[1]
        frames[1] = nil
        let switched = snapshot(frames, focused: 2, owners: [2: 1])
        board.sync(switched)
        #expect(board.lane(on: "A")?.ids == [2, 3])
        #expect(board.layout(switched).isEmpty)
        // Its window is forgotten: the tab is what's put back on the way out.
        #expect(board.originals.keys.sorted() == [2, 3])
        // Moved along the row, it isn't asked again for the height its window wouldn't take.
        _ = board.perform(.move(1), in: switched)
        let moved = try #require(board.layout(switched).first { $0.id == 2 })
        #expect(moved.frame.minX == 300)
        #expect(!moved.resizes)
    }

    @Test func tabFoundWhereItsWindowWasNudgedStillTakesItsPlace() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 2)
        // Its app nudged the second window a little; before it's put right, another tab shows there.
        frames[2]?.origin.x += 6
        board.sync(snapshot(frames, focused: 2))
        frames[4] = frames[2]
        frames[2] = nil
        board.sync(snapshot(frames, focused: 4, owners: [4: 2]))
        #expect(board.lane(on: "A")?.ids == [1, 4, 3])
    }

    @Test func newWindowSlidesFromWhereItOpened() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300)]
        arrange(&board, &frames, focused: 1)
        frames[2] = CGRect(x: 500, y: 200, width: 300, height: 300)
        let snapshot = snapshot(frames, focused: 2)
        board.sync(snapshot)
        let moves = board.layout(snapshot)
        #expect(moves.map(\.id) == [2])
        #expect(moves[0].slide == LaneMove.Slide(from: CGPoint(x: 500, y: 200), to: CGPoint(x: 300, y: 25)))
    }

    @Test func nothingSlidesAcrossADisplayNextDoor() {
        var board = LaneBoard()
        let displays = [main, right]
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 600, height: 300),
            2: CGRect(x: 100, y: 0, width: 600, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: displays)
        let snapshot = snapshot(frames, focused: 2, displays: displays)
        board.sync(snapshot)
        let slides = Dictionary(uniqueKeysWithValues: board.layout(snapshot).map { ($0.id, $0.slide) })
        // The second window was waiting in a corner, and would cross the other display to slide in.
        #expect(slides[2] == .some(nil))
        // The first slides out to the left, where there's no display.
        #expect(slides[1] == LaneMove.Slide(from: CGPoint(x: 0, y: 25), to: CGPoint(x: -200, y: 25)))
    }

    @Test func stackedWindowsShareTheHeight() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 400, height: 300),
            2: CGRect(x: 450, y: 0, width: 300, height: 300),
            3: CGRect(x: 800, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 2)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))
        arrange(&board, &frames, focused: 2)
        #expect(frames[1] == CGRect(x: 0, y: 25, width: 400, height: 387))
        #expect(frames[2] == CGRect(x: 0, y: 412, width: 400, height: 388))
        #expect(frames[3] == CGRect(x: 400, y: 25, width: 300, height: 775))
        let above = board.perform(.focusStack(-1), in: snapshot(frames, focused: 2))
        #expect(above == 1)
        _ = board.perform(.unstack, in: snapshot(frames, focused: 1))
        arrange(&board, &frames, focused: 1)
        #expect(board.lane(on: "A")?.columns.map(\.ids) == [[2], [1], [3]])
        #expect(frames[2] == CGRect(x: 0, y: 25, width: 400, height: 775))
    }

    @Test func draggingAWindowAlongTheRowReordersIt() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        // The first window is let go past the middle of the last.
        frames[1] = CGRect(x: 650, y: 120, width: 300, height: 775)
        arrange(&board, &frames, focused: 1, afterDrag: true)
        #expect(board.lane(on: "A")?.ids == [2, 3, 1])
        #expect(frames[2]?.minX == 0)
        #expect(frames[1] == CGRect(x: 600, y: 25, width: 300, height: 775))
    }

    @Test func dropTargetIsWhereADraggedWindowLands() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        let placed = CGRect(x: 0, y: 25, width: 300, height: 775)
        #expect(frames[1] == placed)
        // Not far enough yet to count as a drag.
        #expect(board.dropTarget(of: 1, at: placed.offsetBy(dx: 10, dy: 5), pointer: nil) == nil)
        // Dragged a little: it would go back to its own place.
        #expect(board.dropTarget(of: 1, at: placed.offsetBy(dx: 60, dy: 40), pointer: nil) == placed)
        // Over half of the next window, which sits at 300: it would take that place.
        #expect(
            board.dropTarget(of: 1, at: placed.offsetBy(dx: 160, dy: 40), pointer: nil)
                == CGRect(x: 300, y: 25, width: 300, height: 775))
        // Past the middle of the last: the end of the row, where letting go puts it.
        let dragged = CGRect(x: 650, y: 120, width: 300, height: 775)
        let target = board.dropTarget(of: 1, at: dragged, pointer: CGPoint(x: 700, y: 130))
        #expect(target == CGRect(x: 600, y: 25, width: 300, height: 775))
        // The pointer isn't on it, so its app moved it: no drag.
        #expect(board.dropTarget(of: 1, at: dragged, pointer: CGPoint(x: 100, y: 130)) == nil)
        // Resized, not dragged.
        #expect(board.dropTarget(of: 1, at: CGRect(x: 650, y: 120, width: 400, height: 775), pointer: nil) == nil)
        frames[1] = dragged
        arrange(&board, &frames, focused: 1, afterDrag: true)
        #expect(frames[1] == target)
    }

    @Test func dropTargetCountsAWindowWhoseMoveDidNotGoThrough() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        // The second window's last move didn't go through: it's still in the row all the same.
        board.missed(2)
        // Past the middles of both others: the end of the row, not the middle, as it would be
        // with the second left out.
        let dragged = CGRect(x: 460, y: 120, width: 300, height: 775)
        #expect(board.dropTarget(of: 1, at: dragged, pointer: nil) == CGRect(x: 600, y: 25, width: 300, height: 775))
    }

    @Test func noDropTargetOnAnotherDisplay() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        #expect(board.dropTarget(of: 1, at: CGRect(x: 1300, y: 100, width: 300, height: 775), pointer: nil) == nil)
        #expect(board.dropTarget(of: 1, at: CGRect(x: 400, y: 100, width: 300, height: 775), pointer: nil) != nil)
    }

    @Test func minimizedWindowComesBackWhereItWas() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 3)
        let minimized = frames.removeValue(forKey: 1)
        arrange(&board, &frames, focused: 3)
        #expect(board.lane(on: "A")?.ids == [2, 3])
        frames[1] = minimized
        arrange(&board, &frames, focused: 3)
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
        #expect(frames[1]?.minX == 0)
    }

    @Test func hiddenAppsWindowsComeBackInOrder() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 200, height: 300),
            2: CGRect(x: 250, y: 0, width: 200, height: 300),
            3: CGRect(x: 500, y: 0, width: 200, height: 300),
            4: CGRect(x: 750, y: 0, width: 200, height: 300),
        ]
        arrange(&board, &frames, focused: 4)
        _ = board.perform(.stack, in: snapshot(frames, focused: 4))  // [1], [2], [3, 4]
        arrange(&board, &frames, focused: 4)
        // An app with the first, second and last windows is hidden, then shown again.
        let hidden = [1, 2, 4].map { ($0, frames.removeValue(forKey: $0)!) }
        arrange(&board, &frames, focused: 3)
        #expect(board.lane(on: "A")?.ids == [3])
        for (id, frame) in hidden { frames[id] = frame }
        arrange(&board, &frames, focused: 3)
        #expect(board.lane(on: "A")?.columns.map(\.ids) == [[1], [2], [3, 4]])
    }

    @Test func minimizedWindowsAreRestoredToo() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 10, y: 40, width: 300, height: 300), 2: CGRect(x: 400, y: 60, width: 320, height: 240)]
        let before = frames
        arrange(&board, &frames, focused: 1)
        frames[2] = nil  // minimized: out of its row, but still to be put back
        arrange(&board, &frames, focused: 1)
        #expect(board.lane(on: "A")?.ids == [1])
        #expect(Dictionary(uniqueKeysWithValues: board.restorations().map { ($0.id, $0.frame) }) == before)
    }

    @Test func releasedWindowGoesBackWhereItWas() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 10, y: 40, width: 300, height: 300), 2: CGRect(x: 400, y: 60, width: 320, height: 240)]
        arrange(&board, &frames, focused: 1)
        let move = board.release(2)
        #expect(move == LaneMove(id: 2, frame: CGRect(x: 400, y: 60, width: 320, height: 240), resizes: true))
        #expect(board.lane(on: "A")?.ids == [1])
        #expect(board.restorations().map(\.id) == [1])
        let again = board.release(2)
        #expect(again == nil)
    }

    @Test func seatFromAnotherRowIsNotUsed() {
        var board = LaneBoard()
        var first: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        arrange(&board, &first, focused: 2)
        // The first window is sent to another Space, where it then shows up beside others.
        var second: [Int: CGRect] = [3: CGRect(x: 0, y: 0, width: 400, height: 300), 4: CGRect(x: 500, y: 0, width: 400, height: 300)]
        let moved = first.removeValue(forKey: 1)
        arrange(&board, &first, focused: 2)
        arrange(&board, &second, focused: 3)
        second[1] = moved
        arrange(&board, &second, focused: 3)
        // Beside the focused window, not at the front as it was in its old row.
        #expect(board.lane(on: "A")?.ids == [3, 1, 4])
    }

    @Test func repeatedDraggingIsNotTakenForAStubbornApp() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300)]
        arrange(&board, &frames)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        for drag in 1...8 {
            let dragged = snapshot([1: CGRect(x: 400, y: 300, width: 300, height: 775)])
            board.sync(dragged)
            // Quick drags, one after another, each with the mouse.
            for move in board.layout(dragged, afterDrag: true, now: start.addingTimeInterval(Double(drag) * 0.2)) {
                _ = board.settle(move.id, at: move.frame)
            }
        }
        #expect(board.ignored.isEmpty)
        #expect(board.lane(on: "A")?.ids == [1])
    }

    @Test func windowOnNoDisplayStaysInItsRow() {
        var board = LaneBoard()
        let displays = [main, right]
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 300, height: 300),
            3: CGRect(x: 1600, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: displays)
        // Its app parks it somewhere off every display.
        frames[3] = CGRect(x: 5000, y: 5000, width: 300, height: 775)
        arrange(&board, &frames, focused: 1, displays: displays)
        #expect(board.lane(on: "B")?.ids == [2, 3])
        #expect(board.lane(on: "A")?.ids == [1])
    }

    @Test func windowMovedWithoutTheMouseIsNotReordered() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))  // [1, 2], [3]
        arrange(&board, &frames, focused: 2)
        // Its app moves the stacked window across the screen by itself.
        frames[2]?.origin.x = 650
        arrange(&board, &frames, focused: 2)
        #expect(board.lane(on: "A")?.columns.map(\.ids) == [[1, 2], [3]])
        #expect(frames[2]?.minX == 0)
    }

    @Test func onlyAWindowUnderThePointerThatWentSomeWayCountsAsDragged() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1)
        func look(pointer: CGPoint) {
            var snapshot = snapshot(frames, focused: 1)
            snapshot.pointer = pointer
            board.sync(snapshot, afterDrag: true)
            for move in board.layout(snapshot, afterDrag: true) {
                frames[move.id] = move.frame
                _ = board.settle(move.id, at: move.frame)
            }
        }
        // The mouse is in use elsewhere when the first window's app moves it across the screen.
        frames[1]?.origin.x = 650
        look(pointer: CGPoint(x: 100, y: 700))
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
        // A click on it, and its app shifts it a few points.
        frames[1]?.origin.x = 12
        look(pointer: CGPoint(x: 100, y: 100))
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
        // Dragged by its title bar past the last window.
        frames[1]?.origin.x = 650
        look(pointer: CGPoint(x: 800, y: 40))
        #expect(board.lane(on: "A")?.ids == [2, 3, 1])
    }

    @Test func silentAppsAreLeftAloneForLongerEachTime() {
        #expect(LiveLaneWindows.wait(afterSilences: 1) == 1)
        #expect(LiveLaneWindows.wait(afterSilences: 2) == 2)
        #expect(LiveLaneWindows.wait(afterSilences: 4) == 8)
        #expect(LiveLaneWindows.wait(afterSilences: 12) == 30)
    }

    @Test func windowsFromAnUnpluggedDisplayAreRestoredOntoOneThatIsLeft() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 100, y: 100, width: 300, height: 300),
            2: CGRect(x: 1500, y: 200, width: 400, height: 1200),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        frames[2] = CGRect(x: 200, y: 25, width: 400, height: 775)
        arrange(&board, &frames, focused: 1)
        let back = Dictionary(uniqueKeysWithValues: board.restorations().map { ($0.id, $0.frame) })
        #expect(back[1] == CGRect(x: 100, y: 100, width: 300, height: 300))
        // Onto the display that's left, as near where it was as fits, and no taller than it.
        #expect(back[2] == CGRect(x: 600, y: 25, width: 400, height: 775))
    }

    @Test func stackedWindowsThatCantShareAWidthAreParted() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 500, height: 300), 2: CGRect(x: 550, y: 0, width: 400, height: 300)]
        arrange(&board, &frames, focused: 2)
        _ = board.perform(.stack, in: snapshot(frames, focused: 2))  // [1, 2] at the first's width, 500
        // The first goes no wider than 500 and the second no narrower than 600.
        func limited(_ move: LaneMove) -> CGRect {
            var frame = move.frame
            frame.size.width = move.id == 1 ? min(frame.width, 500) : max(frame.width, 600)
            return frame
        }
        var rounds = 0
        var moved = true
        while moved, rounds < 12 {
            let snapshot = snapshot(frames, focused: 2)
            board.sync(snapshot)
            let moves = board.layout(snapshot)
            for move in moves {
                frames[move.id] = limited(move)
                board.settle(move.id, at: limited(move))
            }
            moved = !moves.isEmpty
            rounds += 1
        }
        #expect(rounds < 12)
        // The one that couldn't follow is moved out to the right.
        #expect(board.lane(on: "A")?.columns.map(\.ids) == [[2], [1]])
        #expect(frames[1]?.width == 500)
        #expect(frames[2]?.width == 600)
    }

    @Test func refusedHeightIsNotAskedForAgainOnEveryMove() throws {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 100, y: 0, width: 300, height: 300),
            2: CGRect(x: 500, y: 0, width: 300, height: 300),
        ]
        let first = snapshot(frames, focused: 1)
        board.sync(first)
        let moves = board.layout(first)
        #expect(moves.first { $0.id == 1 }?.resizes == true)
        for move in moves {
            frames[move.id] = move.frame
            _ = board.settle(move.id, at: move.frame)
        }
        // A terminal takes a height a few points short, in whole lines.
        frames[1] = CGRect(x: 0, y: 25, width: 300, height: 770)
        _ = board.settle(1, at: frames[1]!)
        // Moved along the row, past the second window, it isn't resized again.
        let next = snapshot(frames, focused: 1)
        board.sync(next)
        _ = board.perform(.move(1), in: next)
        let again = try #require(board.layout(next).first { $0.id == 1 })
        #expect(again.frame.minX == 300)
        #expect(!again.resizes)
    }

    @Test func hiddenWindowBelongsToTheDisplayItIsTuckedAt() {
        let left = LaneDisplay(
            key: "L", frame: CGRect(x: -1000, y: 0, width: 1000, height: 800), area: CGRect(x: -1000, y: 25, width: 1000, height: 775))
        let displays = [left, main, right]
        // Tucked at the middle display's bottom right, nearly all of it lies over the display on the right.
        let tucked = CGRect(x: 999, y: 799, width: 600, height: 300)
        #expect(LaneBoard.display(holding: tucked, in: displays)?.key == "B")
        #expect(LaneBoard.home(of: tucked, in: displays)?.key == "A")
        // A window in the open belongs where most of it is.
        #expect(LaneBoard.home(of: CGRect(x: 1100, y: 100, width: 600, height: 300), in: displays)?.key == "B")
    }

    @Test func hiddenWindowPulledBackUpByMacOSStillCountsAsHidden() {
        let displays = [main, right]
        // Hidden at the bottom left, then moved up by macOS so a strip of it shows.
        let placed = CGRect(x: -599, y: 799, width: 600, height: 300)
        let pulledUp = CGRect(x: -599, y: 690, width: 600, height: 300)
        #expect(LaneBoard.isSamePlace(placed, pulledUp, in: displays))
        #expect(!LaneBoard.isSamePlace(placed, pulledUp.offsetBy(dx: 50, dy: 0), in: displays))
        // Where a hidden window of the middle display would have been pulled up to, but lying
        // on the display to its right, it's that display's: hidden windows go where they don't.
        #expect(LaneBoard.home(of: CGRect(x: 999, y: 700, width: 600, height: 300), in: displays)?.key == "B")
        #expect(LaneBoard.home(of: CGRect(x: 1000, y: 650, width: 600, height: 140), in: displays)?.key == "B")
        // A window merely low on a display isn't hidden.
        #expect(
            !LaneBoard.isSamePlace(
                CGRect(x: 100, y: 500, width: 600, height: 300), CGRect(x: 100, y: 450, width: 600, height: 300), in: displays))
    }

    @Test func windowIsNeverPutBackWhereTooLittleOfItShows() {
        let displays = [main]
        // Only a line of it shows: it comes onto the display.
        let lost = LaneBoard.onScreen(CGRect(x: -599, y: 690, width: 600, height: 300), displays: displays)
        #expect(lost == CGRect(x: 0, y: 500, width: 600, height: 300))
        // Enough of it shows to drag it back: it stays.
        let partly = CGRect(x: -500, y: 100, width: 600, height: 300)
        #expect(LaneBoard.onScreen(partly, displays: displays) == partly)
    }

    @Test func restoringSendsEveryWindowBack() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [1: CGRect(x: 10, y: 40, width: 300, height: 300), 2: CGRect(x: 400, y: 60, width: 320, height: 240)]
        let before = frames
        arrange(&board, &frames, focused: 1)
        let moves = board.restorations()
        #expect(Dictionary(uniqueKeysWithValues: moves.map { ($0.id, $0.frame) }) == before)
        #expect(moves.allSatisfy { $0.resizes })
    }

    @Test func disconnectedDisplaysWindowsJoinTheOneLeft() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        // macOS moves the second display's window onto the first.
        frames[2] = CGRect(x: 200, y: 25, width: 300, height: 775)
        arrange(&board, &frames, focused: 1)
        #expect(board.lanes.map(\.ids) == [[1, 2]])
        #expect(board.originals[2] == CGRect(x: 1200, y: 0, width: 300, height: 300))
    }

    @Test func rowOfADisplayThatComesBackIsAsItWas() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 300, height: 300),
            3: CGRect(x: 1600, y: 0, width: 400, height: 300),
            4: CGRect(x: 1700, y: 0, width: 400, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        _ = board.perform(.stack, in: snapshot(frames, focused: 4, displays: [main, right]))
        arrange(&board, &frames, focused: 1, displays: [main, right])
        let arranged = frames
        let row = board.lane(on: "B")?.columns
        #expect(row?.map(\.ids) == [[2], [3, 4]])
        // Turned off: macOS moves its windows onto the display left, where they join its row.
        frames[2] = CGRect(x: 100, y: 25, width: 300, height: 775)
        frames[3] = CGRect(x: 500, y: 25, width: 400, height: 775)
        frames[4] = CGRect(x: 600, y: 25, width: 400, height: 775)
        arrange(&board, &frames, focused: 1)
        #expect(board.lanes.map(\.ids).first?.sorted() == [1, 2, 3, 4])
        // Back on, and macOS moves its windows back, anywhere on it: its row is as it was.
        frames[2] = CGRect(x: 1100, y: 25, width: 300, height: 775)
        frames[3] = CGRect(x: 1100, y: 100, width: 400, height: 775)
        frames[4] = CGRect(x: 1300, y: 100, width: 400, height: 775)
        arrange(&board, &frames, focused: 1, displays: [main, right])
        #expect(board.lane(on: "B")?.columns == row)
        #expect(board.lane(on: "A")?.ids == [1])
        #expect(frames == arranged)
    }

    @Test func windowsArrangedOnAnotherDisplayMeanwhileStayUntilMacOSMovesThemBack() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 250, height: 300),
            3: CGRect(x: 1600, y: 0, width: 400, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        let arranged = frames
        // Undocked: its windows join the display left, where they're arranged all day.
        frames[2] = CGRect(x: 300, y: 25, width: 250, height: 775)
        frames[3] = CGRect(x: 600, y: 25, width: 400, height: 775)
        arrange(&board, &frames, focused: 1)
        _ = board.perform(.move(-1), in: snapshot(frames, focused: 3))
        arrange(&board, &frames, focused: 3)
        let day = board.lane(on: "A")?.ids
        #expect(day == [1, 3, 2])
        // Docked again: they stay where they were put.
        board.expectReshuffle(until: .now.addingTimeInterval(60))
        arrange(&board, &frames, focused: 3, displays: [main, right])
        #expect(board.lane(on: "A")?.ids == day)
        #expect(board.lane(on: "B") == nil)
        // macOS moves one back, as it does: it takes its place in that display's row again.
        frames[3] = CGRect(x: 1200, y: 100, width: 400, height: 775)
        arrange(&board, &frames, focused: 1, displays: [main, right])
        #expect(board.lane(on: "A")?.ids == [1, 2])
        #expect(board.lane(on: "B")?.ids == [3])
        #expect(frames[3]?.width == arranged[3]?.width)
    }

    @Test func windowsLeftInAnotherRowForgetTheirOldPlaceOnceMovedOrADayOn() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 250, height: 300),
            3: CGRect(x: 1600, y: 0, width: 400, height: 300),
        ]
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        func step(displays: [LaneDisplay]? = nil) {
            let shot = snapshot(frames, focused: 1, displays: displays)
            board.sync(shot, now: clock)
            for move in board.layout(shot, now: clock) {
                frames[move.id] = move.frame
                _ = board.settle(move.id, at: move.frame)
            }
        }
        step(displays: [main, right])
        // Undocked, its windows join the display left, and stay there once it's back.
        frames[2] = CGRect(x: 300, y: 25, width: 250, height: 775)
        frames[3] = CGRect(x: 600, y: 25, width: 400, height: 775)
        clock += 1
        step()
        clock += 1
        board.expectReshuffle(until: clock.addingTimeInterval(5))
        step(displays: [main, right])
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
        // The user makes one wider where it is.
        clock += 60
        frames[3]?.size.width = 500
        step(displays: [main, right])
        // A day on, macOS moves both to the other display, as on waking: they aren't homecoming
        // any more, so they're put back.
        clock += LaneBoard.parkedLife
        board.expectReshuffle(until: clock.addingTimeInterval(5))
        frames[2] = CGRect(x: 1200, y: 100, width: 250, height: 775)
        frames[3] = CGRect(x: 1300, y: 100, width: 500, height: 775)
        step(displays: [main, right])
        #expect(board.lane(on: "A")?.ids == [1, 2, 3])
        #expect(board.lane(on: "B") == nil)
    }

    @Test func windowsInAnotherSpacesRowStayThereWhenTheirDisplayIsBack() {
        var board = LaneBoard()
        var first: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 250, height: 300),
        ]
        arrange(&board, &first, focused: 1, displays: [main, right])
        // Unplugged, its window joins the first Space's row on the display left.
        first[2] = CGRect(x: 300, y: 25, width: 250, height: 775)
        arrange(&board, &first, focused: 1)
        #expect(board.lane(on: "A")?.ids == [1, 2])
        // Plugged back in while another Space shows, where that row's windows aren't listed.
        var second: [Int: CGRect] = [4: CGRect(x: 100, y: 0, width: 500, height: 300)]
        arrange(&board, &second, focused: 4)
        arrange(&board, &second, focused: 4, displays: [main, right])
        #expect(board.lanes.map(\.ids) == [[1, 2], [4]])
    }

    @Test func windowsMovedAboutByMacOSKeepTheirRowsAndWidths() {
        var board = LaneBoard()
        let displays = [main, right]
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 400, y: 0, width: 500, height: 300),
            3: CGRect(x: 1200, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: displays)
        let arranged = frames
        let rows = board.lanes
        board.expectReshuffle(until: .now.addingTimeInterval(60))
        // A display came back: macOS shrinks one window and puts another on the other display.
        frames[2] = CGRect(x: 100, y: 25, width: 250, height: 500)
        frames[1] = CGRect(x: 1100, y: 25, width: 300, height: 775)
        arrange(&board, &frames, focused: 1, displays: displays)
        #expect(board.lanes == rows)
        #expect(frames == arranged)
        // It keeps putting one back, which isn't its app refusing the place.
        for _ in 0..<6 {
            frames[2] = CGRect(x: 100, y: 25, width: 250, height: 500)
            arrange(&board, &frames, focused: 1, displays: displays)
        }
        #expect(board.ignored.isEmpty)
        #expect(frames == arranged)
    }

    @Test func tabSwitchedWhileItsDisplayIsOffKeepsItsPlace() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 300, height: 300),
            3: CGRect(x: 1600, y: 0, width: 400, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        let arranged = frames
        frames[2] = CGRect(x: 300, y: 25, width: 300, height: 775)
        frames[3] = CGRect(x: 600, y: 25, width: 400, height: 775)
        arrange(&board, &frames, focused: 1)
        // Window 3's app shows another tab, window 9, just where it was.
        frames[9] = frames.removeValue(forKey: 3)
        let shown = snapshot(frames, focused: 1, owners: [9: 3])
        board.sync(shown)
        for move in board.layout(shown) {
            frames[move.id] = move.frame
            _ = board.settle(move.id, at: move.frame)
        }
        frames[2] = CGRect(x: 1100, y: 25, width: 300, height: 775)
        frames[9] = CGRect(x: 1400, y: 25, width: 400, height: 775)
        arrange(&board, &frames, focused: 1, displays: [main, right])
        #expect(board.lane(on: "B")?.ids == [2, 9])
        #expect(frames[9] == arranged[3])
    }

    @Test func rowsOfADisplayGoneForMoreThanADayAreLetGo() {
        var board = LaneBoard()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let displays = [main, right]
        let frames: [Int: CGRect] = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 1200, y: 0, width: 300, height: 300)]
        board.sync(snapshot(frames, focused: 1, displays: displays), now: start)
        // Gone, with its window moved onto the display left, and back more than a day later.
        let moved = [1: frames[1]!, 2: CGRect(x: 400, y: 25, width: 300, height: 775)]
        board.sync(snapshot(moved, focused: 1), now: start)
        board.sync(snapshot(moved, focused: 1), now: start.addingTimeInterval(LaneBoard.parkedLife + 1))
        board.sync(snapshot(moved, focused: 1, displays: displays), now: start.addingTimeInterval(LaneBoard.parkedLife + 2))
        #expect(board.lane(on: "A")?.ids == [1, 2])
        #expect(board.lane(on: "B") == nil)
    }

    @Test func gapChangedWhileADisplayIsOffKeepsItsRowInProportion() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 500, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        #expect(board.lane(on: "B")?.columns.map(\.width) == [500])
        frames[2] = CGRect(x: 300, y: 25, width: 500, height: 775)
        arrange(&board, &frames, focused: 1)
        board.setGap(200)
        frames[2] = CGRect(x: 1100, y: 25, width: 500, height: 775)
        arrange(&board, &frames, focused: 1, displays: [main, right])
        #expect(board.lane(on: "B")?.columns.map(\.width) == [400])
    }

    @Test func windowDraggedWhileMacOSMovesWindowsAboutStillCounts() {
        var board = LaneBoard()
        var frames: [Int: CGRect] = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 1200, y: 0, width: 300, height: 300),
        ]
        arrange(&board, &frames, focused: 1, displays: [main, right])
        board.expectReshuffle(until: .now.addingTimeInterval(60))
        frames[1] = CGRect(x: 1400, y: 25, width: 300, height: 775)
        var snapshot = snapshot(frames, focused: 1, displays: [main, right])
        snapshot.pointer = CGPoint(x: 1500, y: 40)
        board.sync(snapshot, afterDrag: true)
        #expect(board.lane(on: "B")?.ids.sorted() == [1, 2])
    }
}

/// Windows that go where they're sent, except that some have a narrowest width.
final class FakeLaneWindows: LaneWindowSystem {
    var onChange: () -> Void = {}
    var onClose: (Int) -> Void = { _ in }
    var onSleep: () -> Void = {}
    var onWake: () -> Void = {}

    var displays = [
        LaneDisplay(key: "A", frame: CGRect(x: 0, y: 0, width: 1000, height: 800), area: CGRect(x: 0, y: 25, width: 1000, height: 775))
    ]
    var frames: [Int: CGRect] = [:]
    var focused: Int?
    var narrowest: [Int: CGFloat] = [:]
    /// Widths that windows report while still on their way to the one asked for.
    var lag: [Int: CGFloat] = [:]
    /// How far short of where they're sent windows stop, for apps that animate moves.
    var short: [Int: CGFloat] = [:]
    /// Windows whose app isn't answering, and so can't be moved.
    var stuck: Set<Int> = []
    /// How many times the windows were looked at.
    private(set) var looks = 0
    private(set) var floating: Set<Int> = []
    private(set) var isStarted = false
    private(set) var raised: [Int] = []
    /// Every place each window was put, in order.
    private(set) var trail: [Int: [CGPoint]] = [:]

    func start() { isStarted = true }
    func stop() { isStarted = false }

    func snapshot() -> LaneSnapshot {
        looks += 1
        let windows = frames.filter { !floating.contains($0.key) }.sorted { $0.key < $1.key }
        return LaneSnapshot(
            displays: displays, windows: windows.map { LaneSnapshot.Window(id: $0.key, frame: $0.value) },
            focused: focused.flatMap { floating.contains($0) ? nil : $0 }, mainDisplay: "A")
    }

    func apply(_ move: LaneMove) -> CGRect? {
        guard let current = frames[move.id], !stuck.contains(move.id) else { return nil }
        var frame = move.resizes ? move.frame : CGRect(origin: move.frame.origin, size: current.size)
        frame.size.width = max(frame.width, narrowest[move.id] ?? 0)
        if let short = short[move.id] { frame.origin.x += short }
        frames[move.id] = frame
        trail[move.id, default: []].append(frame.origin)
        if move.resizes, let width = lag[move.id] { frame.size.width = width }
        return frame
    }

    func slide(_ id: Int, to origin: CGPoint) {
        guard let current = frames[id] else { return }
        frames[id] = CGRect(origin: origin, size: current.size)
        trail[id, default: []].append(origin)
    }

    func owner(of id: Int) -> pid_t? {
        frames[id] == nil ? nil : 100 + pid_t(id)
    }

    func number(of id: Int) -> CGWindowID? {
        frames[id] == nil ? nil : 1000 + CGWindowID(id)
    }

    func isHeldUp(_ id: Int) -> Bool {
        stuck.contains(id)
    }

    var isReady = true
    private(set) var askedAgain = 0
    var askAgainAt: Date?

    /// How many times the window being dragged was looked at.
    private(set) var dragReads = 0
    /// Where each window is said to be before where it really is, one read at a time, as apps
    /// say where a window is a moment behind the pointer dragging it.
    var late: [Int: [CGRect]] = [:]

    func frame(of id: Int) -> CGRect? {
        stuck.contains(id) ? nil : frames[id]
    }

    func draggedWindow() -> LaneDrag {
        dragReads += 1
        guard let id = focused, !floating.contains(id), let frame = frames[id] else { return .none }
        if stuck.contains(id) { return .notAnswering }
        if let said = late[id]?.first {
            late[id]?.removeFirst()
            return .window(id: id, frame: said)
        }
        return .window(id: id, frame: frame)
    }

    func askAgain() {
        askedAgain += 1
    }

    func focus(_ id: Int) {
        raised.append(id)
        focused = id
    }

    func toggleFloating() -> Int? {
        guard let focused else { return nil }
        if floating.remove(focused) != nil { return nil }
        floating.insert(focused)
        return focused
    }
}

struct LanesControllerTests {
    private let store = TestDefaults()
    private let windows = FakeLaneWindows()

    private func makeController() -> LanesController {
        LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false },
            pointerDisplay: { "A" }, startTime: { _ in Date(timeIntervalSinceReferenceDate: 0) }, slideDuration: .zero)
    }

    /// Where windows found hidden at the bottom right of the display, by a run that
    /// recovers nothing, are put back: in view, as near where they were as fits.
    private func broughtIntoView(_ arranged: [Int: CGRect]) -> [Int: CGRect] {
        arranged.mapValues { frame in
            frame.minY == 799 ? CGRect(x: 400, y: 800 - frame.height, width: frame.width, height: frame.height) : frame
        }
    }

    private func threeWindows() -> [Int: CGRect] {
        [
            1: CGRect(x: 20, y: 40, width: 600, height: 300),
            2: CGRect(x: 300, y: 80, width: 600, height: 400),
            3: CGRect(x: 500, y: 120, width: 600, height: 500),
        ]
    }

    @Test func startsOffAndTouchesNothing() {
        windows.frames = threeWindows()
        let lanes = makeController()
        #expect(!lanes.isRunning)
        lanes.refresh()
        lanes.perform(.focusRight)
        #expect(windows.frames == threeWindows())
        #expect(!windows.isStarted)
    }

    @Test func startingArrangesAndStoppingPutsWindowsBack() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        #expect(lanes.isRunning)
        #expect(windows.isStarted)
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 600, height: 775))
        #expect(windows.frames[2] == CGRect(x: 600, y: 25, width: 600, height: 775))
        lanes.stop()
        #expect(!lanes.isRunning)
        #expect(!windows.isStarted)
        #expect(windows.frames == threeWindows())
    }

    @Test func focusShortcutBringsTheNeighbourForwardAndScrollsToIt() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.perform(.focusRight)
        #expect(windows.raised == [2])
        // Scrolled 200 along, so the second window is wholly in view.
        #expect(windows.frames[1]?.minX == -200)
        #expect(windows.frames[2] == CGRect(x: 400, y: 25, width: 600, height: 775))
        lanes.perform(.focusRight)
        lanes.perform(.focusRight)  // already at the end
        #expect(windows.raised == [2, 3])
    }

    @Test func rowKeepsToTheWindowJustBroughtForwardUntilItHasTheKeyboard() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.perform(.focusRight)
        // macOS still reports the old window for a moment; the row doesn't scroll back to it.
        windows.focused = 1
        lanes.refresh()
        #expect(windows.frames[2]?.minX == 400)
    }

    @Test func moveAndWidthShortcutsRearrangeTheRow() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.perform(.moveRight)
        // Swapped with the second window, and scrolled 200 along to stay wholly in view.
        #expect(windows.frames[2]?.minX == -200)
        #expect(windows.frames[1]?.minX == 400)
        lanes.perform(.cycleWidth)  // 600 is past the half, so two thirds comes next
        #expect(windows.frames[1]?.width == 667)
        #expect(windows.raised.isEmpty)
    }

    @Test func rowMakesRoomForAWindowThatWontShrink() {
        windows.frames = [1: CGRect(x: 0, y: 0, width: 500, height: 300), 2: CGRect(x: 600, y: 0, width: 300, height: 300)]
        windows.narrowest = [1: 500]
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.perform(.cycleWidth)  // asks for two thirds, 667
        lanes.perform(.cycleWidth)  // full width
        lanes.perform(.cycleWidth)  // back to a third, 333, which it refuses
        // Still that width at the next look, it's the one the row goes by.
        lanes.confirmPlaces()
        #expect(windows.frames[1]?.width == 500)
        #expect(windows.frames[2]?.minX == 500)
    }

    @Test func windowLeftOutGoesBackWhereItWasAndRejoinsWhenLetIn() {
        windows.frames = threeWindows()
        windows.focused = 2
        let lanes = makeController()
        lanes.start()
        lanes.perform(.toggleFloating)
        #expect(windows.frames[2] == threeWindows()[2])
        #expect(windows.frames[3]?.minX == 600)
        // Moved by hand while left out, then let back in.
        let moved = CGRect(x: 120, y: 90, width: 500, height: 400)
        windows.frames[2] = moved
        lanes.perform(.toggleFloating)
        #expect(windows.frames[2]?.height == 775)
        lanes.stop()
        #expect(windows.frames[1] == threeWindows()[1])
        #expect(windows.frames[2] == moved)
    }

    @Test func minimizedWindowIsPutBackWhenLanesStops() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        // The third window is out of view in its corner when it's minimized.
        let tucked = windows.frames.removeValue(forKey: 3)
        lanes.refresh()
        windows.frames[3] = tucked
        lanes.stop()
        #expect(windows.frames == threeWindows())
    }

    @Test func wheelStepsAlongTheRowUnderThePointer() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 0, y: 800, width: 1000, height: 800), area: CGRect(x: 0, y: 800, width: 1000, height: 800))
        windows.displays.append(second)
        windows.frames = [
            1: CGRect(x: 0, y: 100, width: 400, height: 300),
            2: CGRect(x: 500, y: 100, width: 400, height: 300),
            3: CGRect(x: 0, y: 900, width: 400, height: 300),
            4: CGRect(x: 500, y: 900, width: 400, height: 300),
        ]
        windows.focused = 1  // the keyboard is on the first display
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, pointerDisplay: { "B" }, slideDuration: .zero)
        lanes.start()
        lanes.stepFocus(by: 1)
        #expect(windows.raised == [4])
        lanes.stepFocus(by: 1)  // the end of that row
        lanes.stepFocus(by: -1)
        #expect(windows.raised == [4, 3])
    }

    @Test func stoppingMidSwipeOnlyPutsWindowsBack() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.scroll(by: 500)
        let raised = windows.raised
        lanes.stop()
        #expect(windows.frames == threeWindows())
        // No window was brought forward on the way out.
        #expect(windows.raised == raised)
    }

    @Test func recoveryOutlastsAStopBeforeTheWindowIsSeen() {
        windows.frames = threeWindows()
        windows.focused = 1
        makeController().start()  // went away with windows arranged
        let arranged = windows.frames
        // The next run only ever sees the first window: the others are on a Space not shown.
        windows.frames = [1: arranged[1]!]
        let second = makeController()
        second.start()
        second.stop()
        #expect(windows.frames[1] == threeWindows()[1])
        // A later run comes across the rest and puts them back too.
        windows.frames = arranged.filter { $0.key != 1 }
        let third = makeController()
        third.start()
        third.stop()
        #expect(windows.frames[2] == threeWindows()[2])
        #expect(windows.frames[3] == threeWindows()[3])
        #expect(store.defaults.data(forKey: LanesController.placesKey) == nil)
    }

    @Test func placesOfAppsThatQuitAreDropped() {
        windows.frames = threeWindows()
        windows.focused = 1
        makeController().start()
        let relaunched = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, startTime: { _ in nil }, slideDuration: .zero)
        let arranged = windows.frames
        relaunched.start()
        relaunched.stop()
        // Nothing was recovered, so the windows count as having started where they were found,
        // except that one found hidden is brought into view rather than left where it can't be reached.
        #expect(arranged.values.contains { $0.minY == 799 })
        #expect(windows.frames == broughtIntoView(arranged))
    }

    @Test func windowsLeftArrangedByACrashAreStillPutBack() {
        windows.frames = threeWindows()
        windows.focused = 1
        makeController().start()  // never stopped: the app went away with windows arranged
        #expect(windows.frames != threeWindows())
        let relaunched = makeController()
        relaunched.start()
        relaunched.stop()
        #expect(windows.frames == threeWindows())
        // A clean stop leaves nothing to recover.
        #expect(store.defaults.data(forKey: LanesController.placesKey) == nil)
    }

    @Test func windowsHiddenByAKilledRunAndMovedSinceAreStillPutBack() {
        windows.frames = threeWindows()
        windows.focused = 1
        makeController().start()  // killed with windows arranged
        // macOS then pulls the hidden windows partly back up.
        let hidden = windows.frames.filter { $0.value.minY == 799 }.map(\.key)
        #expect(!hidden.isEmpty)
        for id in hidden { windows.frames[id]?.origin.y = 690 }
        let relaunched = makeController()
        relaunched.start()
        relaunched.stop()
        #expect(windows.frames == threeWindows())
        #expect(store.defaults.data(forKey: LanesController.placesKey) == nil)
    }

    @Test func closedWindowIsForgottenAndTheRowCloses() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        windows.frames[1] = nil
        windows.onClose(1)
        lanes.refresh()
        #expect(windows.frames[2]?.minX == 0)
        #expect(windows.frames[3]?.minX == 600)
    }

    @Test func swipeStepsTheRowAWindowAtATime() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        // The windows don't follow the fingers.
        lanes.scroll(by: 30)
        #expect(windows.frames[1]?.minX == 0)
        #expect(windows.raised.isEmpty)
        // A short way further, the row steps along to the second window.
        lanes.scroll(by: 10)
        #expect(windows.raised == [2])
        #expect(windows.frames[2]?.minX == 400)
        // The next step the same way takes a good deal more.
        lanes.scroll(by: 230)
        #expect(windows.raised == [2])
        lanes.scroll(by: 10)
        #expect(windows.raised == [2, 3])
        #expect(windows.frames[3]?.minX == 400)
        lanes.endScroll()
        #expect(windows.raised == [2, 3])
        #expect(windows.frames[3]?.minX == 400)
        lanes.stop()
    }

    @Test func shortSwipeLeavesTheRowWhereItIs() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        let arranged = windows.frames
        lanes.scroll(by: 30)
        lanes.scroll(by: -20)
        lanes.endScroll()
        #expect(windows.frames == arranged)
        #expect(windows.raised.isEmpty)
        lanes.stop()
    }

    @Test func swipingBackTakesMoreThanAWaver() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.scroll(by: 40)
        #expect(windows.raised == [2])
        lanes.scroll(by: -60)
        #expect(windows.raised == [2])
        lanes.scroll(by: -60)
        #expect(windows.raised == [2, 1])
        #expect(windows.frames[1]?.minX == 0)
        lanes.stop()
    }

    @Test func longSwipeArrivingAllAtOnceStepsOnceToWhereItGoes() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        let looks = windows.looks
        // Swiping came faster than it was handled: both steps' worth in one go.
        lanes.scroll(by: 300)
        // Only the window it ends on is brought forward, and every window is looked at only
        // once, as the swipe started.
        #expect(windows.raised == [3])
        #expect(windows.frames[3]?.minX == 400)
        #expect(windows.looks == looks + 1)
        lanes.stop()
    }

    @Test func swipeGoesFromTheWindowWithTheKeyboardNow() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.scroll(by: 10)
        // Mid-swipe the user clicks the last window, which the row hasn't seen yet.
        windows.focused = 3
        lanes.scroll(by: -150)
        // From there, back is the second window, not the end of the row it seemed.
        #expect(windows.raised == [2])
        lanes.stop()
    }

    @Test func swipingOnAtTheEndOfTheRowBuildsNothingUp() {
        windows.frames = threeWindows()
        windows.focused = 3
        let lanes = makeController()
        lanes.start()
        let looks = windows.looks
        for _ in 0..<20 { lanes.scroll(by: 100) }
        #expect(windows.raised.isEmpty)
        // Looked at as the swipe started, and once more in case the keyboard had moved; not again.
        #expect(windows.looks == looks + 2)
        // Turning back steps back as soon as it would anywhere else.
        lanes.scroll(by: -40)
        #expect(windows.raised == [2])
        lanes.stop()
    }

    @Test func widthStillOnItsWayIsNotTakenForARefusal() {
        windows.frames = [1: CGRect(x: 0, y: 0, width: 500, height: 300), 2: CGRect(x: 600, y: 0, width: 300, height: 300)]
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        // The app animates: asked for two thirds, it reads back part of the way there.
        windows.lag = [1: 580]
        lanes.perform(.cycleWidth)
        windows.lag = [:]
        #expect(windows.frames[2]?.minX == 667)
        // Looked at while still growing, its width of the moment isn't taken for its own.
        windows.frames[1]?.size.width = 620
        lanes.refresh()
        #expect(windows.frames[2]?.minX == 667)
        lanes.confirmPlaces()
        windows.frames[1]?.size.width = 667
        lanes.confirmPlaces()
        lanes.confirmPlaces()  // the same twice running: it has stopped, where it was sent
        #expect(windows.frames[1]?.width == 667)
        #expect(windows.frames[2]?.minX == 667)
    }

    @Test func nothingIsArrangedUntilAccessibilityIsAllowed() {
        windows.frames = threeWindows()
        windows.focused = 1
        windows.isReady = false
        let lanes = makeController()
        lanes.start()
        lanes.perform(.cycleWidth)
        #expect(windows.frames == threeWindows())
        #expect(windows.looks == 0)
        windows.isReady = true
        lanes.refresh()
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 600, height: 775))
        lanes.stop()
    }

    @Test func stoppingGivesSilentAppsAnotherChance() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        let before = windows.askedAgain
        lanes.stop()
        #expect(windows.askedAgain == before + 1)
        #expect(windows.frames == threeWindows())
    }

    @Test func dragJustBeforeASwipeStillCounts() async {
        windows.frames = [
            1: CGRect(x: 0, y: 0, width: 300, height: 300),
            2: CGRect(x: 350, y: 0, width: 300, height: 300),
            3: CGRect(x: 700, y: 0, width: 300, height: 300),
        ]
        windows.focused = 1
        var mouseDown = false
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { mouseDown }, pointerDisplay: { "A" }, slideDuration: .zero)
        lanes.start()
        // Dragged past the last window and let go, then swiped at once.
        mouseDown = true
        windows.frames[1]?.origin.x = 650
        windows.onChange()
        mouseDown = false
        lanes.scroll(by: 1)
        lanes.endScroll()
        #expect(windows.frames[2]?.minX == 0)
        #expect(windows.frames[1]?.minX == 600)
        lanes.stop()
    }

    @Test func windowOfASilentAppIsSentAgainOnceItAnswers() {
        windows.frames = threeWindows()
        windows.focused = 1
        windows.stuck = [2]
        let lanes = makeController()
        lanes.start()
        #expect(windows.frames[2] == threeWindows()[2])
        // Nothing else changes; its app answers, and at the next look it's put in its place.
        windows.stuck = []
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 600, y: 25, width: 600, height: 775))
        lanes.stop()
    }

    @Test func silentAppIsAskedAgainWhenDueWithoutAnythingElseChanging() async {
        windows.frames = threeWindows()
        windows.focused = 1
        windows.stuck = [2]
        windows.askAgainAt = Date.now.addingTimeInterval(0.1)
        let lanes = makeController()
        lanes.start()
        windows.stuck = []
        windows.askAgainAt = nil
        for _ in 0..<300 where windows.frames[2]?.minX != 600 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(windows.frames[2]?.minX == 600)
        lanes.stop()
    }

    @Test func pausingASwipeThatSaysWhenItEndsDoesNotEndIt() async {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        lanes.scroll(by: 30, saysWhenItEnds: true)
        try? await Task.sleep(for: .milliseconds(400))  // fingers resting
        // Still the same swipe: the distance before the pause counts.
        lanes.scroll(by: 10, saysWhenItEnds: true)
        #expect(windows.raised == [2])
        // Lifting ends it; the next swipe starts from nothing.
        lanes.swipeLifted()
        lanes.scroll(by: 30, saysWhenItEnds: true)
        #expect(windows.raised == [2])
        lanes.stop()
    }

    @Test func secondWidthChangeIsNotUndoneByTheFirstStillInDoubt() {
        windows.frames = [1: CGRect(x: 0, y: 0, width: 300, height: 300), 2: CGRect(x: 400, y: 0, width: 300, height: 300)]
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        windows.lag = [1: 320]
        lanes.perform(.cycleWidth)  // a third, 333: read back short, so in doubt
        windows.lag = [:]
        lanes.perform(.cycleWidth)  // a half, 500: taken at once
        lanes.refresh()
        #expect(windows.frames[1]?.width == 500)
        #expect(windows.frames[2]?.minX == 500)
        lanes.stop()
    }

    @Test func windowStillSlidingIntoPlaceIsNotTakenForAStubbornOne() {
        windows.frames = threeWindows()
        windows.focused = 1
        // Its app animates moves: sent to its place, the second window is found short of it.
        windows.short = [2: 40]
        let lanes = makeController()
        lanes.start()
        windows.short = [:]
        #expect(windows.frames[2]?.minX == 640)
        let sent = windows.trail[2]?.count
        // Each look on its way finds it a little nearer; it isn't sent again, or given up on.
        for _ in 1...8 {
            windows.frames[2]?.origin.x -= 4
            lanes.refresh()
        }
        #expect(windows.trail[2]?.count == sent)
        windows.frames[2]?.origin.x = 600
        lanes.confirmPlaces()
        lanes.confirmPlaces()
        // It's still in the row: scrolling along moves it with the rest.
        lanes.perform(.focusRight)
        #expect(windows.frames[2]?.minX == 400)
        lanes.stop()
        #expect(windows.frames == threeWindows())
    }

    @Test func placesFromBeforeARestartAreDropped() {
        windows.frames = threeWindows()
        windows.focused = 1
        makeController().start()
        let arranged = windows.frames
        // The same process numbers, but the processes started at another time.
        let later = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, startTime: { _ in Date(timeIntervalSinceReferenceDate: 5000) }, slideDuration: .zero)
        later.start()
        later.stop()
        // Shown windows stay where they were found; a hidden one is brought into view.
        #expect(windows.frames == broughtIntoView(arranged))
    }

    @Test func confirmingAPlaceWaitsForADragToEnd() {
        windows.frames = [1: CGRect(x: 0, y: 0, width: 500, height: 300), 2: CGRect(x: 600, y: 0, width: 300, height: 300)]
        windows.narrowest = [1: 500]
        windows.focused = 1
        var mouseDown = false
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { mouseDown }, slideDuration: .zero)
        lanes.start()
        lanes.perform(.cycleWidth)
        lanes.perform(.cycleWidth)
        lanes.perform(.cycleWidth)  // a third, which it refuses: in doubt
        mouseDown = true
        let looks = windows.looks
        lanes.confirmPlaces()
        // Nothing is looked at or moved while the button is down.
        #expect(windows.looks == looks)
        lanes.stop()
    }

    @Test func rowsOutlastADisplayGoneForAMoment() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))
        windows.displays.append(second)
        windows.frames = [
            1: CGRect(x: 0, y: 100, width: 400, height: 300),
            2: CGRect(x: 1500, y: 100, width: 400, height: 300),
            3: CGRect(x: 1100, y: 100, width: 300, height: 300),
        ]
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        let arranged = windows.frames
        // The second display drops out, as on waking, and macOS shoves its windows onto the first.
        windows.displays.removeLast()
        windows.frames[2] = CGRect(x: 100, y: 100, width: 400, height: 775)
        windows.frames[3] = CGRect(x: 200, y: 100, width: 300, height: 775)
        lanes.refresh()
        lanes.perform(.cycleWidth)
        #expect(windows.frames[2] == CGRect(x: 100, y: 100, width: 400, height: 775))
        // It's back: its row is as it was, in the same order.
        windows.displays.append(second)
        windows.frames[2] = arranged[2]
        windows.frames[3] = arranged[3]
        lanes.refresh()
        #expect(windows.frames == arranged)
        lanes.stop()
    }

    @Test func displayGoneForGoodHasItsWindowsJoinTheOneLeft() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))
        windows.displays.append(second)
        windows.frames = [1: CGRect(x: 0, y: 100, width: 400, height: 300), 2: CGRect(x: 1500, y: 100, width: 400, height: 300)]
        windows.focused = 1
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, slideDuration: .zero, displayGrace: 0)
        lanes.start()
        windows.displays.removeLast()
        windows.frames[2] = CGRect(x: 100, y: 100, width: 400, height: 775)
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 400, y: 25, width: 400, height: 775))
        lanes.stop()
    }

    @Test func layoutSettingsAreKeptAndRearrangeTheWindows() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        #expect(lanes.fillsHeight)
        #expect(lanes.gap == 0)
        lanes.start()
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 600, height: 775))
        lanes.fillsHeight = false
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 600, height: 300))
        // The column keeps its share of the row, less the gap.
        lanes.gap = 8
        #expect(windows.frames[1] == CGRect(x: 8, y: 33, width: 587, height: 300))
        let relaunched = makeController()
        #expect(!relaunched.fillsHeight)
        #expect(relaunched.gap == 8)
        lanes.stop()
        #expect(windows.frames == threeWindows())
    }

    @Test func gapNotOnTheListIsNone() {
        store.defaults.set(5, forKey: LanesController.gapKey)
        #expect(makeController().gap == 0)
    }

    private func makeController(
        displayGrace: TimeInterval, wakeGrace: TimeInterval, now: @escaping () -> Date = { .now }
    ) -> LanesController {
        LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, pointerDisplay: { "A" }, startTime: { _ in Date(timeIntervalSinceReferenceDate: 0) },
            slideDuration: .zero, displayGrace: displayGrace, wakeGrace: wakeGrace, now: now)
    }

    @Test func rowsOutlastSleep() {
        windows.frames = threeWindows()
        windows.focused = 2
        // Given up at once when a display goes, but for sleeping.
        let lanes = makeController(displayGrace: 0, wakeGrace: 0)
        lanes.start()
        let arranged = windows.frames
        windows.onSleep()
        // The only display drops out and macOS moves windows about.
        let display = windows.displays
        windows.displays = []
        windows.frames = arranged.mapValues { CGRect(origin: CGPoint(x: 10, y: 30), size: $0.size) }
        let shuffled = windows.frames
        let looks = windows.looks
        lanes.refresh()
        #expect(windows.looks == looks)
        lanes.perform(.focusRight)
        #expect(windows.frames == shuffled)
        // Awake, with the display still to be found: there's nowhere to put the rows, so they're kept.
        windows.onWake()
        lanes.refresh()
        #expect(windows.frames == shuffled)
        // It's back, and so is every window's place in the row.
        windows.displays = display
        lanes.refresh()
        #expect(windows.frames == arranged)
        lanes.stop()
        #expect(windows.frames == threeWindows())
    }

    @Test func displayMissingOnWakingIsWaitedForAWhile() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))
        windows.displays.append(second)
        windows.frames = [1: CGRect(x: 0, y: 100, width: 400, height: 300), 2: CGRect(x: 1500, y: 100, width: 400, height: 300)]
        windows.focused = 1
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let lanes = makeController(displayGrace: 3, wakeGrace: 20, now: { clock })
        lanes.start()
        // Seen gone just before sleeping, and asleep far longer than it's waited for.
        windows.displays.removeLast()
        lanes.refresh()
        windows.onSleep()
        windows.frames[2] = CGRect(x: 100, y: 100, width: 400, height: 775)
        clock += 3600
        // The wait starts over on waking, and lasts longer.
        windows.onWake()
        clock += 10
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 100, y: 100, width: 400, height: 775))
        // Still gone once that's up: its windows join the display left.
        clock += 11
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 400, y: 25, width: 400, height: 775))
        lanes.stop()
    }

    @Test func displayBackSoonAfterWakingHasItsRowAsItWas() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))
        windows.displays.append(second)
        windows.frames = [1: CGRect(x: 0, y: 100, width: 400, height: 300), 2: CGRect(x: 1500, y: 100, width: 400, height: 300)]
        windows.focused = 1
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let lanes = makeController(displayGrace: 3, wakeGrace: 20, now: { clock })
        lanes.start()
        let arranged = windows.frames
        windows.onSleep()
        windows.displays.removeLast()
        windows.frames[2] = CGRect(x: 100, y: 100, width: 400, height: 775)
        clock += 3600
        windows.onWake()
        clock += 10
        lanes.refresh()
        windows.displays.append(second)
        windows.frames[2] = arranged[2]
        lanes.refresh()
        #expect(windows.frames == arranged)
        lanes.stop()
    }

    @Test func shortcutWhileAsleepWakesLanes() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController(displayGrace: 3, wakeGrace: 20)
        lanes.start()
        let arranged = windows.frames
        windows.onSleep()
        // The wake went unheard of: the first press is let go by, and wakes Lanes.
        lanes.perform(.focusRight)
        #expect(windows.frames == arranged)
        #expect(windows.raised.isEmpty)
        lanes.perform(.focusRight)
        #expect(windows.raised == [2])
        lanes.stop()
    }

    @Test func displayStillGoneAfterWakingHasItsWindowsJoinTheOneLeft() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))
        windows.displays.append(second)
        windows.frames = [1: CGRect(x: 0, y: 100, width: 400, height: 300), 2: CGRect(x: 1500, y: 100, width: 400, height: 300)]
        windows.focused = 1
        let lanes = makeController(displayGrace: 0, wakeGrace: 0)
        lanes.start()
        windows.onSleep()
        windows.displays.removeLast()
        windows.frames[2] = CGRect(x: 100, y: 100, width: 400, height: 775)
        windows.onWake()
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 400, y: 25, width: 400, height: 775))
        lanes.stop()
    }

    @Test func rowComesBackAfterTheOnlyDisplayIsTurnedOffAndOn() {
        windows.frames = threeWindows()
        windows.focused = 2
        let lanes = makeController(displayGrace: 0, wakeGrace: 0)
        lanes.start()
        let arranged = windows.frames
        let display = windows.displays
        // Turned off: macOS puts up a stand-in display of its own, and moves and shrinks every
        // window onto it, where they're arranged in a row of their own.
        windows.displays = [
            LaneDisplay(key: "P", frame: CGRect(x: 0, y: 0, width: 800, height: 600), area: CGRect(x: 0, y: 25, width: 800, height: 575))
        ]
        windows.frames = arranged.mapValues { CGRect(x: 10, y: 30, width: min($0.width, 800), height: min($0.height, 575)) }
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 200, y: 25, width: 600, height: 575))
        // Back on, at a smaller size for a moment, and then at its own.
        windows.displays = [
            LaneDisplay(key: "A", frame: CGRect(x: 0, y: 0, width: 500, height: 800), area: CGRect(x: 0, y: 25, width: 500, height: 775))
        ]
        lanes.refresh()
        #expect(windows.frames[2] == CGRect(x: 0, y: 25, width: 500, height: 775))
        windows.displays = display
        windows.frames = windows.frames.mapValues { CGRect(origin: CGPoint(x: 40, y: 60), size: $0.size) }
        lanes.refresh()
        // The row is in its order, every window its width again; it's scrolled only as far as
        // the smaller display needed to show the focused window.
        let row = windows.frames.sorted { $0.value.minX < $1.value.minX }
        #expect(row.map(\.key) == [1, 2, 3])
        #expect(row.allSatisfy { $0.value.width == 600 })
        #expect(zip(row, row.dropFirst()).allSatisfy { $1.value.minX - $0.value.minX == 600 })
        #expect(windows.frames[2].map { $0.minX >= 0 && $0.maxX <= 1000 && $0.height == 775 } == true)
        lanes.stop()
        #expect(windows.frames == threeWindows())
    }

    @Test func windowsMovedAboutWhileADisplayIsWaitedForKeepTheirWidths() {
        let second = LaneDisplay(
            key: "B", frame: CGRect(x: 1000, y: 0, width: 1000, height: 800), area: CGRect(x: 1000, y: 25, width: 1000, height: 775))
        windows.displays.append(second)
        windows.frames = [1: CGRect(x: 0, y: 100, width: 400, height: 300), 2: CGRect(x: 1500, y: 100, width: 400, height: 300)]
        windows.focused = 1
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        let lanes = makeController(displayGrace: 3, wakeGrace: 20, now: { clock })
        lanes.start()
        let arranged = windows.frames
        windows.onSleep()
        windows.displays.removeLast()
        windows.onWake()
        // macOS shrinks the first display's window as it wakes, while the second is waited for.
        windows.frames[1] = CGRect(x: 0, y: 25, width: 250, height: 600)
        clock += 19.9
        lanes.refresh()
        // Missing since that look: still waited for a few seconds more, and then let go.
        clock += 3.1
        lanes.refresh()
        #expect(windows.frames[1] == arranged[1])
        lanes.stop()
    }

    @Test func windowsShrunkByMacOSOnWakingKeepTheirWidths() {
        windows.frames = threeWindows()
        windows.focused = 2
        let lanes = makeController(displayGrace: 0, wakeGrace: 0)
        lanes.start()
        let arranged = windows.frames
        windows.onSleep()
        let display = windows.displays
        windows.displays = []
        lanes.refresh()
        windows.onWake()
        windows.displays = display
        windows.frames = arranged.mapValues { CGRect(origin: $0.origin, size: CGSize(width: 400, height: 500)) }
        lanes.refresh()
        #expect(windows.frames[1] == arranged[1])
        #expect(windows.frames[2] == arranged[2])
        lanes.stop()
    }

    @Test func windowThatCantBeMovedIsNotLeftOut() {
        windows.frames = threeWindows()
        windows.focused = 2
        let lanes = makeController()
        lanes.start()
        let placed = windows.frames[2]
        windows.stuck = [2]
        lanes.perform(.toggleFloating)
        // Still in the row: once its app answers it moves along with the rest.
        windows.stuck = []
        lanes.perform(.focusRight)
        #expect(windows.frames[2] != placed)
        #expect(windows.frames[2]?.height == 775)
        // And it's still put back at the end.
        lanes.stop()
        #expect(windows.frames == threeWindows())
    }

    @Test func windowThatHasGoneIsNotKeptToPutBack() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        windows.frames[3] = nil  // closed without a word
        lanes.stop()
        #expect(store.defaults.data(forKey: LanesController.placesKey) == nil)
    }

    @Test func swipeWhereThereIsNoRowLooksAtTheWindowsOnce() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, pointerDisplay: { "B" }, slideDuration: .zero)
        lanes.start()
        let looks = windows.looks
        for _ in 0..<20 { lanes.scroll(by: 30) }
        #expect(windows.looks == looks + 1)
        lanes.endScroll()
        lanes.scroll(by: 30)  // a new swipe looks again
        #expect(windows.looks == looks + 2)
    }

    @Test func windowOfAnAppNotAnsweringIsKeptToPutBackLater() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = makeController()
        lanes.start()
        let arranged = windows.frames[3]
        windows.stuck = [3]
        lanes.stop()
        #expect(windows.frames[1] == threeWindows()[1])
        #expect(windows.frames[3] == arranged)
        // Once its app answers again, the next run finds it and puts it back.
        windows.stuck = []
        let next = makeController()
        next.start()
        next.stop()
        #expect(windows.frames[3] == threeWindows()[3])
    }

    @Test func swipeDoesNothingWhileOffOrWhereThereIsNoRow() {
        windows.frames = threeWindows()
        let lanes = makeController()
        lanes.scroll(by: 300)
        #expect(windows.frames == threeWindows())
        let elsewhere = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false }, pointerDisplay: { "B" }, slideDuration: .zero)
        elsewhere.start()
        let arranged = windows.frames
        elsewhere.scroll(by: 300)
        elsewhere.endScroll()
        #expect(windows.frames == arranged)
    }

    @Test func stackShortcutsPutWindowsUnderEachOtherAndMoveBetweenThem() {
        windows.frames = [
            1: CGRect(x: 0, y: 0, width: 400, height: 300),
            2: CGRect(x: 450, y: 0, width: 300, height: 300),
        ]
        windows.focused = 2
        let lanes = makeController()
        lanes.start()
        lanes.perform(.stack)
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 400, height: 387))
        #expect(windows.frames[2] == CGRect(x: 0, y: 412, width: 400, height: 388))
        lanes.perform(.focusUp)
        #expect(windows.raised == [1])
        lanes.perform(.focusDown)
        lanes.perform(.focusDown)  // already at the bottom
        #expect(windows.raised == [1, 2])
        lanes.perform(.unstack)
        #expect(windows.frames[2] == CGRect(x: 400, y: 25, width: 400, height: 775))
        lanes.stop()
        #expect(windows.frames[1] == CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test func swipeKeysStartOffAndPersist() {
        let lanes = makeController()
        #expect(lanes.scrollModifier == .off)
        lanes.scrollModifier = .controlOption
        #expect(makeController().scrollModifier == .controlOption)
    }

    @Test func moduleSwitchStartsAndStopsIt() {
        windows.frames = threeWindows()
        windows.focused = 1
        let state = AppState.testing(
            defaults: store.defaults, hotKeys: FakeHotKeys(), system: FakeSystemSettings(), laneWindows: windows)
        #expect(!state.lanes.isRunning)
        state.setEnabled(.lanes, true)
        #expect(state.lanes.isRunning)
        // Sized for the row at once; it slides into place from there.
        #expect(windows.frames[1]?.height == 775)
        state.setEnabled(.lanes, false)
        #expect(!state.lanes.isRunning)
        #expect(windows.frames == threeWindows())
    }

    @Test func windowsSlideToTheirPlacesAndEndUpExactlyThere() async {
        windows.frames = threeWindows()
        windows.focused = 1
        // Slow enough that the slide is still under way however busy the machine is.
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false },
            slideDuration: .seconds(30))
        lanes.start()
        lanes.refresh()  // ends the opening slide at once
        #expect(windows.frames[2] == CGRect(x: 600, y: 25, width: 600, height: 775))
        lanes.perform(.focusRight)
        func isPartWay() -> Bool { (windows.trail[2] ?? []).contains { $0.x > 400 && $0.x < 600 } }
        for _ in 0..<500 where !isPartWay() {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(isPartWay())
        lanes.refresh()
        #expect(windows.frames[1]?.minX == -200)
        #expect(windows.frames[2] == CGRect(x: 400, y: 25, width: 600, height: 775))
    }

    @Test func nextShortcutFinishesASlideStillUnderWay() {
        windows.frames = threeWindows()
        windows.focused = 1
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { false },
            slideDuration: .seconds(5))
        lanes.start()
        lanes.perform(.focusRight)
        lanes.stop()
        // Stopping mid-slide still puts everything back.
        #expect(windows.frames == threeWindows())
    }

    @Test func changesAreGatheredIntoOneLookOnceTheMouseIsUp() async {
        windows.frames = threeWindows()
        windows.focused = 1
        var mouseDown = true
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            isMouseDown: { mouseDown },
            slideDuration: .zero)
        lanes.start()
        // Dragged while the button is held: left where it is.
        let dragged = CGRect(x: 300, y: 200, width: 600, height: 775)
        windows.frames[1] = dragged
        windows.onChange()
        windows.onChange()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(windows.frames[1] == dragged)
        mouseDown = false
        for _ in 0..<500 where windows.frames[1] == dragged {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 600, height: 775))
    }

    @Test func dragShowsWhereTheWindowWillLandUntilLetGo() async {
        windows.frames = threeWindows()
        windows.focused = 1
        var mouseDown = false
        let dropZone = FakeLaneDropZone()
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            dropZone: dropZone, isMouseDown: { mouseDown }, pointer: { nil }, pointerDisplay: { "A" }, slideDuration: .zero)
        lanes.start()
        #expect(windows.frames[1] == CGRect(x: 0, y: 25, width: 600, height: 775))
        // Held and dragged past the middle of the next window.
        mouseDown = true
        windows.frames[1] = CGRect(x: 700, y: 100, width: 600, height: 775)
        windows.onChange()
        let landing = CGRect(x: 400, y: 25, width: 600, height: 775)
        for _ in 0..<500 where dropZone.shown.last != landing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(dropZone.shown.last == landing)
        #expect(dropZone.isShowing)
        // Let go: the place goes away and the window lands there.
        mouseDown = false
        for _ in 0..<500 where dropZone.isShowing || windows.frames[1] != landing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!dropZone.isShowing)
        #expect(windows.frames[1] == landing)
    }

    @Test func dragOfAWindowWhoseAppDoesNotAnswerShowsNothingButStillDrops() async {
        windows.frames = threeWindows()
        windows.focused = 1
        var mouseDown = false
        var point = CGPoint(x: 800, y: 300)
        let dropZone = FakeLaneDropZone()
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            dropZone: dropZone, isMouseDown: { mouseDown }, pointer: { point }, pointerDisplay: { "A" }, slideDuration: .zero)
        lanes.start()
        mouseDown = true
        windows.stuck = [1]
        windows.frames[1] = CGRect(x: 700, y: 100, width: 600, height: 775)
        windows.onChange()
        for _ in 0..<500 where windows.dragReads == 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Not asked again for the rest of the drag, however the pointer moves.
        for step in 1...5 {
            point = CGPoint(x: 800 + CGFloat(step), y: 300)
            try? await Task.sleep(for: .milliseconds(60))
        }
        #expect(windows.dragReads == 1)
        #expect(dropZone.shown.isEmpty)
        // It answers again by the time it's let go: dropped where it was let go, as ever.
        windows.stuck = []
        let looks = windows.looks
        mouseDown = false
        for _ in 0..<500 where windows.looks == looks {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(windows.frames[1] == CGRect(x: 400, y: 25, width: 600, height: 775))
    }

    @Test func heldMouseLooksForADropTargetOnlyWhenThePointerMovesOverARow() async {
        windows.frames = threeWindows()
        windows.focused = 1
        var mouseDown = false
        var point = CGPoint(x: 100, y: 100)
        var display = "A"
        let dropZone = FakeLaneDropZone()
        let lanes = LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            dropZone: dropZone, isMouseDown: { mouseDown }, pointer: { point }, pointerDisplay: { display },
            slideDuration: .zero)
        lanes.start()
        mouseDown = true
        // Dragged past half of the next window and stopped there, but its app first says it's
        // only a little way along, where it would go back to its own place.
        windows.frames[1] = CGRect(x: 400, y: 100, width: 600, height: 775)
        windows.late[1] = [CGRect(x: 100, y: 100, width: 600, height: 775)]
        point = CGPoint(x: 650, y: 300)
        windows.onChange()
        // It's asked again once the pointer has stopped, and the place follows.
        let landing = CGRect(x: 400, y: 25, width: 600, height: 775)
        for _ in 0..<500 where dropZone.shown.last != landing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(dropZone.shown.first == CGRect(x: 0, y: 25, width: 600, height: 775))
        #expect(dropZone.shown.last == landing)
        // Held still from then on: the window is left be, after a few more looks. Those looks
        // take longer on a busy machine, so wait for them to stop rather than for a set time.
        var reads = windows.dragReads
        for _ in 0..<50 {
            try? await Task.sleep(for: .milliseconds(200))
            if windows.dragReads == reads { break }
            reads = windows.dragReads
        }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(windows.dragReads == reads)
        #expect(dropZone.isShowing)
        // Moved: it's asked again.
        point = CGPoint(x: 660, y: 300)
        for _ in 0..<500 where windows.dragReads == reads {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(windows.dragReads > reads)
        // Over a display with no row: nothing to show, and nothing asked.
        display = "B"
        point = CGPoint(x: 1500, y: 300)
        let before = windows.dragReads
        for _ in 0..<500 where dropZone.isShowing {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(!dropZone.isShowing)
        #expect(windows.dragReads == before)
        // Let go, and the windows are looked at once more before the test ends.
        let looks = windows.looks
        mouseDown = false
        for _ in 0..<500 where windows.looks == looks {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(windows.frames[1] == landing)
    }
}

final class FakeLaneDropZone: LaneDropPresenting {
    private(set) var shown: [CGRect] = []
    private(set) var isShowing = false

    func show(at frame: CGRect) {
        shown.append(frame)
        isShowing = true
    }

    func hide() {
        isShowing = false
    }
}

struct LaneOverviewTests {
    private func lane(_ columns: [[Int]], widths: [CGFloat]) -> Lane {
        var lane = Lane(displayKey: "A")
        for (index, ids) in columns.enumerated() {
            lane.insert(ids[0], width: widths[index], after: nil)
            for id in ids.dropFirst() {
                lane.insert(id, width: widths[index], after: nil)
                lane.stack(id)
            }
        }
        return lane
    }

    @Test func windowsAreDrawnToScaleWithThePartOnScreenFramed() {
        var lane = lane([[1], [2], [3]], widths: [600, 600, 600])
        lane.scroll(by: 300)
        let overview = LaneOverview(
            lane: lane, area: CGSize(width: 1000, height: 800), current: 2, fitting: CGSize(width: 1000, height: 120))
        // The row is 1800 wide and the display 800 high: the height sets the scale.
        #expect(overview.size == CGSize(width: 270, height: 120))
        #expect(overview.tiles.map(\.id) == [1, 2, 3])
        #expect(overview.tiles[1].frame == CGRect(x: 90, y: 0, width: 90, height: 120))
        #expect(overview.view == CGRect(x: 45, y: 0, width: 150, height: 120))
        #expect(overview.current == 2)
    }

    @Test func longRowsShrinkToFitTheWidth() {
        let lane = lane([[1], [2], [3], [4]], widths: [1000, 1000, 1000, 1000])
        let overview = LaneOverview(
            lane: lane, area: CGSize(width: 1000, height: 800), current: nil, fitting: CGSize(width: 400, height: 120))
        #expect(overview.size == CGSize(width: 400, height: 80))
        #expect(overview.view.width == 100)
    }

    @Test func stackedWindowsShareTheirColumnsHeight() {
        let lane = lane([[1, 2], [3]], widths: [500, 500])
        let overview = LaneOverview(
            lane: lane, area: CGSize(width: 1000, height: 800), current: nil, fitting: CGSize(width: 1000, height: 100))
        #expect(overview.tiles.map(\.id) == [1, 2, 3])
        #expect(overview.tiles[0].frame == CGRect(x: 0, y: 0, width: 62.5, height: 50))
        #expect(overview.tiles[1].frame == CGRect(x: 0, y: 50, width: 62.5, height: 50))
        #expect(overview.tiles[2].frame == CGRect(x: 62.5, y: 0, width: 62.5, height: 100))
    }

    @Test func windowsAreDrawnAsTallAsTheyAreWithTheGapBetweenThem() {
        let lane = lane([[1], [2, 3]], widths: [500, 500])
        let spans = [1: LaneSpan(top: 4, height: 300), 2: LaneSpan(top: 4, height: 200), 3: LaneSpan(top: 212, height: 100)]
        let overview = LaneOverview(
            lane: lane, area: CGSize(width: 1000, height: 800), current: nil, fitting: CGSize(width: 1000, height: 100), gap: 8,
            spans: spans)
        // An eighth of the size: the 8-point gap is a point across.
        #expect(overview.tiles[0].frame == CGRect(x: 0.5, y: 0.5, width: 61.5, height: 37.5))
        #expect(overview.tiles[1].frame == CGRect(x: 63, y: 0.5, width: 61.5, height: 25))
        #expect(overview.tiles[2].frame == CGRect(x: 63, y: 26.5, width: 61.5, height: 12.5))
    }

    @Test func rowNarrowerThanTheDisplayIsDrawnDisplayWide() {
        let lane = lane([[1]], widths: [400])
        let overview = LaneOverview(
            lane: lane, area: CGSize(width: 1000, height: 800), current: 1, fitting: CGSize(width: 1000, height: 80))
        #expect(overview.size == CGSize(width: 100, height: 80))
        #expect(overview.view == CGRect(x: 0, y: 0, width: 100, height: 80))
    }

    @Test func panelGoesWherePicked() {
        let area = CGRect(x: 0, y: 25, width: 1000, height: 775)
        let size = CGSize(width: 284, height: 104)
        let top = LaneOverview.frame(of: size, in: area, at: .top)
        let middle = LaneOverview.frame(of: size, in: area, at: .middle)
        let bottom = LaneOverview.frame(of: size, in: area, at: .bottom)
        // The panel adds its padding all round, and is centered across the display.
        #expect(top == CGRect(x: 350, y: 49, width: 300, height: 120))
        #expect(middle.midY.rounded() == area.midY.rounded())
        #expect(bottom.maxY == area.maxY - LaneOverview.margin)
        #expect(Set([top.minX, middle.minX, bottom.minX]) == [350])
    }
}

final class FakeLaneOverview: LaneOverviewPresenting {
    struct Showing {
        let overview: LaneOverview
        let frame: CGRect
        let windows: [LaneOverview.Window]
        let animated: Bool
    }

    private(set) var shown: [Showing] = []
    private(set) var isShowing = false

    func show(_ overview: LaneOverview, at frame: CGRect, windows: [LaneOverview.Window], animated: Bool) {
        shown.append(Showing(overview: overview, frame: frame, windows: windows, animated: animated))
        isShowing = true
    }

    func hide() {
        isShowing = false
    }
}

struct LaneOverviewControllerTests {
    private let store = TestDefaults()
    private let windows = FakeLaneWindows()
    private let overview = FakeLaneOverview()

    private func makeController() -> LanesController {
        windows.frames = [
            1: CGRect(x: 20, y: 40, width: 600, height: 300),
            2: CGRect(x: 300, y: 80, width: 600, height: 400),
            3: CGRect(x: 500, y: 120, width: 600, height: 500),
        ]
        windows.focused = 1
        return LanesController(
            defaults: store.defaults, shortcuts: Shortcuts(defaults: store.defaults, center: FakeHotKeys()), windows: windows,
            overview: overview, isMouseDown: { false }, pointerDisplay: { "A" }, slideDuration: .zero)
    }

    @Test func swipeShowsTheRowFollowingTheFingersAndSteppingAlong() async throws {
        let lanes = makeController()
        lanes.start()
        #expect(overview.shown.isEmpty)
        lanes.scroll(by: 20)
        let showing = try #require(overview.shown.last)
        #expect(overview.isShowing)
        #expect(!showing.animated)
        #expect(showing.overview.tiles.map(\.id) == [1, 2, 3])
        #expect(showing.overview.current == 1)
        // The part on screen has moved along with the fingers.
        let scale = showing.overview.size.height / 775
        #expect(abs(showing.overview.view.minX - 20 * scale) < 0.01)
        #expect(showing.windows.map(\.id) == [1, 2, 3])
        #expect(showing.windows.map(\.pid) == [101, 102, 103])
        #expect(showing.windows.map(\.number) == [1001, 1002, 1003])
        // At the bottom by default, centered across the display.
        #expect(showing.frame.maxY == 800 - LaneOverview.margin)
        #expect(abs(showing.frame.midX - 500) <= 1)

        // Far enough: the row steps to the second window, and the picture jumps with it.
        lanes.scroll(by: 30)
        let stepped = try #require(overview.shown.last)
        #expect(stepped.animated)
        #expect(stepped.overview.current == 2)
        #expect(abs(stepped.overview.view.minX - 210 * scale) < 0.01)

        lanes.endScroll()
        let ended = try #require(overview.shown.last)
        #expect(ended.overview.current == 2)
        #expect(ended.animated)
        // The rest of the swipe is let go of.
        #expect(abs(ended.overview.view.minX - 200 * scale) < 0.01)
        // It stays a moment, then goes.
        #expect(overview.isShowing)
        await waitUntil { !overview.isShowing }
        #expect(!overview.isShowing)
    }

    @Test func wheelShowsTheRowSteppingAlong() async {
        let lanes = makeController()
        lanes.start()
        lanes.stepFocus(by: 1)
        #expect(overview.shown.last?.overview.current == 2)
        #expect(overview.shown.last?.animated == true)
        await waitUntil { !overview.isShowing }
        #expect(!overview.isShowing)
    }

    @Test func positionIsKeptAndOffShowsNothing() {
        let lanes = makeController()
        #expect(lanes.overviewPosition == .bottom)
        lanes.overviewPosition = .top
        lanes.start()
        lanes.scroll(by: 150)
        #expect(overview.shown.last?.frame.minY == 25 + LaneOverview.margin)
        lanes.overviewPosition = .off
        #expect(!overview.isShowing)
        let count = overview.shown.count
        lanes.scroll(by: 100)
        lanes.endScroll()
        lanes.stepFocus(by: 1)
        #expect(overview.shown.count == count)
        lanes.stop()

        let again = makeController()
        #expect(again.overviewPosition == .off)
    }

    @Test func stoppingPutsTheOverviewAway() {
        let lanes = makeController()
        lanes.start()
        lanes.scroll(by: 150)
        #expect(overview.isShowing)
        lanes.stop()
        #expect(!overview.isShowing)
    }
}
