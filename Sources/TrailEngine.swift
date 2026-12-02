import CoreGraphics
import Foundation

enum TrailMode: String, CaseIterable {
    case classic, sequence
}

enum TrailSpacing: String {
    case adaptive, distance

    static let referenceStep: CGFloat = 16
    static let densityRange = 0.5...2.0

    static func clampedDensity(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, densityRange.lowerBound), densityRange.upperBound)
    }
}

enum TrailMotion {
    case observed
    case virtualCursor
    case reconnected(from: CGPoint)
}

private struct CursorSample {
    let point: CGPoint
    let time: TimeInterval
    let shape: TrailCursorShape
}

private struct CursorStamp {
    let sample: CursorSample
    let birthTint: Int
}

private struct CursorGhost {
    let sample: CursorSample
    let opacity: CGFloat
    let tint: Int
    let rect: CGRect
}

struct TrailFrame {
    let bounds: CGRect
    fileprivate let ghosts: [CursorGhost]

    func projected(by transform: CGAffineTransform) -> TrailFrame {
        TrailFrame(bounds: bounds.applying(transform).integral, ghosts: ghosts.map {
            CursorGhost(sample: $0.sample, opacity: $0.opacity, tint: $0.tint, rect: $0.rect.applying(transform))
        })
    }

    func draw(in context: CGContext) {
        let clip = context.boundingBoxOfClipPath
        guard !bounds.isNull, bounds.intersects(clip) else { return }

        context.saveGState()
        context.setBlendMode(.normal)
        context.interpolationQuality = .medium
        for ghost in ghosts.reversed() {
            let rect = ghost.rect
            guard rect.intersects(clip) else { continue }
            context.setAlpha(ghost.opacity)
            context.draw(CursorArtwork.sprite(for: ghost.sample.shape, tint: ghost.tint), in: rect)
        }
        context.restoreGState()
    }
}

final class TrailEngine {
    // Give green and blue most of the cycle, with a brief violet accent.
    // Returning through blue keeps the transition smooth during a long stroke.
    private static let sequencePhases: [CGFloat] = [
        0, 0.06, 0.14, 0.22, 0.37, 0.49, 0.60, 0.68,
        0.82, 0.92, 0.79, 0.62, 0.47, 0.31, 0.16
    ]

    var mode: TrailMode = .classic {
        didSet { if mode != oldValue { reset() } }
    }

    var spacing: TrailSpacing = .adaptive {
        didSet { if spacing != oldValue { reset() } }
    }

    var distanceDensity = 1.0 {
        didSet {
            distanceDensity = TrailSpacing.clampedDensity(distanceDensity)
            if spacing == .distance && distanceDensity != oldValue { reset() }
        }
    }

    var lifetime: TimeInterval = 0.36 {
        didSet {
            lifetime = lifetime.isFinite ? min(max(lifetime, 0.12), 1.2) : 0.36
        }
    }

    var scale: CGFloat = 1 {
        didSet { scale = scale.isFinite ? min(max(scale, 0.5), 2) : 1 }
    }

    private var previous: CursorSample?
    private var lastMovement: TimeInterval?
    private var lastStampTime: TimeInterval = 0
    private var distanceSinceStamp: CGFloat = 0
    private var sequenceStep = 0
    private var stamps: [CursorStamp] = []

    private var spatialStep: CGFloat {
        TrailSpacing.referenceStep / (spacing == .distance ? CGFloat(distanceDensity) : 1)
    }

    // Keep roughly the same length of path at each linear density.
    private var stampCapacity: Int {
        spacing == .distance ? Int((96 * distanceDensity).rounded()) : 32
    }

    init() {
        stamps.reserveCapacity(24)
    }

    func reset() {
        previous = nil
        lastMovement = nil
        lastStampTime = 0
        distanceSinceStamp = 0
        sequenceStep = 0
        stamps.removeAll(keepingCapacity: true)
    }

    private func deposit(_ sample: CursorSample) {
        let phase = Self.sequencePhases[sequenceStep]
        if stamps.count == stampCapacity { stamps.removeFirst() }
        stamps.append(CursorStamp(sample: sample, birthTint: CursorArtwork.tint(at: phase)))
        if mode == .sequence { sequenceStep = (sequenceStep + 1) % Self.sequencePhases.count }
        lastStampTime = sample.time
        distanceSinceStamp = 0
    }

