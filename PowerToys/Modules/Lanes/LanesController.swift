import AppKit
import Observation

/// Keeps each display's windows in one row that scrolls sideways. New windows open beside the
/// focused one, and the row scrolls to whichever window has the keyboard.
@Observable
final class LanesController {
    enum Action: CaseIterable, Identifiable {
        case focusLeft, focusRight, focusUp, focusDown, moveLeft, moveRight, stack, unstack, cycleWidth, toggleFloating

        var id: Self { self }

        var title: String {
            switch self {
            case .focusLeft: "Focus window to the left"
            case .focusRight: "Focus window to the right"
            case .focusUp: "Focus window above"
            case .focusDown: "Focus window below"
            case .moveLeft: "Move window left"
            case .moveRight: "Move window right"
            case .stack: "Stack under window on the left"
            case .unstack: "Move window out of its stack"
            case .cycleWidth: "Switch to next width"
            case .toggleFloating: "Leave window out, or let it back in"
            }
        }

        var shortcut: ShortcutDefinition {
            ShortcutDefinition(id: "lanes.\(self)", module: .lanes, title: title, defaultHotKey: nil)
        }

        fileprivate var step: LaneBoard.Step? {
            switch self {
            case .focusLeft: .focus(-1)
            case .focusRight: .focus(1)
            case .focusUp: .focusStack(-1)
            case .focusDown: .focusStack(1)
            case .moveLeft: .move(-1)
            case .moveRight: .move(1)
            case .stack: .stack
            case .unstack: .unstack
            case .cycleWidth: .cycleWidth
            case .toggleFloating: nil
            }
        }
    }

    /// The keys to hold while swiping sideways with two fingers, or turning the mouse wheel, to scroll a row.
    enum ScrollModifier: String, CaseIterable, Identifiable {
        case off, option, control, command, controlOption, commandOption

        var id: Self { self }

        var title: String {
            switch self {
            case .off: "Off"
            case .option: "⌥ Option"
            case .control: "⌃ Control"
            case .command: "⌘ Command"
            case .controlOption: "⌃⌥ Control and Option"
            case .commandOption: "⌥⌘ Option and Command"
            }
        }

        fileprivate var flags: CGEventFlags? {
            switch self {
            case .off: nil
            case .option: .maskAlternate
            case .control: .maskControl
            case .command: .maskCommand
            case .controlOption: [.maskControl, .maskAlternate]
            case .commandOption: [.maskAlternate, .maskCommand]
            }
        }
    }

    private(set) var isRunning = false

    /// Off until the user picks keys: held with a swipe, they're taken from every app.
    var scrollModifier: ScrollModifier {
        didSet {
            defaults.set(scrollModifier.rawValue, forKey: Self.scrollModifierKey)
            updateScrollTap()
        }
    }

    static let scrollModifierKey = "lanes.scrollModifier"

    /// Where a picture of the whole row shows while it's scrolled with a swipe or the wheel.
    var overviewPosition: LaneOverview.Position {
        didSet {
            defaults.set(overviewPosition.rawValue, forKey: Self.overviewPositionKey)
            if overviewPosition == .off { hideOverview() }
        }
    }

    static let overviewPositionKey = "lanes.overview"

    /// Whether windows are made as tall as the display allows. Off, each keeps its own
    /// height, at the top of the display, with a stack's windows one below the other.
    var fillsHeight: Bool {
        didSet {
            guard fillsHeight != oldValue else { return }
            defaults.set(fillsHeight, forKey: Self.fillsHeightKey)
            board.fillsHeight = fillsHeight
            refresh()
        }
    }

    static let fillsHeightKey = "lanes.fillsHeight"

    /// The space around and between windows, in points: one of `gaps`.
    var gap: Int {
        didSet {
            guard gap != oldValue else { return }
            defaults.set(gap, forKey: Self.gapKey)
            board.setGap(CGFloat(gap))
            refresh()
        }
    }

    static let gapKey = "lanes.gap"
    /// Even, so each window keeps a whole number of points of it on every side.
    static let gaps = [0, 4, 8, 12, 16, 24]
    static let placesKey = "lanes.places"
    /// How long after displays change, or the Mac wakes, macOS may go on moving and resizing
    /// windows by itself, in seconds.
    static let reshuffleTime: TimeInterval = 5

    /// Where a window was put and where it was before, kept on disk while Lanes runs. If the
    /// app goes away without putting windows back, the next start finds them by these.
    private struct SavedPlace: Codable, Equatable {
        let pid: pid_t
        /// When the process started: after a restart the same number is some other app's.
        let started: Date
        let placed: CGRect
        let original: CGRect
    }

    let shortcuts: Shortcuts
    private let defaults: UserDefaults

