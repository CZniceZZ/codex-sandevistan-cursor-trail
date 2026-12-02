import AppKit
import Combine

enum TrailLength: String, CaseIterable {
    case short, standard, long

    var title: String {
        switch self {
        case .short: return "短"
        case .standard: return "标准"
        case .long: return "长"
        }
    }

    var seconds: TimeInterval {
        switch self {
        case .short: return 0.24
        case .standard: return 0.36
        case .long: return 0.54
        }
    }
}

struct TrailProfile: Equatable {
    var enabled: Bool
    var mode: TrailMode
    var spacing: TrailSpacing
    var distanceDensity: Double
    var length: TrailLength
    var scale: Double

    fileprivate init(style: [String: Any], enabled: Bool) {
        self.enabled = enabled
        mode = (style["mode"] as? String).flatMap(TrailMode.init(rawValue:)) ?? .sequence
        spacing = (style["spacing"] as? String).flatMap(TrailSpacing.init(rawValue:)) ?? .adaptive
        distanceDensity = TrailSpacing.clampedDensity(style["distanceDensity"] as? Double ?? 1)
        length = (style["length"] as? String).flatMap(TrailLength.init(rawValue:)) ?? .standard
        let storedScale = style["scale"] as? Double ?? 1
        scale = storedScale.isFinite ? min(2, max(0.5, storedScale)) : 1
    }

    fileprivate var storedStyle: [String: Any] {
        ["mode": mode.rawValue, "spacing": spacing.rawValue, "distanceDensity": distanceDensity,
         "length": length.rawValue, "scale": scale]
    }

    @MainActor
    fileprivate func apply(to overlay: OverlayController) {
        overlay.setMode(mode)
        overlay.setSpacing(spacing)
        overlay.setDistanceDensity(distanceDensity)
        overlay.setLifetime(length.seconds)
        overlay.setScale(CGFloat(scale))
        overlay.setEnabled(enabled)
    }
}

@MainActor
final class TrailSettings: ObservableObject {
    private enum Keys {
        static let systemStyle = "trailSystemStyle"
        static let codexStyle = "trailCodexStyle"
        static let systemEnabled = "trailSystemCursor"
        static let codexEnabled = "trailCodexCursor"
        static let textShape = "followsTextCursor"
    }

    private let overlay: OverlayController
    private let codexOverlay: OverlayController
    private let defaults: UserDefaults

    @Published var system: TrailProfile {
        didSet { update(system, from: oldValue, overlay: overlay, styleKey: Keys.systemStyle, enabledKey: Keys.systemEnabled) }
    }
    @Published var codex: TrailProfile {
        didSet { update(codex, from: oldValue, overlay: codexOverlay, styleKey: Keys.codexStyle, enabledKey: Keys.codexEnabled) }
    }
    @Published var followsTextCursor: Bool {
        didSet {
            guard followsTextCursor != oldValue else { return }
            defaults.set(followsTextCursor, forKey: Keys.textShape)
            overlay.setFollowsTextCursor(followsTextCursor)
        }
    }