    func sample(_ position: CGPoint, at time: TimeInterval, shape: TrailCursorShape = .arrow,
                motion: TrailMotion = .observed) {
        guard time.isFinite, position.x.isFinite, position.y.isFinite else {
            reset()
            return
        }
        let current = CursorSample(point: position, time: time, shape: shape)
        if case let .reconnected(origin) = motion {
            fillJump(from: origin, to: current)
            return
        }
        guard let start = previous else {
            previous = current
            return
        }

        let elapsed = time - start.time
        let length = hypot(position.x - start.point.x, position.y - start.point.y)
        let discontinuity = length > max(190, min(510, 12_000 * elapsed))
            || (elapsed > 0.18 && length > 45)
        if elapsed < 0 || discontinuity {
            if elapsed >= 0, case .virtualCursor = motion {
                fillJump(from: start.point, to: current)
            } else {
                // Suppress cursor warps and gaps in system mouse samples.
                reset()
                previous = current
            }
            return
        }
        collect(from: start, to: current, step: spatialStep)
    }

    private func fillJump(from origin: CGPoint, to end: CursorSample) {
        reset()
        let dx = end.point.x - origin.x
        let dy = end.point.y - origin.y
        let length = hypot(dx, dy)
        guard length.isFinite, length > 0.015 else {
            previous = end
            return
        }

        // A virtual cursor supplies no in-between timestamps. Backdate a short
        // stroke so the completed path appears together on the next frame.
        let duration = min(lifetime * 0.82, max(lifetime * 0.45, TimeInterval(length) / 4_800))
        let startTime = end.time - duration
        let step = spacing == .distance ? max(spatialStep, length / CGFloat(stampCapacity - 1)) : spatialStep
        var start = CursorSample(point: origin, time: startTime, shape: end.shape)
        for index in 1...16 {
            let timeFraction = CGFloat(index) / 16
            // The adaptive clock stamps a virtual move that slows at its landing.
            let fraction = spacing == .distance ? timeFraction : timeFraction * (2 - timeFraction)
            let position = CGPoint(x: origin.x + dx * fraction, y: origin.y + dy * fraction)
            let sampleTime = startTime + duration * Double(timeFraction)
            let current = index == 16 ? end : CursorSample(point: position, time: sampleTime, shape: end.shape)
            collect(from: start, to: current, step: step)
            start = current
        }
    }

    private func collect(from start: CursorSample, to current: CursorSample, step: CGFloat) {
        let time = current.time
        let elapsed = time - start.time
        let dx = current.point.x - start.point.x
        let dy = current.point.y - start.point.y
        let length = hypot(dx, dy)
        previous = current
        if let oldest = stamps.first, time - oldest.sample.time >= lifetime {
            stamps.removeAll { time - $0.sample.time >= lifetime }
        }
        guard length > (spacing == .distance ? 0 : 0.015) else { return }

        let startsStroke = lastMovement.map {
            mode == .sequence ? time - $0 >= 0.12 : start.time - $0 > 0.16
        } ?? true
        if startsStroke && mode == .sequence {
            stamps.removeAll(keepingCapacity: true)
            sequenceStep = 0
        }
        lastMovement = time
        // The exact crossing between two different cursor regions is unknown.
        // Start the new shape at its measured location instead of interpolating
        // the old arrow through a text field.
        if start.shape != current.shape {
            deposit(current)
            return
        }
        if startsStroke {
            // After a polling gap, the first echo of a new stroke is still fresh.
            let birth = mode == .sequence ? max(start.time, time - 1 / 30) : start.time
            deposit(CursorSample(point: start.point, time: birth, shape: current.shape))
        }

        // Carry unused path length across samples, including across corners.
        // The adaptive mode also waits for a minimum interval between echoes.
        let interval = lifetime / 11.5
        var fraction: CGFloat = 0
        while fraction < 1 {
            let spatial = fraction + max(0, step - distanceSinceStamp) / length
            let next: CGFloat
            if spacing == .adaptive {
                let due = lastStampTime + interval - start.time
                if elapsed == 0 && due > 0 { break }
                let temporal = elapsed > 0 ? CGFloat(due / elapsed) : fraction
                next = max(spatial, temporal)
            } else {
                next = spatial
            }
            guard next <= 1 else { break }

            let point = CGPoint(x: start.point.x + next * dx, y: start.point.y + next * dy)
            let birth = max(lastStampTime, start.time + TimeInterval(next) * elapsed)
            deposit(CursorSample(point: point, time: birth, shape: current.shape))
            fraction = next
        }
        distanceSinceStamp += (1 - fraction) * length
    }