    @ObservationIgnored private let windows: any LaneWindowSystem
    @ObservationIgnored private let isMouseDown: () -> Bool
    @ObservationIgnored private var board = LaneBoard()
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    /// A window just brought forward by a shortcut. macOS takes a moment to say it has the
    /// keyboard; until then the old one still seems to, and the row would scroll back to it.
    @ObservationIgnored private var awaitedFocus: (id: Int, until: Date)?
    /// How long windows take to slide to their new places; zero makes them jump.
    @ObservationIgnored private let slideDuration: Duration
    /// The windows sliding now, and the task moving them.
    @ObservationIgnored private var sliding: [LaneMove] = []
    @ObservationIgnored private var slideTask: Task<Void, Never>?
    @ObservationIgnored private let isTrusted: () -> Bool
    @ObservationIgnored private let pointerDisplay: () -> String?
    @ObservationIgnored private var scrollTap: LaneScrollTap?
    @ObservationIgnored private let overview: (any LaneOverviewPresenting)?
    /// Shows where a window being dragged along its row would land.
    @ObservationIgnored private let dropZone: (any LaneDropPresenting)?
    @ObservationIgnored private let pointer: () -> CGPoint?
    /// Where the pointer was at the last look for a drop target, while the mouse is held, and
    /// how many looks since it stopped there.
    @ObservationIgnored private var dragPointer: CGPoint?
    @ObservationIgnored private var looksSinceStill = 0
    /// The app of the window being dragged didn't answer in time, and isn't asked again until
    /// the drag ends.
    @ObservationIgnored private var dragGaveUp = false
    /// Waiting to put the overview away once scrolling has stopped.
    @ObservationIgnored private var overviewHide: Task<Void, Never>?
    /// The swipe under way, if it's over a row.
    @ObservationIgnored private var flick: Flick?
    @ObservationIgnored private var swipeEnd: Task<Void, Never>?
    /// Windows that weren't where they were sent when last moved: what was asked, where they
    /// were when last looked at, and how many looks so far. An app that animates is still on
    /// its way there; one that won't take the frame stays put. Until a window has stopped
    /// changing it counts as where it was sent.
    @ObservationIgnored private var unsettled: [Int: (asked: CGRect, seen: CGRect, looks: Int)] = [:]
    @ObservationIgnored private var widthCheck: Task<Void, Never>?
    /// Waiting for Accessibility to be allowed, to arrange the windows once it is.
    @ObservationIgnored private var readyCheck: Task<Void, Never>?
    /// Waiting to ask an app that wasn't answering again.
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// A swipe is under way where there's no row to scroll, and is let go by.
    @ObservationIgnored private var swipeIsIdle = false
    /// Whether the mouse button was down since the windows were last arranged.
    @ObservationIgnored private var wasDragging = false
    /// Places saved by a run that never put its windows back, not yet matched to a window.
    @ObservationIgnored private var recovering: [SavedPlace] = []
    /// What was last written down, to leave the disk alone while nothing has changed.
    @ObservationIgnored private var saved: [SavedPlace]?
    @ObservationIgnored private let startTime: (pid_t) -> Date?
    /// How long a display can be gone before its rows are given up, in seconds.
    @ObservationIgnored private let displayGrace: TimeInterval
    /// Since when a display with a row has been missing.
    @ObservationIgnored private var displayGoneAt: Date?
    /// How long after waking a display with a row is waited for, in seconds: one coming out of
    /// sleep can take a good while longer to be found than one that only blinked.
    @ObservationIgnored private let wakeGrace: TimeInterval
    /// Whether the Mac or its displays are asleep, when displays come and go and nothing is arranged.
    @ObservationIgnored private var isAsleep = false
    /// When the Mac or its displays last woke.
    @ObservationIgnored private var wokeAt = Date.distantPast
    /// Each display's place at the last look, to tell when they change.
    @ObservationIgnored private var lastDisplays: [String: CGRect]?
    @ObservationIgnored private let now: () -> Date
    /// When each process with an arranged window started, which doesn't change, asked once.
    @ObservationIgnored private var starts: [pid_t: Date] = [:]