    init(overlay: OverlayController, codexOverlay: OverlayController? = nil, defaults: UserDefaults = .standard) {
        self.overlay = overlay
        let codexCursor = CodexCursorSource()
        self.codexOverlay = codexOverlay ?? OverlayController(
            pointerLocation: codexCursor.location,
            windowLevel: NSWindow.Level(rawValue: CodexCursorSource.cursorLevel - 1),
            idleFramesPerSecond: 24,
            fixedShape: .codex,
            projection: { codexCursor.projection },
            codexContinuity: { codexCursor.continuity },
            sourceIsSuspended: { codexCursor.isChangingSpace },
            sourceSpaceDidChange: codexCursor.spaceDidChange
        )
        self.defaults = defaults
        let legacyStyle: [String: Any] = [
            "mode": defaults.string(forKey: "trailMode") ?? TrailMode.sequence.rawValue,
            "spacing": defaults.string(forKey: "trailSpacing") ?? TrailSpacing.adaptive.rawValue,
            "distanceDensity": defaults.object(forKey: "trailDistanceDensity") as? Double ?? 1,
            "length": defaults.string(forKey: "trailLength") ?? TrailLength.standard.rawValue,
            "scale": defaults.object(forKey: "trailScale") as? Double ?? 1
        ]
        let systemStyle = defaults.dictionary(forKey: Keys.systemStyle)
        let codexStyle = defaults.dictionary(forKey: Keys.codexStyle)
        system = TrailProfile(style: systemStyle ?? legacyStyle,
                              enabled: defaults.object(forKey: Keys.systemEnabled) as? Bool ?? true)
        codex = TrailProfile(style: codexStyle ?? legacyStyle,
                             enabled: defaults.object(forKey: Keys.codexEnabled) as? Bool ?? true)
        followsTextCursor = defaults.object(forKey: Keys.textShape) as? Bool ?? true

        // Seed each profile from the previous shared style before either can be edited.
        if systemStyle == nil { defaults.set(system.storedStyle, forKey: Keys.systemStyle) }
        if codexStyle == nil { defaults.set(codex.storedStyle, forKey: Keys.codexStyle) }
    }

    func start() {
        overlay.setFollowsTextCursor(followsTextCursor)
        system.apply(to: overlay)
        codex.apply(to: codexOverlay)
    }

    private func update(_ profile: TrailProfile, from previous: TrailProfile, overlay: OverlayController,
                        styleKey: String, enabledKey: String) {
        guard profile != previous else { return }
        if profile.enabled != previous.enabled {
            defaults.set(profile.enabled, forKey: enabledKey)
        }
        if profile.mode != previous.mode || profile.spacing != previous.spacing
            || profile.distanceDensity != previous.distanceDensity || profile.length != previous.length
            || profile.scale != previous.scale {
            defaults.set(profile.storedStyle, forKey: styleKey)
        }
        profile.apply(to: overlay)
    }

    func shutdown() {
        overlay.shutdown()
        codexOverlay.shutdown()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = TrailSettings(overlay: OverlayController())
    private var controls: ControlsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installApplicationMenu()
        settings.start()
        showControls(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The click-through trail panels can be visible even when the controls are closed.
        showControls(nil)
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "sandevistan" && url.host == "codex-cursor"
            && url.query == nil && url.fragment == nil {
            switch url.path {
            case "/on": settings.codex.enabled = true
            case "/off": settings.codex.enabled = false
            default: break
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { settings.shutdown() }

    @objc private func showControls(_ sender: Any?) {
        if controls == nil { controls = ControlsWindowController(settings: settings) }
        if let window = controls?.window, window.isMiniaturized { window.deminiaturize(nil) }
        controls?.showWindow(nil)
        controls?.window?.makeKeyAndOrderFront(nil)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func installApplicationMenu() {
        let bar = NSMenu()
        let applicationMenu = NSMenu()
        let applicationItem = NSMenuItem()
        applicationItem.submenu = applicationMenu
        bar.addItem(applicationItem)
        let show = applicationMenu.addItem(withTitle: "显示控制窗口", action: #selector(showControls(_:)), keyEquivalent: ",")
        show.target = self
        applicationMenu.addItem(.separator())
        let hide = applicationMenu.addItem(withTitle: "隐藏斯安威斯坦", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hide.target = NSApp
        let quit = applicationMenu.addItem(withTitle: "退出斯安威斯坦", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp

        let windows = NSMenu(title: "窗口")
        let windowItem = NSMenuItem(title: windows.title, action: nil, keyEquivalent: "")
        windowItem.submenu = windows
        bar.addItem(windowItem)
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = bar
        NSApp.windowsMenu = windows
    }
}

@main
@MainActor
private enum SandevistanApp {
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
