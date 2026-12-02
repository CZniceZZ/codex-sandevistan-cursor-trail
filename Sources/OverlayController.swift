import AppKit
import QuartzCore

private final class TrailPanel: NSPanel {
    let canvas = TrailCanvas(frame: .zero)

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // The menu bar and Dock are also valid parts of the pointer's path.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class TrailCanvas: NSView {
    var picture: TrailFrame?
    var screenOrigin = CGPoint.zero

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        context.saveGState()
        context.translateBy(x: -screenOrigin.x, y: -screenOrigin.y)
        picture?.draw(in: context)
        context.restoreGState()
    }
}

@MainActor
private final class ScreenOverlay {
    let screen: NSScreen
    private let level: NSWindow.Level
    private var panel: TrailPanel?
    private var lastInk = CGRect.null

    init(screen: NSScreen, level: NSWindow.Level) {
        self.screen = screen
        self.level = level
    }

    private func makePanel(for area: CGRect) -> TrailPanel {
        let window = TrailPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.canHide = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.level = level
        window.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications,
                                     .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.canvas.autoresizingMask = [.width, .height]
        window.contentView = window.canvas
        return window
    }

    func show(_ picture: TrailFrame, clippedTo clippingArea: CGRect?) {
        let visibleArea = clippingArea.map { screen.frame.intersection($0) } ?? screen.frame
        let ink = picture.bounds.intersection(visibleArea)
        guard !ink.isEmpty else {
            hide()
            return
        }

        // Keep a margin around the drawing so a moving trail rarely needs a window resize.
        let area: CGRect
        if let panel, panel.isVisible, panel.frame.contains(ink), visibleArea.contains(panel.frame) {
            area = panel.frame
        } else {
            area = ink.insetBy(dx: -96, dy: -96).integral.intersection(visibleArea)
        }
        let window = panel ?? makePanel(for: area)
        panel = window
        let canvas = window.canvas
        canvas.picture = picture
        canvas.screenOrigin = area.origin

        if !window.isVisible || window.frame != area {
            window.setFrame(area, display: false)
            canvas.needsDisplay = true
        } else {
            let changed = ink.union(lastInk).offsetBy(dx: -area.minX, dy: -area.minY)
            canvas.setNeedsDisplay(changed)
        }
        lastInk = ink
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        panel.canvas.picture = nil
        lastInk = .null
        // A fast diagonal sweep can briefly require a large backing store.
        if panel.frame.width * panel.frame.height > 180_000 {
            close()
        }
    }

    func close() {
        panel?.canvas.picture = nil
        panel?.close()
        panel = nil
        lastInk = .null
    }
}

@MainActor
final class OverlayController: NSObject {
    private enum Cadence: Equatable {
        case stopped, idle, tracking(ObjectIdentifier)
    }

    private let engine = TrailEngine()
    private let pointerLocation: () -> CGPoint?
    private let windowLevel: NSWindow.Level
    private let idleFramesPerSecond: Int
    private let fixedShape: TrailCursorShape?
    private let projection: () -> TrailProjection?
    private let codexContinuity: (() -> CodexTrailContinuity)?
    private let sourceIsSuspended: () -> Bool
    private let sourceSpaceDidChange: () -> Void
    private lazy var cursorSource = SystemCursorShapeSource()
    private var followsTextCursor = true
    private var currentShape: TrailCursorShape = .arrow
    private var enabled = false
    private var sleepingReasons = Set<Notification.Name>()
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var screens: [ScreenOverlay] = []
    private var cadence = Cadence.stopped
    private var cancelClock: (() -> Void)?
    private var pointerActivity: NSObjectProtocol?
    private var previousPoint: CGPoint?
    private var lastMotion: TimeInterval?

