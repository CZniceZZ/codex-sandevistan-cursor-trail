import AppKit

enum TrailCursorShape: Hashable {
    case arrow, iBeam, verticalIBeam, codex
}

enum CodexCursorGlyph {
    static let canvas = CGRect(x: -7, y: -22, width: 28, height: 30)

    // The virtual cursor has a rounded outline and a single notch. In these
    // AppKit coordinates (0, 0) is its upper-left tip and Y increases upward.
    static let outline: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0.1, y: -1.2))
        path.addQuadCurve(to: CGPoint(x: 1.7, y: -0.1), control: CGPoint(x: 0.03, y: 0.47))
        path.addLine(to: CGPoint(x: 12.4, y: -5.7))
        path.addQuadCurve(to: CGPoint(x: 12.1, y: -8.1), control: CGPoint(x: 14.5, y: -7.25))
        path.addLine(to: CGPoint(x: 7, y: -9.45))
        path.addQuadCurve(to: CGPoint(x: 6.28, y: -10.18), control: CGPoint(x: 6.46, y: -9.60))
        path.addLine(to: CGPoint(x: 4.55, y: -13.5))
        path.addQuadCurve(to: CGPoint(x: 2.12, y: -13.1), control: CGPoint(x: 3.03, y: -15.91))
        path.closeSubpath()
        return path
    }()

    static func drawPreviewTip(in context: CGContext, at tip: CGPoint, opacity: CGFloat) {
        context.saveGState()
        context.translateBy(x: tip.x, y: tip.y)
        context.setAlpha(opacity)
        context.setFillColor(gray: 0.15, alpha: 0.65)
        context.setStrokeColor(gray: 0.95, alpha: 0.95)
        context.setLineWidth(1.3)
        context.setLineJoin(.round)
        context.addPath(outline)
        context.drawPath(using: .fillStroke)
        context.restoreGState()
    }
}

@MainActor
final class SystemCursorShapeSource {
    // Keep the reference masks with this source. The system cursor itself is a
    // fresh NSCursor on each read, even while pointing at the same character.
    private let references: [(TrailCursorShape, CursorSilhouette)] = [
        (.iBeam, NSCursor.iBeam), (.verticalIBeam, NSCursor.iBeamCursorForVerticalLayout)
    ].compactMap { shape, cursor in
        CursorSilhouette(cursor.image).map { (shape, $0) }
    }

    func current() -> TrailCursorShape {
        if let cursor = NSCursor.currentSystem {
            return classify(cursor)
        }
        // On a system that cannot return another app's cursor, the local
        // cursor stack is authoritative only over our own frontmost window.
        if let window = NSApp?.keyWindow, window.isKeyWindow,
           NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber {
            return classify(NSCursor.current)
        }
        return .arrow
    }

    private func classify(_ cursor: NSCursor) -> TrailCursorShape {
        let size = cursor.image.size
        guard size.width > 0, size.height > 0 else { return .arrow }
        // Both text cursors have a central insertion point. This rejects the
        // common arrow and pointing hand before requesting any bitmap data.
        let x = cursor.hotSpot.x / size.width, y = cursor.hotSpot.y / size.height
        guard (0.29...0.71).contains(x), (0.29...0.71).contains(y),
              let mask = CursorSilhouette(cursor.image) else { return .arrow }
        for (shape, reference) in references where mask.matches(reference) { return shape }
        return .arrow
    }
}

// The mask uses alpha alone so choosing a different pointer color does not
// affect classification. Fit the entire image to the same physical aspect.
private struct CursorSilhouette {
    let rows: [UInt32]

    init?(_ image: NSImage) {
        let side = 24
        var imageRect = CGRect(origin: .zero, size: image.size)
        guard imageRect.width > 0, imageRect.height > 0,
              let source = image.cgImage(forProposedRect: &imageRect, context: nil, hints: nil),
              let bitmap = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                     space: nil, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.alphaOnly.rawValue)),
              let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let extent = CGFloat(side)
        let scale = min(extent / image.size.width, extent / image.size.height)
        let width = image.size.width * scale, height = image.size.height * scale
        bitmap.interpolationQuality = .medium
        bitmap.draw(source, in: CGRect(x: (extent - width) / 2, y: (extent - height) / 2, width: width, height: height))
        var mask = [UInt32](repeating: 0, count: side)
        let stride = bitmap.bytesPerRow
        for y in 0..<side {
            for x in 0..<side where bytes[y * stride + x] >= 80 {
                mask[y] |= 1 << x
            }
        }
        rows = mask
    }

    func matches(_ other: CursorSilhouette) -> Bool {
        var commonPixels = 0, totalPixels = 0
        for index in rows.indices {
            commonPixels += (rows[index] & other.rows[index]).nonzeroBitCount
            totalPixels += (rows[index] | other.rows[index]).nonzeroBitCount
        }
        return totalPixels > 0 && commonPixels * 100 >= totalPixels * 72
    }
}
