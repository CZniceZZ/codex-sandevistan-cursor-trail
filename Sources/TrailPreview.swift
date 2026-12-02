import AppKit
import SwiftUI

struct TrailPreview: View {
    let mode: TrailMode
    let lifetime: TimeInterval
    let enabled: Bool
    let shape: TrailCursorShape
    let scale: CGFloat
    let spacing: TrailSpacing
    let distanceDensity: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var replayNumber = 0

    init(mode: TrailMode, lifetime: TimeInterval, enabled: Bool, shape: TrailCursorShape = .arrow, scale: CGFloat = 1,
         spacing: TrailSpacing = .adaptive, distanceDensity: Double = 1) {
        self.mode = mode
        self.lifetime = lifetime
        self.enabled = enabled
        self.shape = shape
        self.scale = scale
        self.spacing = spacing
        self.distanceDensity = distanceDensity
    }

    var body: some View {
        ZStack(alignment: .top) {
            PreviewArtwork(mode: mode, lifetime: lifetime, enabled: enabled, shape: shape, scale: scale,
                           spacing: spacing, distanceDensity: distanceDensity,
                           replayNumber: replayNumber, reduceMotion: reduceMotion)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            HStack {
                Text("效果预览")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))
                Spacer()
                Button { replayNumber += 1 } label: {
                    Label("重播", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(enabled ? 0.80 : 0.34))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(.white.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel("重播拖尾预览")
            }
            .padding(.horizontal, 15)
            .padding(.top, 11)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

private struct PreviewArtwork: NSViewRepresentable {
    let mode: TrailMode
    let lifetime: TimeInterval
    let enabled: Bool
    let shape: TrailCursorShape
    let scale: CGFloat
    let spacing: TrailSpacing
    let distanceDensity: Double
    let replayNumber: Int
    let reduceMotion: Bool

    func makeNSView(context: Context) -> PreviewCanvas { PreviewCanvas() }
    func updateNSView(_ view: PreviewCanvas, context: Context) {
        view.configure(self)
    }
}

private final class PreviewCanvas: NSView {
    private static let gradient = CGGradient(
        colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colorComponents: [0.082, 0.113, 0.125, 1, 0.068, 0.075, 0.105, 1], locations: [0, 1], count: 2
    )!
    private var options: PreviewArtwork?
    private var timer: Timer?
    private var playStart: TimeInterval = 0
    private var progress = 1.0
    private var gridBounds = CGRect.null
    private var grid: CGPath = CGMutablePath()

    override var isOpaque: Bool { true }

    deinit { timer?.invalidate() }

    func configure(_ new: PreviewArtwork) {
        let old = options
        options = new
        let requested = old.map { $0.replayNumber != new.replayNumber } ?? false
        let changed = old.map {
            $0.mode != new.mode || $0.lifetime != new.lifetime || $0.spacing != new.spacing
                || $0.shape != new.shape
        } ?? false
        if new.enabled && (requested || (changed && !new.reduceMotion)) && isVisibleForPlayback {
            play()
        } else if !new.enabled || (changed && new.reduceMotion) {
            finish()
        }
        needsDisplay = true
    }

    private var isVisibleForPlayback: Bool {
        guard let window else { return false }
        return !isHiddenOrHasHiddenAncestor && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    private func play() {
        timer?.invalidate()
        playStart = ProcessInfo.processInfo.systemUptime
        progress = 0
        let ticker = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    private func advance() {
        let elapsed = ProcessInfo.processInfo.systemUptime - playStart
        guard isVisibleForPlayback, elapsed < 0.75 else { finish(); return }
        progress = elapsed / 0.75
        needsDisplay = true
    }

    private func finish() {
        timer?.invalidate()
        timer = nil
        progress = 1
        needsDisplay = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window !== newWindow { finish() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidHide() {
        super.viewDidHide()
        finish()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let options, let context = NSGraphicsContext.current?.cgContext else { return }
        context.drawLinearGradient(Self.gradient, start: CGPoint(x: bounds.minX, y: bounds.maxY),
                                   end: CGPoint(x: bounds.maxX, y: bounds.minY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        if bounds != gridBounds {
            let dots = CGMutablePath()
            for x in stride(from: 8.0, to: bounds.width, by: 14) {
                for y in stride(from: 8.0, to: bounds.height, by: 14) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            grid = dots
            gridBounds = bounds
        }
        context.setFillColor(gray: 1, alpha: 0.12)
        context.addPath(grid)
        context.fillPath()

        let duration = options.lifetime * 0.82
        let time = duration * progress
        let span = bounds.width * min(0.81, 0.68 * options.lifetime / 0.36)
        let amplitude = min(19, bounds.height * 0.12)
        func location(_ t: TimeInterval) -> CGPoint {
            let phase = CGFloat(t / duration)
            let u = phase * (0.42 + 0.58 * phase)
            return CGPoint(x: bounds.midX - span * 0.5 + u * span - 5,
                           y: bounds.height * 0.44 + amplitude * sin(1.8 * .pi * u - 0.55))
        }

        let head = location(time)
        if options.enabled {
            let engine = TrailEngine()
            engine.mode = options.mode
            engine.spacing = options.spacing
            engine.distanceDensity = options.distanceDensity
            engine.lifetime = options.lifetime
            engine.scale = options.scale
            // Fixed samples make the still and the replay identical at a given time.
            for tick in 0...Int(time * 120) {
                let t = Double(tick) / 120
                engine.sample(location(t), at: t, shape: options.shape)
            }
            engine.sample(head, at: time, shape: options.shape)
            engine.frame(at: time).draw(in: context)
        }

        if options.shape == .codex {
            CodexCursorGlyph.drawPreviewTip(in: context, at: head, opacity: options.enabled ? 1 : 0.6)
            return
        }
        let cursor = NSCursor.arrow
        let size = cursor.image.size
        let origin = CGPoint(x: head.x - cursor.hotSpot.x, y: head.y + cursor.hotSpot.y - size.height)
        cursor.image.draw(in: CGRect(origin: origin, size: size), from: .zero,
                          operation: .sourceOver, fraction: options.enabled ? 1 : 0.6)
    }
}