    init(pointerLocation: @escaping () -> CGPoint? = { NSEvent.mouseLocation },
         windowLevel: NSWindow.Level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1),
         idleFramesPerSecond: Int = 30,
         fixedShape: TrailCursorShape? = nil,
         projection: @escaping () -> TrailProjection? = { nil },
         codexContinuity: (() -> CodexTrailContinuity)? = nil,
         sourceIsSuspended: @escaping () -> Bool = { false },
         sourceSpaceDidChange: @escaping () -> Void = {}) {
        self.pointerLocation = pointerLocation
        self.windowLevel = windowLevel
        self.idleFramesPerSecond = idleFramesPerSecond
        self.fixedShape = fixedShape
        self.projection = projection
        self.codexContinuity = codexContinuity
        self.sourceIsSuspended = sourceIsSuspended
        self.sourceSpaceDidChange = sourceSpaceDidChange
        super.init()
    }

    func setEnabled(_ enabled: Bool) {
        guard self.enabled != enabled else { return }
        self.enabled = enabled
        if enabled {
            observeDisplays()
        } else {
            for (center, token) in observations { center.removeObserver(token) }
            observations.removeAll()
            sleepingReasons.removeAll()
        }
        rebuild()
    }

    func setLifetime(_ seconds: TimeInterval) {
        guard seconds.isFinite, seconds > 0 else { return }
        engine.lifetime = seconds
    }

    func setScale(_ scale: CGFloat) {
        engine.scale = scale
    }

    func setMode(_ mode: TrailMode) {
        guard engine.mode != mode else { return }
        engine.mode = mode
        if enabled { rebuild() }
    }

    func setSpacing(_ spacing: TrailSpacing) {
        guard engine.spacing != spacing else { return }
        engine.spacing = spacing
        if enabled { rebuild() }
    }

    func setDistanceDensity(_ density: Double) {
        engine.distanceDensity = density
    }

    func setFollowsTextCursor(_ follows: Bool) {
        guard followsTextCursor != follows else { return }
        followsTextCursor = follows
        if enabled { rebuild() }
    }

    private func shapeAtPointer() -> TrailCursorShape {
        if let fixedShape { return fixedShape }
        return followsTextCursor ? cursorSource.current() : .arrow
    }

    func shutdown() {
        setEnabled(false)
    }

    private func observeDisplays() {
        let workspace = NSWorkspace.shared.notificationCenter
        let notices = [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                       NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                       NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                       NSWorkspace.activeSpaceDidChangeNotification]
        for name in notices { observe(name, in: workspace) }
        observe(NSApplication.didChangeScreenParametersNotification, in: .default)
    }

    private func observe(_ name: Notification.Name, in center: NotificationCenter) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayStateChanged(name) }
        }
        observations.append((center, token))
    }

    private func displayStateChanged(_ name: Notification.Name) {
        guard enabled else { return }
        switch name {
        case NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
             NSWorkspace.sessionDidResignActiveNotification:
            sleepingReasons.insert(name)
        case NSWorkspace.didWakeNotification:
            sleepingReasons.remove(NSWorkspace.willSleepNotification)
        case NSWorkspace.screensDidWakeNotification:
            sleepingReasons.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification:
            sleepingReasons.remove(NSWorkspace.sessionDidResignActiveNotification)
        case NSWorkspace.activeSpaceDidChangeNotification:
            sourceSpaceDidChange()
        default: break
        }
        rebuild()
    }

    private func rebuild() {
        stopClock()
        if let activity = pointerActivity {
            ProcessInfo.processInfo.endActivity(activity)
            pointerActivity = nil
        }
        screens.forEach { $0.close() }
        screens.removeAll()
        engine.reset()
        previousPoint = nil
        lastMotion = nil
        guard enabled, sleepingReasons.isEmpty else { return }
        screens = NSScreen.screens.map { ScreenOverlay(screen: $0, level: windowLevel) }
        guard !screens.isEmpty else { return }
        // An idle overlay has no visible window to wake it from App Nap on the
        // next move. Keep the position poll responsive while the desktop is awake.
        pointerActivity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "跟随鼠标移动显示残影"
        )
        if let point = pointerLocation() {
            previousPoint = point
            currentShape = shapeAtPointer()
            engine.sample(point, at: CACurrentMediaTime(), shape: currentShape)
        }
        startIdleClock()
    }

    private func stopClock() {
        cancelClock?()
        cancelClock = nil
        cadence = .stopped
    }

    private func startIdleClock() {
        guard cadence != .idle else { return }
        stopClock()
        cadence = .idle
        installTimer(fps: idleFramesPerSecond, tolerance: 0.006)
    }

    private func startTracking(on screen: NSScreen) {
        let requested = Cadence.tracking(ObjectIdentifier(screen))
        guard cadence != requested else { return }
        stopClock()
        cadence = requested
        let reportedFPS = screen.maximumFramesPerSecond
        let maximum = reportedFPS > 0 ? min(reportedFPS, 120) : 60
        if #available(macOS 14, *) {
            let link = screen.displayLink(target: self, selector: #selector(displayLinkDidRefresh(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: Float(min(60, maximum)),
                                                           maximum: Float(maximum), preferred: Float(maximum))
            link.add(to: .main, forMode: .common)
            cancelClock = { link.invalidate() }
        } else {
            installTimer(fps: maximum, tolerance: 0.001)
        }
    }

    private func installTimer(fps: Int, tolerance: TimeInterval) {
        let timer = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayTick() }
        }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        cancelClock = { timer.invalidate() }
    }

    @available(macOS 14, *)
    @objc private func displayLinkDidRefresh(_ link: CADisplayLink) {
        displayTick()
    }

    private func clearMotion() {
        screens.forEach { $0.hide() }
        engine.reset()
        previousPoint = nil
        lastMotion = nil
        startIdleClock()
    }

    private func displayTick() {
        let point = pointerLocation()
        if sourceIsSuspended() {
            if previousPoint != nil || lastMotion != nil { clearMotion() }
            return
        }
        let currentProjection = projection()
        let now = CACurrentMediaTime()
        if let point {
            let continuity = codexContinuity?() ?? .continued
            let previous = continuity == .newPath ? nil : previousPoint
            if previous == nil { clearMotion() }
            previousPoint = point
            var motion: TrailMotion = codexContinuity == nil ? .observed : .virtualCursor
            if point != previous {
                currentShape = shapeAtPointer()
                let screenPoint = currentProjection.map { point.applying($0.transform) } ?? point
                if let previous, let screen = screens.first(where: { $0.screen.frame.contains(screenPoint) }) ?? screens.first {
                    if continuity == .resumed { motion = .reconnected(from: previous) }
                    lastMotion = now
                    startTracking(on: screen.screen)
                }
            }
            engine.sample(point, at: now, shape: currentShape, motion: motion)
        } else if codexContinuity == nil {
            previousPoint = nil
        }
        guard let lastMotion else { return }
        if now - lastMotion >= engine.lifetime {
            screens.forEach { $0.hide() }
            self.lastMotion = nil
            engine.reset()
            if let point { engine.sample(point, at: now, shape: currentShape) }
            startIdleClock()
            return
        }
        let picture = engine.frame(at: now)
        let displayed = currentProjection.map { picture.projected(by: $0.transform) } ?? picture
        screens.forEach { $0.show(displayed, clippedTo: currentProjection?.frame) }
    }
}
