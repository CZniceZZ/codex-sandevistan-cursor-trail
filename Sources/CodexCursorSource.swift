import AppKit

struct TrailProjection {
    let frame: CGRect
    let transform: CGAffineTransform
}

enum CodexTrailContinuity {
    case newPath
    case continued
    case resumed
}

@MainActor
final class CodexCursorSource {
    private struct Window {
        let id: CGWindowID
        let owner: pid_t
        let layer: Int
        let frame: CGRect
        let orderedOnScreen: Bool
        let alpha: Double
        let title: String?

        init?(_ info: [String: Any]) {
            guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let owner = info[kCGWindowOwnerPID as String] as? pid_t,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !frame.isEmpty, frame.midX.isFinite, frame.midY.isFinite
            else { return nil }
            self.id = id
            self.owner = owner
            self.layer = layer
            self.frame = frame
            orderedOnScreen = info[kCGWindowIsOnscreen as String] as? Bool == true
            alpha = info[kCGWindowAlpha as String] as? Double ?? 0
            title = (info[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }

        var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    private enum Route: Hashable {
        case desktop(CGWindowID)
        case preview(cursor: CGWindowID, target: CGWindowID, host: CGWindowID)
    }

    private struct Sample {
        let route: Route
        let location: CGPoint
        let projection: TrailProjection?
    }

    static let cursorLevel = NSWindow.Level.popUpMenu.rawValue + 1
    private static let serviceBundleID = "com.openai.sky.CUAService"
    private static let hostBundleID = "com.openai.codex"
    private static let maximumVisibilityGap: TimeInterval = 0.75
    private var cursorOwners: Set<pid_t> = []
    private var hostOwners: Set<pid_t> = []
    private var observedIDs: [CGWindowID] = []
    private var screens: [CGRect] = []
    private var primaryTop: CGFloat = 0
    private var previousFrames: [CGWindowID: CGRect] = [:]
    private var previousSnapshotTime: TimeInterval?
    private var resumeAfter: TimeInterval = 0
    private var nextDiscovery: TimeInterval = 0
    private var lastPositions: [Route: CGPoint] = [:]
    private var lastSelection: (route: Route, time: TimeInterval)?
    private var missedSelection = false
    private(set) var projection: TrailProjection?
    private(set) var isChangingSpace = false
    private(set) var continuity: CodexTrailContinuity = .newPath

    func location() -> CGPoint? {
        let now = ProcessInfo.processInfo.systemUptime
        let windows = now >= nextDiscovery ? discover(at: now) : Self.describe(observedIDs)
        return update(with: windows, at: now)
    }

    func spaceDidChange() {
        suspendDuringSpaceChange(at: ProcessInfo.processInfo.systemUptime)
        nextDiscovery = 0
    }

    private func suspendDuringSpaceChange(at time: TimeInterval) {
        resumeAfter = max(resumeAfter, time + 0.16)
        isChangingSpace = true
        lastSelection = nil
        lastPositions.removeAll(keepingCapacity: true)
        projection = nil
        continuity = .newPath
    }

    private func update(with windows: [Window], at now: TimeInterval) -> CGPoint? {
        // Window Server translates the windows in a Space during the swipe.
        // Detect that shared offset before the workspace-change notification,
        // including swipes that are released without changing Space.
        if let previousSnapshotTime, now - previousSnapshotTime < 0.25, spaceIsSliding(windows) {
            suspendDuringSpaceChange(at: now)
        }
        previousSnapshotTime = now
        previousFrames.removeAll(keepingCapacity: true)
        for window in windows { previousFrames[window.id] = window.frame }
        isChangingSpace = now < resumeAfter
        guard !isChangingSpace else { return nil }

        if let lastSelection, now - lastSelection.time > Self.maximumVisibilityGap {
            self.lastSelection = nil
        }
        let samples = samples(in: windows)
        let moving = samples.first { sample in
            guard let before = lastPositions[sample.route] else { return false }
            return hypot(sample.location.x - before.x, sample.location.y - before.y) > 0.25
        }
        let selected = moving ?? samples.first(where: { $0.route == lastSelection?.route }) ?? samples.first
        lastPositions.removeAll(keepingCapacity: true)
        for sample in samples { lastPositions[sample.route] = sample.location }

        guard let selected else {
            missedSelection = true
            return nil
        }
        // Retain a briefly hidden cursor's path only within its own coordinate system.
        if selected.route == lastSelection?.route {
            continuity = missedSelection ? .resumed : .continued
        } else {
            continuity = .newPath
        }
        lastSelection = (selected.route, now)
        missedSelection = false
        projection = selected.projection
        return selected.location
    }

    private func discover(at time: TimeInterval) -> [Window] {
        nextDiscovery = time + 0.14
        cursorOwners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: Self.serviceBundleID)
            .map(\.processIdentifier))
        guard !cursorOwners.isEmpty else {
            observedIDs.removeAll()
            return []
        }
        hostOwners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: Self.hostBundleID)
            .map(\.processIdentifier))
        primaryTop = CGDisplayBounds(CGMainDisplayID()).maxY
        screens = NSScreen.screens.map { flip($0.frame) }
        let list = CGWindowListCopyWindowInfo([], kCGNullWindowID) as? [[String: Any]] ?? []
        let relevant = list.compactMap(Window.init).filter {
            isCursor($0) || isPreviewPanel($0) || isPreviewTarget($0) || isDesktopAnchor($0)
                || ($0.layer == 0 && $0.orderedOnScreen && !isOutsideDisplays($0))
        }
        observedIDs = relevant.map(\.id)
        return relevant
    }

    private static func describe(_ ids: [CGWindowID]) -> [Window] {
        guard !ids.isEmpty else { return [] }
        // This Core Graphics API expects raw window IDs in a CFArray with no
        // retain/release callbacks. NSNumber objects are a different layout.
        var values = ids.map { UnsafeRawPointer(bitPattern: Int($0)) }
        let array = values.withUnsafeMutableBufferPointer {
            CFArrayCreate(kCFAllocatorDefault, $0.baseAddress, $0.count, nil)
        }
        let list = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []
        return list.compactMap(Window.init)
    }

    private func samples(in windows: [Window]) -> [Sample] {
        let visiblePanels = windows.filter { isPreviewPanel($0) && $0.orderedOnScreen && $0.alpha > 0.05 }
        let previews = visiblePanels.filter { panel in
            panel.title != "Computer Use Controls" && visiblePanels.contains {
                $0.id != panel.id && $0.owner == panel.owner && $0.frame == panel.frame
                    && ($0.title == "Computer Use Controls" || $0.title == nil)
            }
        }
        let preview = previews.first
        let previewID = preview.flatMap { image in
            visiblePanels.filter { $0.owner == image.owner && $0.frame == image.frame }.map(\.id).min()
        }
        let targets = preview == nil ? [] : windows.filter(isPreviewTarget)
        return windows.filter {
            isCursor($0) && ($0.layer == Self.cursorLevel || $0.layer == 0) && $0.alpha > 0.01
        }
            .compactMap { cursor in
                let tip = cursor.center
                if cursor.layer == Self.cursorLevel && cursor.orderedOnScreen
                    && screens.contains(where: { $0.contains(tip) }) {
                    return Sample(route: .desktop(cursor.id), location: flip(tip), projection: nil)
                }
                // A background capture may park the target outside the displays
                // or keep it in a different Space at its original coordinates.
                guard let preview, let previewID, let target = previewTarget(for: cursor, among: targets)
                else { return nil }
                let size = target.frame.size
                let frame = flip(preview.frame)
                let scale = min(frame.width / size.width, frame.height / size.height)
                let content = CGRect(x: frame.midX - size.width * scale / 2,
                                     y: frame.midY - size.height * scale / 2,
                                     width: size.width * scale, height: size.height * scale)
                let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: content.minX, ty: content.minY)
                return Sample(route: .preview(cursor: cursor.id, target: target.id, host: previewID),
                              location: CGPoint(x: tip.x - target.frame.minX, y: target.frame.maxY - tip.y),
                              projection: TrailProjection(frame: content, transform: transform))
            }
    }

    private func isCursor(_ window: Window) -> Bool {
        // The cursor has a 126-point window, which contracts to 124 during a fade.
        cursorOwners.contains(window.owner)
            && (window.title == nil || window.title == "Software Cursor")
            && abs(window.frame.width - 125) < 1.5 && abs(window.frame.height - 125) < 1.5
    }

    private func isPreviewPanel(_ window: Window) -> Bool {
        guard hostOwners.contains(window.owner), window.layer == 0,
              screens.contains(where: { $0.intersects(window.frame) })
        else { return false }
        if let title = window.title { return title == "Computer Use" || title == "Computer Use Controls" }
        // macOS may omit other apps' window titles. Match the observed compact
        // window size here and require its same-position companion in samples().
        return abs(window.frame.width - 360) < 2 && abs(window.frame.height - 280) < 2
    }

    private func isPreviewTarget(_ window: Window) -> Bool {
        window.layer == 0 && window.alpha > 0.05
            && window.owner != getpid() && !cursorOwners.contains(window.owner) && !hostOwners.contains(window.owner)
            && window.frame.width >= 80 && window.frame.height >= 60
            && (!window.orderedOnScreen || isOutsideDisplays(window))
    }

    private func previewTarget(for cursor: Window, among targets: [Window]) -> Window? {
        let matches = targets.filter { $0.frame.contains(cursor.center) }
        if let parked = matches.first(where: isOutsideDisplays) { return parked }
        if case let .preview(current, target, _) = lastSelection?.route, current == cursor.id,
           let retained = matches.first(where: { $0.id == target }) {
            return retained
        }
        // Discovery orders windows front to back. A smaller, older window can
        // overlap the target in another Space without being the capture source.
        return matches.first
    }

    private func isOutsideDisplays(_ window: Window) -> Bool {
        !screens.contains(where: { $0.intersects(window.frame) })
    }

    private func isDesktopAnchor(_ window: Window) -> Bool {
        let background = Int(CGWindowLevelForKey(.desktopWindow))
        // Dock and Window Server also provide display-sized background windows
        // at nearby desktop levels.
        guard (background - 3...background + 1).contains(window.layer)
                || window.layer == Int(CGWindowLevelForKey(.desktopIconWindow)) else { return false }
        return screens.contains {
            abs($0.width - window.frame.width) < 2 && abs($0.height - window.frame.height) < 2
        }
    }

    private func spaceIsSliding(_ windows: [Window]) -> Bool {
        let shifts = windows.compactMap { window -> (window: Window, dx: CGFloat)? in
            guard let previous = previousFrames[window.id], previous.size == window.frame.size,
                  abs(window.frame.minY - previous.minY) < 1.1 else { return nil }
            let dx = window.frame.minX - previous.minX
            return abs(dx) >= 1 ? (window, dx) : nil
        }
        if shifts.contains(where: { isDesktopAnchor($0.window) }) { return true }

        for shift in shifts where isCursor(shift.window) {
            let matching = shifts.filter {
                $0.window.id != shift.window.id && $0.dx * shift.dx > 0
                    && abs($0.dx - shift.dx) <= max(1, min(3, abs(shift.dx) * 0.05))
            }
            if matching.contains(where: { isCursor($0.window) }) { return true }
            // A real drag can move the cursor and its own target window
            // together. Independent app windows moving together mark a slide.
            let otherOwners = Set(matching.filter { $0.window.layer == 0 }.map { $0.window.owner })
            if otherOwners.count >= 2 { return true }
        }
        return false
    }

    private func flip(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryTop - point.y)
    }

    private func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }
}
