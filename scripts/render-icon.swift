import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)

let appIcon = renderIcon(pixels: 1024, clearBackground: false, deviceScale: 0.46, arrowScale: 0.40, arrowWidth: 26)
let menuIcon = renderIcon(pixels: 128, clearBackground: true, deviceScale: 0.50, arrowScale: 0.42, arrowWidth: 10)
let master = root.appendingPathComponent("packaging/knulli-connector-icon.png")
try writePNG(appIcon, to: master)
try writePNG(menuIcon, to: root.appendingPathComponent("packaging/MenuBarIcon.png"))
try writeIconSet(master: master, to: root.appendingPathComponent("packaging/AppIcon.iconset"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = [
    "-c", "icns",
    root.appendingPathComponent("packaging/AppIcon.iconset").path,
    "-o", root.appendingPathComponent("packaging/AppIcon.icns").path,
]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 {
    fputs("iconutil failed\n", stderr)
    exit(1)
}
print("rendered icons")

func renderIcon(pixels: Int, clearBackground: Bool, deviceScale: CGFloat, arrowScale: CGFloat, arrowWidth: CGFloat) -> CGImage {
    let size = CGFloat(pixels)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let canvas = CGRect(x: 0, y: 0, width: size, height: size)
    context.clear(canvas)
    let margin: CGFloat = clearBackground ? 0 : size * 0.098
    let plate = canvas.insetBy(dx: margin, dy: margin)
    let contentScale = plate.width / size
    if !clearBackground {
        context.addPath(macIconPath(in: plate))
        context.clip()
        let colors = [
            CGColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1),
            CGColor(srgbRed: 0.07, green: 0.08, blue: 0.10, alpha: 1),
        ] as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: size / 2, y: size),
            end: CGPoint(x: size / 2, y: 0),
            options: []
        )
    }

    let orange = CGColor(srgbRed: 0.98, green: 0.55, blue: 0.18, alpha: 1)
    let screen = CGColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1)
    let control = CGColor(srgbRed: 0.42, green: 0.16, blue: 0.05, alpha: 1)
    drawHandheld(
        in: context,
        center: CGPoint(x: size / 2, y: size / 2),
        width: size * deviceScale * contentScale,
        body: orange,
        screen: screen,
        control: control
    )
    drawSyncArrows(
        in: context,
        center: CGPoint(x: size / 2, y: size / 2),
        radius: size * arrowScale * contentScale,
        lineWidth: arrowWidth * contentScale,
        color: orange
    )
    return context.makeImage()!
}

func drawHandheld(
    in context: CGContext,
    center: CGPoint,
    width: CGFloat,
    body: CGColor,
    screen: CGColor,
    control: CGColor
) {
    let height = width * 0.64
    let bodyRect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    let corner = height * 0.22
    context.setFillColor(body)
    context.addPath(CGPath(roundedRect: bodyRect, cornerWidth: corner, cornerHeight: corner, transform: nil))
    context.fillPath()

    let screenWidth = width * 0.74
    let screenHeight = height * 0.46
    let screenRect = CGRect(
        x: center.x - screenWidth / 2,
        y: bodyRect.midY - screenHeight / 2 + height * 0.08,
        width: screenWidth,
        height: screenHeight
    )
    context.setFillColor(screen)
    context.addPath(CGPath(roundedRect: screenRect, cornerWidth: screenHeight * 0.18, cornerHeight: screenHeight * 0.18, transform: nil))
    context.fillPath()

    context.setFillColor(control)
    let pad = width * 0.045
    let controlsY = bodyRect.minY + height * 0.18
    let padX = bodyRect.minX + width * 0.18
    context.fill(CGRect(x: padX - pad * 1.55, y: controlsY - pad * 0.42, width: pad * 3.1, height: pad * 0.84))
    context.fill(CGRect(x: padX - pad * 0.42, y: controlsY - pad * 1.55, width: pad * 0.84, height: pad * 3.1))

    let button = pad * 1.45
    let right = bodyRect.maxX - width * 0.16
    context.fillEllipse(in: CGRect(x: right - button * 2.15, y: controlsY - button * 0.15, width: button, height: button))
    context.fillEllipse(in: CGRect(x: right - button * 0.85, y: controlsY - button * 0.85, width: button, height: button))
}

func macIconPath(in rect: CGRect) -> CGPath {
    let power: CGFloat = 0.4
    let radiusX = rect.width / 2
    let radiusY = rect.height / 2
    let path = CGMutablePath()
    let steps = 240
    for step in 0...steps {
        let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi
        let cosine = cos(angle)
        let sine = sin(angle)
        let x = rect.midX + radiusX * pow(abs(cosine), power) * (cosine < 0 ? -1 : 1)
        let y = rect.midY + radiusY * pow(abs(sine), power) * (sine < 0 ? -1 : 1)
        let point = CGPoint(x: x, y: y)
        if step == 0 {
            path.move(to: point)
        } else {
            path.addLine(to: point)
        }
    }
    path.closeSubpath()
    return path
}

func drawSyncArrows(in context: CGContext, center: CGPoint, radius: CGFloat, lineWidth: CGFloat, color: CGColor) {
    context.setStrokeColor(color)
    context.setFillColor(color)
    context.setLineWidth(lineWidth)
    context.setLineCap(.round)
    let arcs: [(CGFloat, CGFloat)] = [
        (200, 15),
        (20, 195),
    ]
    for (start, end) in arcs {
        context.beginPath()
        context.addArc(
            center: center,
            radius: radius,
            startAngle: start * .pi / 180,
            endAngle: end * .pi / 180,
            clockwise: true
        )
        context.strokePath()
        let tipAngle = end * .pi / 180
        let tangent = tipAngle - .pi / 2
        let tip = CGPoint(
            x: center.x + cos(tipAngle) * (radius + lineWidth * 0.2),
            y: center.y + sin(tipAngle) * (radius + lineWidth * 0.2)
        )
        let length = lineWidth * 2.5
        let spread = lineWidth * 1.15
        let base = CGPoint(x: tip.x - cos(tangent) * length, y: tip.y - sin(tangent) * length)
        let left = CGPoint(x: base.x + cos(tangent + .pi / 2) * spread, y: base.y + sin(tangent + .pi / 2) * spread)
        let right = CGPoint(x: base.x + cos(tangent - .pi / 2) * spread, y: base.y + sin(tangent - .pi / 2) * spread)
        context.beginPath()
        context.move(to: tip)
        context.addLine(to: left)
        context.addLine(to: right)
        context.closePath()
        context.fillPath()
    }
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: url)
}

func writeIconSet(master: URL, to directory: URL) throws {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    let names = [
        (16, "icon_16x16.png"),
        (32, "icon_16x16@2x.png"),
        (32, "icon_32x32.png"),
        (64, "icon_32x32@2x.png"),
        (128, "icon_128x128.png"),
        (256, "icon_128x128@2x.png"),
        (256, "icon_256x256.png"),
        (512, "icon_256x256@2x.png"),
        (512, "icon_512x512.png"),
        (1024, "icon_512x512@2x.png"),
    ]
    for (pixels, name) in names {
        let destination = directory.appendingPathComponent(name)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        task.arguments = ["-z", "\(pixels)", "\(pixels)", master.path, "--out", destination.path]
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus != 0 {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