    func frame(at time: TimeInterval) -> TrailFrame {
        guard let pointer = previous?.point, !stamps.isEmpty, time.isFinite else {
            return TrailFrame(bounds: .null, ghosts: [])
        }
        var ghosts: [CursorGhost] = []
        var bounds = CGRect.null
        ghosts.reserveCapacity(stamps.count)
        for stamp in stamps.reversed() {
            let sample = stamp.sample
            let progress = CGFloat((time - sample.time) / lifetime)
            guard progress >= 0, progress < 1 else { continue }
            let distance = hypot(sample.point.x - pointer.x, sample.point.y - pointer.y)
            let near = smoothstep((distance - 5.5) / 11)
            let end = 1 - smoothstep((progress - 0.73) / 0.27)
            let opacity = (0.94 - 0.18 * progress) * near * end
            guard opacity > 0.012 else { continue }

            // Tiny back-and-forth movements should leave distinct marks instead
            // of repeatedly painting over a single patch of desktop.
            let overlaps = ghosts.contains {
                let x = $0.sample.point.x - sample.point.x
                let y = $0.sample.point.y - sample.point.y
                return x * x + y * y < 49
            }
            if overlaps { continue }
            let tint = mode == .sequence ? stamp.birthTint : CursorArtwork.tint(at: progress)
            // Sprite coordinates are relative to the hotspot. Scale those local
            // coordinates first and then translate to the actual mouse position.
            let rect = CursorArtwork.canvas(for: sample.shape)
                .applying(CGAffineTransform(scaleX: scale, y: scale))
                .offsetBy(dx: sample.point.x, dy: sample.point.y)
            let ghost = CursorGhost(sample: sample, opacity: opacity, tint: tint, rect: rect)
            ghosts.append(ghost)
            bounds = bounds.union(ghost.rect.integral)
        }
        return TrailFrame(bounds: bounds, ghosts: ghosts)
    }

