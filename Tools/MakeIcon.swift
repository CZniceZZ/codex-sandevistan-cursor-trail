// swift MakeIcon.swift /path/to/AppIcon.iconset /path/to/AppIcon.icns
import CoreGraphics
import Foundation
import ImageIO

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ opacity: CGFloat = 1) -> CGColor {
    let components: [CGFloat] = [
        CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255, opacity
    ]
    return CGColor(colorSpace: rgb, components: components)!
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
}

func squircle(_ rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    for step in 0..<512 {
        let angle = Double(step) * 2 * .pi / 512
        let x = cos(angle), y = sin(angle)
        let point = CGPoint(x: rect.midX + rect.width * 0.5 * copysign(pow(abs(x), 0.45), x),
                            y: rect.midY + rect.height * 0.5 * copysign(pow(abs(y), 0.45), y))
        if step == 0 {
            path.move(to: point)
        } else {
            path.addLine(to: point)
        }
    }
    path.closeSubpath()
    return path
}

func cursorPath() -> CGPath {
    let vertices = [
        CGPoint(x: 0, y: 0), CGPoint(x: 359, y: 300),
        CGPoint(x: 210, y: 310), CGPoint(x: 282, y: 474),
        CGPoint(x: 187, y: 517), CGPoint(x: 112, y: 351), CGPoint(x: 9, y: 457)
    ]
    let path = CGMutablePath()
    for index in vertices.indices {
        let vertex = vertices[index]
        let before = vertices[(index + vertices.count - 1) % vertices.count]
        let after = vertices[(index + 1) % vertices.count]
        func point(toward other: CGPoint) -> CGPoint {
            let dx = other.x - vertex.x, dy = other.y - vertex.y
            let cutback: CGFloat = index == 0 ? 11 : 6
            let ratio = cutback / hypot(dx, dy)
            return CGPoint(x: vertex.x + ratio * dx, y: vertex.y + ratio * dy)
        }
        if index == 0 {
            path.move(to: point(toward: before))
        } else {
            path.addLine(to: point(toward: before))
        }
        path.addQuadCurve(to: point(toward: after), control: vertex)
    }
    path.closeSubpath()
    return path
}

func linearFill(_ path: CGPath, _ colors: [CGColor], from start: CGPoint,
                to end: CGPoint, in context: CGContext) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient(colors), start: start, end: end,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

func illumination(_ center: CGPoint, radius: CGFloat, tint: UInt32, opacity: CGFloat,
                  in context: CGContext) {
    context.drawRadialGradient(gradient([color(tint, opacity), color(tint, 0)]),
                               startCenter: center, startRadius: 0, endCenter: center,
                               endRadius: radius, options: [])
}

func drawCursor(at origin: CGPoint, scale: CGFloat, tones: [UInt32], outline: UInt32,
                in context: CGContext, compact: Bool) {
    let shape = cursorPath()
    context.saveGState()
    context.translateBy(x: origin.x, y: origin.y)
    context.scaleBy(x: scale, y: scale)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -7), blur: 17,
                      color: color(0x030a15, 0.50))
    context.setLineJoin(.round)
    context.setLineWidth(compact ? 20 : 12)
    context.setStrokeColor(color(0x081522, 0.78))
    context.setFillColor(color(tones.last!))
    context.addPath(shape)
    context.drawPath(using: .fillStroke)
    context.restoreGState()
    linearFill(shape, tones.map { color($0) }, from: CGPoint(x: 15, y: 5),
               to: CGPoint(x: 275, y: 508), in: context)
    context.saveGState()
    context.addPath(shape)
    context.clip()
    context.addPath(shape)
    context.setLineWidth(compact ? 6 : 8)
    context.setStrokeColor(color(outline, compact ? 0.55 : 0.72))
    context.strokePath()
    context.restoreGState()
    context.restoreGState()
}

func bitmap(size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func illustration(compact: Bool) -> CGImage {
    let context = bitmap(size: 1024)
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)
    let tile = squircle(CGRect(x: 86, y: 83, width: 852, height: 852))
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -8), blur: 16,
                      color: color(0x080e19, 0.28))
    context.setFillColor(color(0x101821))
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()
    linearFill(tile, [color(0x26343a), color(0x192329), color(0x171928)],
               from: CGPoint(x: 240, y: 83), to: CGPoint(x: 769, y: 929), in: context)
    context.saveGState()
    context.addPath(tile)
    context.clip()
    illumination(CGPoint(x: 294, y: 328), radius: 400, tint: 0x2aa170, opacity: 0.17,
                 in: context)
    illumination(CGPoint(x: 741, y: 645), radius: 375, tint: 0x7742c7, opacity: 0.21,
                 in: context)
    context.addPath(tile)
    context.setLineWidth(7)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(gradient([color(0xb9dbdc, 0.37), color(0xc6a9f9, 0.05)]),
                               start: CGPoint(x: 350, y: 73), end: CGPoint(x: 660, y: 915),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()

    drawCursor(at: CGPoint(x: 575, y: 371), scale: 0.70,
               tones: [0xcd86ff, 0xa85afa, 0x863bdc], outline: 0xe7b3ff,
               in: context, compact: compact)
    if compact {
        drawCursor(at: CGPoint(x: 432, y: 299), scale: 0.83,
                   tones: [0x64d9ff, 0x3994ff, 0x4361ec], outline: 0xa3e0ff,
                   in: context, compact: true)
    } else {
        drawCursor(at: CGPoint(x: 468, y: 326), scale: 0.80,
                   tones: [0x66bcff, 0x4088ff, 0x475ee7], outline: 0xa3ceff,
                   in: context, compact: false)
        drawCursor(at: CGPoint(x: 361, y: 281), scale: 0.90,
                   tones: [0x78ffde, 0x23e7c4, 0x0fb3cd], outline: 0xc0fff2,
                   in: context, compact: false)
    }
    drawCursor(at: CGPoint(x: 224, y: 211), scale: 1.01,
               tones: [0xbbffaa, 0x66ff9b, 0x39df8e], outline: 0xeaffcf,
               in: context, compact: compact)
    return context.makeImage()!
}

enum IconError: Error { case png, conversion }

func writePNG(_ image: CGImage, size: Int, url: URL) throws {
    let context = bitmap(size: size)
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let scaled = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString,
                                                            1, nil) else { throw IconError.png }
    CGImageDestinationAddImage(destination, scaled, nil)
    guard CGImageDestinationFinalize(destination) else { throw IconError.png }
}

guard CommandLine.arguments.count == 3 else {
    FileHandle.standardError.write(Data("Usage: swift MakeIcon.swift <iconset path> <icns path>\n".utf8))
    exit(2)
}
let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let full = illustration(compact: false), small = illustration(compact: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let file = iconset.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try writePNG(points <= 32 ? small : full, size: points * scale, url: file)
    }
}
let converter = Process()
converter.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
converter.arguments = ["-c", "icns", "-o", CommandLine.arguments[2], iconset.path]
try converter.run()
converter.waitUntilExit()
guard converter.terminationStatus == 0 else { throw IconError.conversion }