    init(
        defaults: UserDefaults = .standard, shortcuts: Shortcuts, windows: any LaneWindowSystem = LiveLaneWindows(),
        isTrusted: @escaping () -> Bool = { false }, overview: (any LaneOverviewPresenting)? = nil,
        dropZone: (any LaneDropPresenting)? = nil,
        isMouseDown: @escaping () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 },
        pointer: @escaping () -> CGPoint? = { Displays.flip(NSEvent.mouseLocation) },
        pointerDisplay: (() -> String?)? = nil,
        startTime: @escaping (pid_t) -> Date? = { ProcessStart.read($0) },
        slideDuration: Duration = .milliseconds(220), displayGrace: TimeInterval = 3, wakeGrace: TimeInterval = 20,
        now: @escaping () -> Date = { .now }
    ) {
        self.defaults = defaults
        self.shortcuts = shortcuts
        self.windows = windows
        self.isTrusted = isTrusted
        self.overview = overview
        self.dropZone = dropZone
        self.isMouseDown = isMouseDown
        self.pointer = pointer
        // The display under the pointer, unless told otherwise.
        self.pointerDisplay =
            pointerDisplay ?? {
                pointer().flatMap { Displays.screen(at: $0) }.map { Displays.key(for: $0) }
            }
        self.startTime = startTime
        self.slideDuration = slideDuration
        self.displayGrace = displayGrace
        self.wakeGrace = wakeGrace
        self.now = now
        scrollModifier = defaults.string(forKey: Self.scrollModifierKey).flatMap(ScrollModifier.init(rawValue:)) ?? .off
        overviewPosition =
            defaults.string(forKey: Self.overviewPositionKey).flatMap(LaneOverview.Position.init(rawValue:)) ?? .bottom
        fillsHeight = defaults.object(forKey: Self.fillsHeightKey) as? Bool ?? true
        gap = (defaults.object(forKey: Self.gapKey) as? Int).flatMap { Self.gaps.contains($0) ? $0 : nil } ?? 0
        board.fillsHeight = fillsHeight
        board.setGap(CGFloat(gap))
    }

    // MARK: Lifecycle

    /// - Parameter lookingNow: Whether to arrange the windows before returning. Looking at
    ///   every app's windows takes a moment, which the app's own launch needn't wait for.
    func start(lookingNow: Bool = true) {
        guard !isRunning else { return }
        isRunning = true
        for action in Action.allCases {
            shortcuts.activate(action.shortcut) { [weak self] in self?.perform(action) }
        }
        windows.onChange = { [weak self] in self?.setNeedsRefresh() }
        windows.onClose = { [weak self] id in
            self?.board.close(id, now: self?.now() ?? .now)
            self?.unsettled[id] = nil
            // Its process may be gone too, and its number given to another in time.
            self?.starts = [:]
        }
        windows.onSleep = { [weak self] in self?.fallAsleep() }
        windows.onWake = { [weak self] in self?.wakeUp() }
        windows.start()
        updateScrollTap()
        // Places kept from a run that didn't put its windows back. Those of apps that have since
        // quit are no use, and nor are those whose number now belongs to another process.
        let kept = defaults.data(forKey: Self.placesKey).flatMap { try? JSONDecoder().decode([SavedPlace].self, from: $0) } ?? []
        recovering = kept.filter { ProcessStart.isSame($0.pid, startedAt: $0.started, read: startTime) }
        starts = [:]
        lastDisplays = nil
        saved = nil
        if lookingNow {
            refresh()
        } else {
            setNeedsRefresh()
        }
    }

    /// Stops arranging and puts every window back where it was.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        updateScrollTap()
        for action in Action.allCases {
            shortcuts.deactivate(action.shortcut)
        }
        // A swipe or slide under way is dropped where it is: every window is about to move anyway.
        swipeEnd?.cancel()
        swipeEnd = nil
        flick = nil
        swipeIsIdle = false
        hideOverview()
        endDrag()
        slideTask?.cancel()
        slideTask = nil
        sliding = []
        pendingRefresh?.cancel()
        pendingRefresh = nil
        widthCheck?.cancel()
        widthCheck = nil
        readyCheck?.cancel()
        readyCheck = nil
        retry?.cancel()
        retry = nil
        unsettled = [:]
        awaitedFocus = nil
        isAsleep = false
        wokeAt = .distantPast
        displayGoneAt = nil
        // Every window is to go back, those of apps that weren't answering a moment ago too.
        windows.askAgain()
        // A window that can't be put back now, its app not answering, is kept to be found later.
        var unmoved: [SavedPlace] = []
        let records = Dictionary(board.records.map { ($0.id, $0) }) { first, _ in first }
        for move in board.restorations() where windows.apply(move) == nil {
            // Only one held up by its app: a window that's simply gone has nowhere to go back to.
            if windows.isHeldUp(move.id), let record = records[move.id], let place = place(of: record) {
                unmoved.append(place)
            }
        }
        board = LaneBoard()
        // So are windows an earlier run left arranged on a Space not shown since.
        write(recovering + unmoved)
        recovering = []
        windows.stop()
    }

    // MARK: Shortcuts

    func perform(_ action: Action) {
        guard isRunning, windows.isReady, !wokeByHand() else { return }
        endScroll()
        finishSlide()
        guard let step = action.step else {
            guard let left = windows.toggleFloating() else {
                refresh()
                return
            }
            // A window left out goes back to where it was before it joined a row. One that can't
            // be moved now, its app not answering, stays in the row, with its place to go back to kept.
            if windows.isHeldUp(left) {
                _ = windows.toggleFloating()
            } else if let move = board.release(left) {
                _ = windows.apply(move)
            }
            refresh()
            return
        }
        change { board, snapshot in board.perform(step, in: snapshot) }
    }

    /// Steps the focus along the row under the pointer, as the mouse wheel does.
    func stepFocus(by places: Int) {
        guard isRunning, windows.isReady, !wokeByHand(), let display = pointerDisplay() else { return }
        endScroll()
        finishSlide()
        guard let snapshot = change({ board, _ in board.stepFocus(by: places, on: display) }) else { return }
        // There's no telling when the wheel has stopped, so the overview stays a moment after each notch.
        showOverview(on: display, displays: snapshot.displays, animated: true)
        hideOverview(after: .milliseconds(900))
    }

    /// Makes a change to the lanes as they are now and arranges the windows to match, bringing
    /// forward the window the change returns. Returns the windows as they were found, unless
    /// they're being left be.
    @discardableResult
    private func change(_ make: (inout LaneBoard, LaneSnapshot) -> Int?) -> LaneSnapshot? {
        let snapshot = current()
        guard !waitsForADisplay(snapshot) else { return nil }
        board.sync(snapshot, afterDrag: wasDragging, now: now())
        arrange(snapshot, bringing: make(&board, snapshot))
        return snapshot
    }

    /// Arranges the windows, then brings `forward` to the front if there is one.
    private func arrange(_ snapshot: LaneSnapshot, bringing forward: Int?) {
        var snapshot = snapshot
        if let forward {
            awaitedFocus = (forward, Date.now.addingTimeInterval(0.5))
            snapshot.focused = forward
        }
        arrange(snapshot)
        if let forward { windows.focus(forward) }
    }

    // MARK: Arranging

    /// Looks at the windows again soon. Changes come in bursts, and each of the app's own moves
    /// comes back as one, so they're gathered up; and windows aren't moved under a drag or
    /// looked at mid-slide or mid-swipe.
    private func setNeedsRefresh() {
        // Putting windows back on the way out can find one gone, which is heard of as a change.
        guard isRunning else { return }
        if isMouseDown() { wasDragging = true }
        guard pendingRefresh == nil else { return }
        pendingRefresh = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(50))
                if self?.isMouseDown() == true {
                    self?.wasDragging = true
                    self?.showDropTarget()
                } else {
                    // Let go: the place goes at once, though a slide may keep the windows waiting.
                    self?.endDrag()
                }
            } while !Task.isCancelled && self?.isBusy == true
            guard !Task.isCancelled, let self else { return }
            pendingRefresh = nil
            endDrag()
            refresh()
        }
    }

    /// Shows where the window being dragged would land if let go now, or puts the place away
    /// when no window is being dragged along its row. The window being dragged has the keyboard.
    /// The mouse is held for all sorts besides, so its app is asked only while the pointer is
    /// moving, and only over a display with a row. Apps say where a window is a moment behind
    /// the pointer, so it's asked a few more times once the pointer stops. One that doesn't
    /// answer in time isn't asked again during the drag, which then shows no place.
    private func showDropTarget() {
        guard let dropZone else { return }
        // What can be told without asking any app is seen to at every look.
        guard isRunning, !isAsleep, !dragGaveUp, flick == nil, slideTask == nil, let display = pointerDisplay(),
            board.lane(on: display) != nil
        else {
            hideDropTarget()
            return
        }
        let point = pointer()
        if let point, point == dragPointer {
            guard looksSinceStill < Self.looksOnceStill else { return }
            looksSinceStill += 1
        } else {
            looksSinceStill = 0
        }
        dragPointer = point
        switch windows.draggedWindow() {
        case .window(let id, let frame):
            if let target = board.dropTarget(of: id, at: frame, pointer: point, now: now()) {
                dropZone.show(at: target)
            } else {
                dropZone.hide()
            }
        case .none:
            dropZone.hide()
        case .notAnswering:
            dragGaveUp = true
            dropZone.hide()
        }
    }

    private func hideDropTarget() {
        dragPointer = nil
        looksSinceStill = 0
        dropZone?.hide()
    }

    /// The mouse is up, or Lanes is stopping or sleeping: the next drag starts afresh.
    private func endDrag() {
        dragGaveUp = false
        hideDropTarget()
    }

    /// How many times the window being dragged is looked at after the pointer stops, 50ms
    /// apart: long enough for an app slow to say where the window went.
    private static let looksOnceStill = 6

    /// Whether windows are being moved by hand or are on their way somewhere, when they aren't
    /// to be looked at or moved from here.
    private var isBusy: Bool { isMouseDown() || slideTask != nil || flick != nil }

    /// Brings the lanes in line with the screen, and the windows in line with their lanes.
    func refresh() {
        guard isRunning else { return }
        guard windows.isReady else {
            waitUntilReady()
            return
        }
        // Nothing is looked at while asleep: waking looks at everything.
        guard !isAsleep else { return }
        endScroll()
        finishSlide()
        let snapshot = current()
        guard !waitsForADisplay(snapshot) else { return }
        board.sync(snapshot, afterDrag: wasDragging, now: now())
        arrange(snapshot)
        askSilentAppsAgain()
    }

    /// Whether to leave the windows be: the Mac is asleep, or a display with a row has only
    /// just gone. It's looked for again in a moment; one still gone after a few seconds, or
    /// longer just after waking, has its rows put away until it's back, and its windows join
    /// the displays left meanwhile. With no display at all there's nowhere for the windows to
    /// go, and they're left be however long that lasts.
    private func waitsForADisplay(_ snapshot: LaneSnapshot) -> Bool {
        let waits = isWaitingForADisplay(snapshot)
        // macOS may be moving windows about all the while, and for a while after: the first
        // look at them once the wait is over mustn't take that for the user's doing.
        if waits { board.expectReshuffle(until: now().addingTimeInterval(Self.reshuffleTime)) }
        return waits
    }

    private func isWaitingForADisplay(_ snapshot: LaneSnapshot) -> Bool {
        // Waking looks at everything afresh.
        guard !isAsleep else { return true }
        guard board.isMissingADisplay(in: snapshot) else {
            displayGoneAt = nil
            return false
        }
        // With none at all, there's nothing to time, nor to look again for: one turning up is
        // heard of as a change, and the wait for any still missing starts then.
        guard !snapshot.displays.isEmpty else {
            displayGoneAt = nil
            return true
        }
        let since = displayGoneAt ?? now()
        displayGoneAt = since
        let time = now()
        guard time.timeIntervalSince(since) < displayGrace || time.timeIntervalSince(wokeAt) < wakeGrace else { return false }
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            retry = nil
            setNeedsRefresh()
        }
        return true
    }

    /// The Mac or its displays went to sleep. Displays drop out and windows are shuffled about
    /// until they wake, none of which is to change the rows.
    private func fallAsleep() {
        guard isRunning else { return }
        // A swipe or slide under way is finished first, while windows can still be arranged.
        endScroll()
        finishSlide()
        hideOverview()
        endDrag()
        isAsleep = true
        // Where windows are found now isn't where their apps would have them.
        widthCheck?.cancel()
        widthCheck = nil
        unsettled = [:]
        pendingRefresh?.cancel()
        pendingRefresh = nil
        retry?.cancel()
        retry = nil
    }

    /// The Mac or its displays woke. A display missing since before the sleep is waited for
    /// from now, not from when it went.
    private func wakeUp() {
        guard isRunning else { return }
        isAsleep = false
        wokeAt = now()
        displayGoneAt = nil
        board.expectReshuffle(until: wokeAt.addingTimeInterval(Self.reshuffleTime))
        // Apps asked while the Mac was going to sleep may not have answered.
        windows.askAgain()
        setNeedsRefresh()
    }

    /// Whether a shortcut, wheel or swipe came while asleep, which it can't have: a wake went
    /// unheard of, or the keys beat it here. It wakes Lanes, and is let go by.
    private func wokeByHand() -> Bool {
        guard isAsleep else { return false }
        wakeUp()
        return true
    }

    /// An app that didn't answer is asked again when it's next due, without waiting for some
    /// other window to change: until then its windows may not be where they belong.
    private func askSilentAppsAgain() {
        retry?.cancel()
        retry = nil
        guard let due = windows.askAgainAt else { return }
        retry = Task { [weak self] in
            // Never at once, whatever is said to be due: a look that changes nothing mustn't bring on the next.
            try? await Task.sleep(for: .seconds(max(due.timeIntervalSinceNow, 0.5) + 0.05))
            guard !Task.isCancelled, let self else { return }
            retry = nil
            setNeedsRefresh()
        }
    }

    /// Accessibility may be allowed later, in System Settings; the windows are arranged once it is.
    private func waitUntilReady() {
        guard readyCheck == nil else { return }
        readyCheck = Task { [weak self] in
            while !Task.isCancelled, self?.windows.isReady == false {
                try? await Task.sleep(for: .seconds(2))
            }
            guard !Task.isCancelled, let self else { return }
            readyCheck = nil
            // Apps asked before it was allowed couldn't answer; they're asked afresh.
            windows.askAgain()
            refresh()
        }
    }

    private func current() -> LaneSnapshot {
        var snapshot = windows.snapshot()
        // macOS moves and resizes windows by itself as displays come, go or change size.
        let displays = Dictionary(snapshot.displays.map { ($0.key, $0.frame) }) { first, _ in first }
        if let lastDisplays, lastDisplays != displays {
            board.expectReshuffle(until: now().addingTimeInterval(Self.reshuffleTime))
        }
        lastDisplays = displays
        recover(in: snapshot)
        for index in snapshot.windows.indices {
            if let asked = unsettled[snapshot.windows[index].id]?.asked {
                snapshot.windows[index] = LaneSnapshot.Window(
                    id: snapshot.windows[index].id, frame: asked, owner: snapshot.windows[index].owner)
            }
        }
        if let awaited = awaitedFocus {
            if awaited.until < .now || snapshot.focused == awaited.id {
                awaitedFocus = nil
            } else if snapshot.windows.contains(where: { $0.id == awaited.id }) {
                snapshot.focused = awaited.id
            }
        }
        return snapshot
    }

    private func arrange(_ snapshot: LaneSnapshot) {
        let moves = board.layout(snapshot, afterDrag: wasDragging, now: now())
        wasDragging = false
        if slideDuration > .zero, moves.contains(where: { $0.slide != nil }) {
            slide(moves)
            return
        }
        for move in moves {
            apply(move)
        }
        if !moves.isEmpty { save() }
    }

    /// Makes a move and records how it went.
    private func apply(_ move: LaneMove) {
        if let actual = windows.apply(move) {
            settle(move, at: actual)
        } else if windows.isHeldUp(move.id) {
            // Its app isn't answering: the window isn't there yet, and is sent again later.
            board.missed(move.id)
        }
    }

    /// Records where a moved window ended up. Anywhere other than where it was sent isn't
    /// believed yet: the window counts as being there until it has stopped changing.
    private func settle(_ move: LaneMove, at actual: CGRect) {
        guard !LaneBoard.near(actual, move.frame) else {
            unsettled[move.id] = nil
            board.settle(move.id, at: actual)
            return
        }
        board.settle(move.id, at: move.frame)
        unsettled[move.id] = (move.frame, actual, 0)
        guard widthCheck == nil else { return }
        widthCheck = Task { [weak self] in
            while !Task.isCancelled, self?.unsettled.isEmpty == false {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                self?.confirmPlaces()
            }
            self?.widthCheck = nil
        }
    }

    /// Looks again at the windows that weren't where they were sent. One that's where it was
    /// at the last look has stopped. If that's where it was sent, it was only on its way. If
    /// not, that's where its app will have it: commonly a width or height of the app's own,
    /// which the row then makes room for. One still changing is looked at again, a second's
    /// worth of times at most.
    func confirmPlaces() {
        guard isRunning, !isAsleep, !unsettled.isEmpty else { return }
        var stopped = false
        for (id, doubt) in unsettled {
            let frame = windows.frame(of: id)
            if let frame, !LaneBoard.near(frame, doubt.seen), doubt.looks < 8 {
                unsettled[id] = (doubt.asked, frame, doubt.looks + 1)
                continue
            }
            unsettled[id] = nil
            if let frame { board.settle(id, at: frame) }
            stopped = true
        }
        guard stopped, unsettled.isEmpty else { return }
        // Not under a drag, a swipe or a slide, which it would cut short.
        if isBusy { setNeedsRefresh() } else { refresh() }
    }

    // MARK: Recovering

    /// Writes down where every arranged window was put and where it was before.
    private func save() {
        write(board.records.compactMap(place(of:)) + recovering)
    }

    private func place(of record: (id: Int, placed: CGRect, original: CGRect)) -> SavedPlace? {
        guard let pid = windows.owner(of: record.id), let started = starts[pid] ?? startTime(pid) else { return nil }
        starts[pid] = started
        return SavedPlace(pid: pid, started: started, placed: record.placed, original: record.original)
    }

    private func write(_ places: [SavedPlace]) {
        guard places != saved else { return }
        saved = places
        if places.isEmpty {
            defaults.removeObject(forKey: Self.placesKey)
        } else {
            defaults.set(try? JSONEncoder().encode(places), forKey: Self.placesKey)
        }
    }

    /// Windows still where an earlier run left them get back the places they had before it.
    private func recover(in snapshot: LaneSnapshot) {
        guard !recovering.isEmpty else { return }
        for window in snapshot.windows where board.originals[window.id] == nil {
            guard let pid = windows.owner(of: window.id),
                let index = recovering.firstIndex(where: {
                    $0.pid == pid && LaneBoard.isSamePlace($0.placed, window.frame, in: snapshot.displays)
                })
            else { continue }
            board.adopt(recovering.remove(at: index).original, for: window.id)
        }
    }

    // MARK: Scrolling by hand

    private func updateScrollTap() {
        scrollTap?.stop()
        scrollTap = nil
        guard isRunning, let flags = scrollModifier.flags else { return }
        // Swiping left moves what's on screen left, as scrolling does everywhere else.
        scrollTap = LaneScrollTap(
            flags: flags, isTrusted: isTrusted,
            onScroll: { [weak self] distance, saysWhenItEnds in self?.scroll(by: -distance, saysWhenItEnds: saysWhenItEnds) },
            onLift: { [weak self] in self?.swipeLifted() },
            // Turning the wheel towards you goes on along the row, as it goes on down a page.
            onNotch: { [weak self] notch in self?.stepFocus(by: notch < 0 ? 1 : -1) })
        scrollTap?.start()
    }

    /// How far a swipe goes to step the row one window along. The first step comes soon, so a
    /// short flick is enough; each further step the same way takes a good deal more, and one
    /// back the other way somewhat more, so a finger that wavers doesn't flick back and forth.
    static let firstStep: CGFloat = 40
    static let nextStep: CGFloat = 240
    static let backStep: CGFloat = 120

    /// A swipe over a row.
    private struct Flick {
        let display: String
        /// The displays at the last look, for the overview.
        var displays: [LaneDisplay]
        /// The look taken as the swipe started, for its first step to go by.
        var start: LaneSnapshot?
        /// How far the swipe has gone since the row last stepped, and which way that step went.
        var distance: CGFloat = 0
        var lastStep = 0
        /// Whether the end of the row was found by a fresh look since the last step, rather
        /// than by the row as it was: the focus may have moved since.
        var endChecked = false

        func need(towards direction: Int) -> CGFloat {
            switch lastStep {
            case 0: LanesController.firstStep
            case direction: LanesController.nextStep
            default: LanesController.backStep
            }
        }
    }

    /// Takes a swipe along the row under the pointer by `distance`. The windows don't follow
    /// the fingers, as moving other apps' windows can't keep up with them: once the swipe has
    /// gone far enough, the row slides one window along, as it does for the wheel, and on
    /// again for each further stretch. The overview follows the fingers. A swipe that says
    /// when it ends goes on, through any pause with the fingers down, until it does. One that
    /// doesn't is over when nothing more comes for a moment.
    func scroll(by distance: CGFloat, saysWhenItEnds: Bool = false) {
        guard isRunning, windows.isReady, !wokeByHand() else { return }
        // Even one that says when it ends is given up on in time, should its end go missing.
        endSwipe(after: saysWhenItEnds ? .seconds(3) : .milliseconds(150))
        guard !swipeIsIdle else { return }
        if flick == nil {
            // Looking at every window is slow, so it's done once a swipe, even one over a
            // display with no row, which is then let go by until it ends.
            guard let display = pointerDisplay() else {
                swipeIsIdle = true
                return
            }
            let snapshot = current()
            guard !waitsForADisplay(snapshot) else {
                swipeIsIdle = true
                return
            }
            // A window dragged just before the swipe is dropped where it was let go first.
            let dragged = wasDragging
            board.sync(snapshot, afterDrag: dragged, now: now())
            guard board.lane(on: display) != nil else {
                swipeIsIdle = true
                return
            }
            if dragged { arrange(snapshot) }
            flick = Flick(display: display, displays: snapshot.displays, start: dragged ? nil : snapshot)
        }
        guard var flick else { return }
        flick.distance += distance
        let places = plan(&flick)
        if places != 0 {
            if let snapshot = step(by: places, on: flick.display, using: flick.start) {
                flick.displays = snapshot.displays
            }
            flick.start = nil
            flick.endChecked = false
        }
        self.flick = flick
        showOverview(on: flick.display, displays: flick.displays, shift: flick.distance, animated: places != 0)
    }

    /// How many places the row steps for the distance a swipe has built up, which is used up.
    /// At the end of the row there's nowhere to go: the distance is let go of, so swiping on
    /// towards it builds up nothing to undo on the way back.
    private func plan(_ flick: inout Flick) -> Int {
        var places = 0
        while flick.distance != 0 {
            let direction = flick.distance > 0 ? 1 : -1
            let need = flick.need(towards: direction)
            guard abs(flick.distance) >= need else { break }
            guard canStep(places + direction, on: flick.display) else {
                // The row may be out of date, the focus having moved since the last look: one
                // more look, before taking this for the end.
                if !flick.endChecked, places == 0 {
                    flick.endChecked = true
                    let snapshot = current()
                    if !waitsForADisplay(snapshot) {
                        board.sync(snapshot, now: now())
                        flick.start = snapshot
                        if canStep(direction, on: flick.display) { continue }
                    }
                }
                flick.distance = 0
                break
            }
            places += direction
            flick.distance -= CGFloat(direction) * need
            flick.lastStep = direction
        }
        return places
    }

    /// Whether the row on a display has a window `places` along from the focused one.
    /// Told without looking at any window.
    private func canStep(_ places: Int, on display: String) -> Bool {
        guard let lane = board.lane(on: display), let focus = lane.focus else { return false }
        return lane.neighbor(of: focus, step: places) != nil
    }

    /// Steps the focus `places` along a display's row and arranges the windows to match,
    /// going by `start` if it's a look just taken, or else looking again. Windows still on
    /// their way from the last step set off from where they've got to. Returns the windows as
    /// they were found, or nil if there's no window there to step to.
    private func step(by places: Int, on display: String, using start: LaneSnapshot?) -> LaneSnapshot? {
        stopSlide()
        let snapshot = start ?? current()
        guard !waitsForADisplay(snapshot) else { return nil }
        if start == nil { board.sync(snapshot, now: now()) }
        guard let next = board.stepFocus(by: places, on: display) else {
            arrange(snapshot)
            return nil
        }
        arrange(snapshot, bringing: next)
        return snapshot
    }

    /// The fingers lifted, which ends the swipe: any coasting after is let go by.
    func swipeLifted() {
        guard flick != nil || swipeIsIdle else { return }
        endScroll()
    }

    private func endSwipe(after wait: Duration) {
        swipeEnd?.cancel()
        swipeEnd = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.endScroll()
        }
    }

    /// Ends a swipe. The row stays where its steps left it; the overview lets go of the rest
    /// of the swipe, and goes a moment later.
    func endScroll() {
        swipeEnd?.cancel()
        swipeEnd = nil
        swipeIsIdle = false
        guard let flick else { return }
        self.flick = nil
        showOverview(on: flick.display, displays: flick.displays, animated: true)
        hideOverview(after: .milliseconds(600))
        // Anything that changed during the swipe is caught up on.
        setNeedsRefresh()
    }

    // MARK: Overview

    /// Shows the picture of a display's row as it is now, picking out the focused window, with
    /// the part on screen moved `shift` along to follow a swipe. A wait to put it away is called off.
    private func showOverview(on displayKey: String, displays: [LaneDisplay], shift: CGFloat = 0, animated: Bool) {
        guard overviewPosition != .off, let overview, var lane = board.lane(on: displayKey),
            let display = displays.first(where: { $0.key == displayKey })
        else { return }
        overviewHide?.cancel()
        overviewHide = nil
        let area = board.rowArea(of: display)
        if shift != 0 {
            lane.scroll(by: shift)
            lane.fit(viewWidth: area.width, followsFocus: false)
        }
        let picture = LaneOverview(
            lane: lane, area: area.size, current: lane.focus, fitting: LaneOverview.bounds(in: display.area), gap: board.gap,
            spans: board.spans(of: lane, on: display))
        let sources = lane.ids.compactMap { id in
            windows.owner(of: id).map { LaneOverview.Window(id: id, pid: $0, number: windows.number(of: id)) }
        }
        overview.show(
            picture, at: LaneOverview.frame(of: picture.size, in: display.area, at: overviewPosition), windows: sources, animated: animated)
    }

    /// Puts the overview away after `wait`, or at once.
    private func hideOverview(after wait: Duration = .zero) {
        overviewHide?.cancel()
        overviewHide = nil
        guard let overview else { return }
        guard wait > .zero else {
            overview.hide()
            return
        }
        overviewHide = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.overviewHide = nil
            overview.hide()
        }
    }

    // MARK: Sliding

    /// Moves windows to their new places over a moment rather than at once. Sizes change first,
    /// then every window's position is stepped along its way, easing out.
    private func slide(_ moves: [LaneMove]) {
        for move in moves {
            guard let slide = move.slide else {
                apply(move)
                continue
            }
            if move.resizes {
                _ = windows.apply(LaneMove(id: move.id, frame: CGRect(origin: slide.from, size: move.frame.size), resizes: true))
            }
            sliding.append(move)
        }
        let duration = slideDuration
        let start = ContinuousClock.now
        slideTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                let progress = min(1, (ContinuousClock.now - start) / duration)
                guard progress < 1 else { break }
                let eased = 1 - pow(1 - progress, 3)
                for move in sliding {
                    guard let slide = move.slide else { continue }
                    let origin = CGPoint(
                        x: (slide.from.x + (slide.to.x - slide.from.x) * eased).rounded(),
                        y: (slide.from.y + (slide.to.y - slide.from.y) * eased).rounded())
                    windows.slide(move.id, to: origin)
                }
                // Moving a window waits on its app, which sets the pace; this only yields in between.
                try? await Task.sleep(for: .milliseconds(4))
            }
            guard !Task.isCancelled else { return }
            self?.finishSlide()
        }
    }

    /// Puts sliding windows where they were headed at once: the slide is over, or something
    /// else is about to move them.
    /// Stops the windows sliding where they've got to, for a new slide to take them on from there.
    private func stopSlide() {
        slideTask?.cancel()
        slideTask = nil
        sliding = []
    }

    private func finishSlide() {
        guard slideTask != nil else { return }
        slideTask?.cancel()
        slideTask = nil
        let moves = sliding
        sliding = []
        for move in moves {
            apply(LaneMove(id: move.id, frame: move.frame, resizes: false))
        }
        save()
    }
}