    private func smoothstep(_ value: CGFloat) -> CGFloat {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

private enum CursorArtwork {
    // AppKit screen points with the hotspot at (0, 0). The transparent
    // margin contains the glow and permits exact invalidation by callers.
    static func canvas(for shape: TrailCursorShape) -> CGRect {
        switch shape {
        case .arrow: return CGRect(x: -7, y: -27, width: 28, height: 34)
        case .iBeam: return CGRect(x: -11, y: -16, width: 22, height: 32)
        case .verticalIBeam: return CGRect(x: -16, y: -11, width: 32, height: 22)
        case .codex: return CodexCursorGlyph.canvas
        }
    }

    private static let steps = 64
    static func tint(at progress: CGFloat) -> Int {
        Int((progress * CGFloat(steps - 1)).rounded())
    }

    private static let arrows = palette(for: .arrow)
    private static let iBeams = palette(for: .iBeam)
    private static let verticalIBeams = palette(for: .verticalIBeam)
    private static let codexCursors = palette(for: .codex)

    static func sprite(for shape: TrailCursorShape, tint: Int) -> CGImage {
        switch shape {
        case .arrow: return arrows[tint]
        case .iBeam: return iBeams[tint]
        case .verticalIBeam: return verticalIBeams[tint]
        case .codex: return codexCursors[tint]
        }
    }

    private static func palette(for shape: TrailCursorShape) -> [CGImage] {
        (0..<steps).map { makeSprite(color(at: CGFloat($0) / CGFloat(steps - 1)), shape: shape) }
    }

    private struct RGB {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat

        init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) {
            self.r = r
            self.g = g
            self.b = b
        }

        func mix(_ other: RGB, _ t: CGFloat) -> RGB {
            RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
        }

        func cg(_ alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
        }
    }

    private static let ramp: [(CGFloat, RGB)] = [
        (0.00, RGB(0.28, 1.00, 0.34)),
        (0.19, RGB(0.06, 1.00, 0.48)),
        (0.37, RGB(0.00, 0.90, 0.89)),
        (0.51, RGB(0.04, 0.65, 1.00)),
        (0.65, RGB(0.22, 0.40, 1.00)),
        (0.81, RGB(0.57, 0.28, 1.00)),
        (1.00, RGB(0.84, 0.40, 1.00))
    ]

    private static func color(at position: CGFloat) -> RGB {
        for index in 1..<ramp.count {
            let (end, second) = ramp[index]
            if position <= end {
                let (start, first) = ramp[index - 1]
                return first.mix(second, (position - start) / (end - start))
            }
        }
        return ramp[ramp.count - 1].1
    }

    private static let arrow: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0.55, y: -0.50))
        path.addLine(to: CGPoint(x: 13.65, y: -12.30))
        path.addLine(to: CGPoint(x: 8.00, y: -12.60))
        path.addLine(to: CGPoint(x: 10.95, y: -18.85))
        path.addLine(to: CGPoint(x: 7.70, y: -20.25))
        path.addLine(to: CGPoint(x: 4.80, y: -13.90))
        path.addLine(to: CGPoint(x: 0.55, y: -18.30))
        path.closeSubpath()
        return path
    }()

    // The text cursor has a central hotspot and flared terminals at both ends.
    // The cursor used for vertical text has the same profile, rotated 90°.
    private static let iBeam: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -3.2, y: 8.5))
        path.addQuadCurve(to: CGPoint(x: 0, y: 7.2), control: CGPoint(x: -1.4, y: 8.7))
        path.addQuadCurve(to: CGPoint(x: 3.2, y: 8.5), control: CGPoint(x: 1.4, y: 8.7))
        path.addLine(to: CGPoint(x: 3.2, y: 6.9))
        path.addQuadCurve(to: CGPoint(x: 1.05, y: 5.2), control: CGPoint(x: 1.05, y: 7.0))
        path.addLine(to: CGPoint(x: 1.05, y: -5.2))
        path.addQuadCurve(to: CGPoint(x: 3.2, y: -6.9), control: CGPoint(x: 1.05, y: -7.0))
        path.addLine(to: CGPoint(x: 3.2, y: -8.5))
        path.addQuadCurve(to: CGPoint(x: 0, y: -7.2), control: CGPoint(x: 1.4, y: -8.7))
        path.addQuadCurve(to: CGPoint(x: -3.2, y: -8.5), control: CGPoint(x: -1.4, y: -8.7))
        path.addLine(to: CGPoint(x: -3.2, y: -6.9))
        path.addQuadCurve(to: CGPoint(x: -1.05, y: -5.2), control: CGPoint(x: -1.05, y: -7.0))
        path.addLine(to: CGPoint(x: -1.05, y: 5.2))
        path.addQuadCurve(to: CGPoint(x: -3.2, y: 6.9), control: CGPoint(x: -1.05, y: 7.0))
        path.closeSubpath()
        return path
    }()

    private static func makeSprite(_ tint: RGB, shape: TrailCursorShape) -> CGImage {
        // 200% on a Retina screen is four physical pixels per artwork point.
        let scale = 4
        let canvas = canvas(for: shape)
        let width = Int(canvas.width) * scale
        let height = Int(canvas.height) * scale
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.translateBy(x: -canvas.minX, y: -canvas.minY)
        if shape == .codex {
            drawCodexGhost(in: context, tint: tint)
            return context.makeImage()!
        }
        if shape == .verticalIBeam { context.rotate(by: .pi / 2) }
        // Match the visible body and hotspot of NSCursor's 100% Retina artwork.
        // The source images' nominal sizes also include transparent padding.
        if shape == .arrow {
            context.translateBy(x: -1.05, y: 1.5)
            context.scaleBy(x: 0.76, y: 0.85)
        } else {
            context.translateBy(x: -0.5, y: 0)
            context.scaleBy(x: 1.12, y: 1.07)
        }
        context.setLineJoin(.round)
        context.setLineCap(.round)
        let outline = shape == .arrow ? arrow : iBeam

        context.saveGState()
        context.setShadow(offset: .zero, blur: 3.4, color: tint.cg(0.85))
        context.setFillColor(tint.cg())
        context.addPath(outline)
        context.fillPath()
        context.restoreGState()

        let white = RGB(1, 1, 1)
        let ink = RGB(0.015, 0.045, 0.09)
        let colors = [tint.mix(white, 0.23).cg(), tint.cg(), tint.mix(ink, 0.13).cg()]
        let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray,
                                  locations: [0, 0.50, 1])!
        context.saveGState()
        context.addPath(outline)
        context.clip()
        let top = shape == .arrow ? CGPoint(x: 1, y: -2) : CGPoint(x: -2, y: 8)
        let bottom = shape == .arrow ? CGPoint(x: 9, y: -18) : CGPoint(x: 2, y: -8)
        context.drawLinearGradient(gradient, start: top, end: bottom,
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()

        context.setStrokeColor(tint.mix(ink, 0.67).cg(0.93))
        context.setLineWidth(shape == .arrow ? 1.05 : 0.72)
        context.addPath(outline)
        context.strokePath()
        if shape == .arrow {
            context.setStrokeColor(tint.mix(white, 0.66).cg(0.85))
            context.setLineWidth(0.52)
            context.move(to: CGPoint(x: 1.55, y: -2.45))
            context.addLine(to: CGPoint(x: 11.45, y: -11.35))
            context.strokePath()
        }
        return context.makeImage()!
    }

    private static func drawCodexGhost(in context: CGContext, tint: RGB) {
        let outline = CodexCursorGlyph.outline
        context.setLineJoin(.round)
        context.setLineWidth(1.45)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 4, color: tint.cg(0.80))
        context.setStrokeColor(tint.cg(0.82))
        context.addPath(outline)
        context.strokePath()
        context.restoreGState()

        context.setFillColor(tint.cg(0.24))
        context.addPath(outline)
        context.fillPath()
        context.setStrokeColor(tint.mix(RGB(0.012, 0.025, 0.06), 0.68).cg(0.68))
        context.setLineWidth(2.6)
        context.addPath(outline)
        context.strokePath()
        context.setStrokeColor(tint.mix(RGB(1, 1, 1), 0.18).cg(0.98))
        context.setLineWidth(1.45)
        context.addPath(outline)
        context.strokePath()
    }
}
