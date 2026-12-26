#!/usr/bin/env swift
import Foundation
import AppKit
import CoreGraphics

// Generates Resources/AppIcon.icns in the 1946 Victor Black & Gold Scuttlebutt Audio V2 style:
//   - macOS squircle chassis with metallic charcoal flake grain
//   - Double-rule Vintage Gold Art Deco frame
//   - Machined black-and-gold rotary knob surrounded by the exact 7-step tapered crescent swell

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootDir = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let resourcesDir = rootDir.appendingPathComponent("Resources", isDirectory: true)
let iconsetDir = rootDir.appendingPathComponent("build/AppIcon.iconset", isDirectory: true)
let icnsURL = resourcesDir.appendingPathComponent("AppIcon.icns")

let previewPath = ProcessInfo.processInfo.environment["ICON_PREVIEW_PATH"]

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

let goldBright = rgba(0.957, 0.878, 0.675) // #F4E0AC
let gold       = rgba(0.890, 0.761, 0.478) // #E3C27A
let goldDeep   = rgba(0.678, 0.545, 0.290) // #AD8B4A
let cream      = rgba(0.961, 0.925, 0.843) // #F5ECD7
let charTop    = rgba(0.155, 0.162, 0.180) // #27292E
let charBot    = rgba(0.068, 0.072, 0.082) // #111215

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

func makeRoundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawMasterIcon(size: Int) -> CGImage {
    let s = CGFloat(size)
    let scale = s / 1024.0
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to allocate CGContext")
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.scaleBy(x: scale, y: scale)

    // 1. macOS HIG Squircle Tile (832x832 centered at 512,512, r=186)
    let tileRect = CGRect(x: 96, y: 96, width: 832, height: 832)
    let tilePath = makeRoundedRectPath(tileRect, radius: 186)

    // Grounded outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 28, color: rgba(0, 0, 0, 0.52))
    ctx.addPath(tilePath)
    ctx.setFillColor(charBot)
    ctx.fillPath()
    ctx.restoreGState()

    // Base metallic charcoal gradient clipped to squircle
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: [charTop, charBot] as CFArray, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 512, y: tileRect.maxY), end: CGPoint(x: 512, y: tileRect.minY), options: [])
    }

    // Subtle overhead radial sheen
    if let sheen = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgba(0.95, 0.88, 0.72, 0.14), rgba(0.95, 0.88, 0.72, 0.0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            sheen,
            startCenter: CGPoint(x: 512, y: 840),
            startRadius: 20,
            endCenter: CGPoint(x: 512, y: 740),
            endRadius: 560,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Deterministic metallic-flake micro-sparkle grain (1946 Victor Black Sparkle)
    var rng: UInt64 = 0x5C07_71E8_8A11_D005
    func nextUnit() -> CGFloat {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((rng >> 33) & 0xFFFF) / CGFloat(0xFFFF)
    }
    for _ in 0..<2400 {
        let gx = tileRect.minX + nextUnit() * tileRect.width
        let gy = tileRect.minY + nextUnit() * tileRect.height
        let gr = 0.8 + nextUnit() * 1.9
        let ga = 0.025 + nextUnit() * 0.085
        let isGoldFlake = nextUnit() > 0.78
        ctx.setFillColor(isGoldFlake ? rgba(0.95, 0.84, 0.56, ga * 1.2) : rgba(1, 1, 1, ga))
        ctx.fillEllipse(in: CGRect(x: gx, y: gy, width: gr, height: gr))
    }

    // Top specular rim inside tile
    ctx.addPath(tilePath)
    ctx.setStrokeColor(rgba(1, 1, 1, 0.14))
    ctx.setLineWidth(5)
    ctx.strokePath()

    ctx.restoreGState()

    // 2. Art Deco Double-Rule Vintage Gold Frame
    let outerFrameRect = CGRect(x: 138, y: 138, width: 748, height: 748)
    let innerFrameRect = CGRect(x: 158, y: 158, width: 708, height: 708)

    ctx.saveGState()
    ctx.addPath(makeRoundedRectPath(outerFrameRect, radius: 148))
    ctx.setStrokeColor(rgba(0.890, 0.761, 0.478, 0.88))
    ctx.setLineWidth(7.5)
    ctx.strokePath()

    ctx.addPath(makeRoundedRectPath(innerFrameRect, radius: 130))
    ctx.setStrokeColor(rgba(0.890, 0.761, 0.478, 0.56))
    ctx.setLineWidth(3.5)
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle Art Deco corner diamond pips
    let cornerOffsets: [(CGFloat, CGFloat)] = [
        (216, 808), (808, 808), (216, 216), (808, 216)
    ]
    ctx.setFillColor(rgba(0.890, 0.761, 0.478, 0.65))
    for (cx, cy) in cornerOffsets {
        let d: CGFloat = 7.5
        let dp = CGMutablePath()
        dp.move(to: CGPoint(x: cx, y: cy + d))
        dp.addLine(to: CGPoint(x: cx + d, y: cy))
        dp.addLine(to: CGPoint(x: cx, y: cy - d))
        dp.addLine(to: CGPoint(x: cx - d, y: cy))
        dp.closeSubpath()
        ctx.addPath(dp)
        ctx.fillPath()
    }

    // 3. Hero Rotary Dial + Exact 7-Step Tapered Crescent Swell
    // Note: CoreGraphics is Y-UP. In clock angles (cw from 12 o'clock):
    //   mathRad = (90 - degCW) * pi / 180
    let knobCenter = CGPoint(x: 512, y: 492)
    let rInner: CGFloat = 216
    let wStart: CGFloat = 20
    let wEnd: CGFloat = 64
    let nSegs = 7
    let gapDeg = 6.4
    let deg1 = -135.0 // bottom-left (thin start)
    let deg2 = 135.0  // bottom-right (thick end)
    let totalDeg = deg2 - deg1
    let segDeg = (totalDeg - gapDeg * Double(nSegs - 1)) / Double(nSegs)
    let power = 1.35

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 10, color: rgba(0, 0, 0, 0.48))

    let swellPath = CGMutablePath()
    for k in 0..<nSegs {
        let a1 = deg1 + Double(k) * (segDeg + gapDeg)
        let a2 = a1 + segDeg
        let t1 = (a1 - deg1) / totalDeg
        let t2 = (a2 - deg1) / totalDeg

        var outerPts: [CGPoint] = []
        var innerPts: [CGPoint] = []
        let steps = 20
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let degCW = a1 + (a2 - a1) * u
            let t = t1 + (t2 - t1) * u
            let rad = (90.0 - degCW) * Double.pi / 180.0
            let w = wStart + (wEnd - wStart) * CGFloat(pow(t, power))
            let rOut = rInner + w
            innerPts.append(CGPoint(
                x: knobCenter.x + rInner * CGFloat(cos(rad)),
                y: knobCenter.y + rInner * CGFloat(sin(rad))
            ))
            outerPts.append(CGPoint(
                x: knobCenter.x + rOut * CGFloat(cos(rad)),
                y: knobCenter.y + rOut * CGFloat(sin(rad))
            ))
        }

        swellPath.move(to: outerPts[0])
        for pt in outerPts.dropFirst() { swellPath.addLine(to: pt) }
        for pt in innerPts.reversed() { swellPath.addLine(to: pt) }
        swellPath.closeSubpath()
    }

    ctx.addPath(swellPath)
    ctx.clip()
    if let goldGrad = CGGradient(colorsSpace: colorSpace, colors: [goldBright, gold, goldDeep] as CFArray, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            goldGrad,
            start: CGPoint(x: knobCenter.x - 260, y: knobCenter.y + 260),
            end: CGPoint(x: knobCenter.x + 260, y: knobCenter.y - 260),
            options: []
        )
    }
    ctx.restoreGState()

    // Machined Black-and-Gold Rotary Cap
    let knobRadius: CGFloat = 186
    let knobRect = CGRect(
        x: knobCenter.x - knobRadius,
        y: knobCenter.y - knobRadius,
        width: knobRadius * 2,
        height: knobRadius * 2
    )

    // Knob shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 24, color: rgba(0, 0, 0, 0.72))
    ctx.setFillColor(rgba(0.08, 0.08, 0.09, 1.0))
    ctx.fillEllipse(in: knobRect)
    ctx.restoreGState()

    // Chamfered gold outer bezel ring
    ctx.saveGState()
    ctx.addEllipse(in: knobRect)
    ctx.clip()
    if let rimGrad = CGGradient(colorsSpace: colorSpace, colors: [goldBright, goldDeep, gold] as CFArray, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            rimGrad,
            start: CGPoint(x: knobCenter.x, y: knobRect.maxY),
            end: CGPoint(x: knobCenter.x, y: knobRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Inner dark brushed metallic cap
    let capRect = knobRect.insetBy(dx: 15, dy: 15)
    ctx.saveGState()
    ctx.addEllipse(in: capRect)
    ctx.clip()
    if let capGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [rgba(0.24, 0.25, 0.27), rgba(0.11, 0.115, 0.125), rgba(0.07, 0.072, 0.08)] as CFArray,
        locations: [0.0, 0.65, 1.0]
    ) {
        ctx.drawRadialGradient(
            capGrad,
            startCenter: CGPoint(x: knobCenter.x - 24, y: knobCenter.y + 42),
            startRadius: 12,
            endCenter: knobCenter,
            endRadius: capRect.width * 0.62,
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Subtle concentric lathe rings
    ctx.setStrokeColor(rgba(1, 1, 1, 0.045))
    ctx.setLineWidth(1.5)
    for r in stride(from: CGFloat(34), to: capRect.width * 0.5, by: 11) {
        ctx.strokeEllipse(in: CGRect(x: knobCenter.x - r, y: knobCenter.y - r, width: r * 2, height: r * 2))
    }
    ctx.restoreGState()

    // Crisp inner gold hairline
    ctx.setStrokeColor(rgba(0.890, 0.761, 0.478, 0.42))
    ctx.setLineWidth(2.0)
    ctx.strokeEllipse(in: capRect.insetBy(dx: 1, dy: 1))

    // Pointer indicator line at ~1:30 o'clock (+42 deg CW from 12)
    let ptrRad = (90.0 - 42.0) * Double.pi / 180.0
    let p0 = CGPoint(x: knobCenter.x + 56 * CGFloat(cos(ptrRad)), y: knobCenter.y + 56 * CGFloat(sin(ptrRad)))
    let p1 = CGPoint(x: knobCenter.x + 152 * CGFloat(cos(ptrRad)), y: knobCenter.y + 152 * CGFloat(sin(ptrRad)))
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setStrokeColor(cream)
    ctx.setLineWidth(16)
    ctx.move(to: p0)
    ctx.addLine(to: p1)
    ctx.strokePath()
    ctx.restoreGState()

    guard let image = ctx.makeImage() else {
        fatalError("Failed to make CGImage")
    }
    return image
}

func encodePNG(_ image: CGImage) -> Data {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return data
}

func savePNG(_ image: CGImage, to url: URL) {
    try! encodePNG(image).write(to: url)
}

func downsample(_ source: CGImage, to px: Int) -> CGImage {
    if source.width == px && source.height == px {
        return source
    }
    guard let ctx = CGContext(
        data: nil,
        width: px,
        height: px,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("Failed to allocate downsample CGContext")
    }
    ctx.interpolationQuality = .high
    ctx.draw(source, in: CGRect(x: 0, y: 0, width: px, height: px))
    return ctx.makeImage()!
}

let fm = FileManager.default
try? fm.removeItem(at: iconsetDir)
try fm.createDirectory(at: resourcesDir, withIntermediateDirectories: true)

let master = drawMasterIcon(size: 1024)

// Standard Apple ICNS PNG chunk types covering 16x16 through 512x512@2x (1024x1024)
let specs: [(String, Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

func appendBigEndianUInt32(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

var body = Data()
var cachedPNGs: [Int: Data] = [:]
for (tag, px) in specs {
    let png = cachedPNGs[px] ?? {
        let d = encodePNG(downsample(master, to: px))
        cachedPNGs[px] = d
        return d
    }()
    body.append(contentsOf: tag.utf8)
    appendBigEndianUInt32(&body, UInt32(png.count + 8))
    body.append(png)
}

var icnsData = Data("icns".utf8)
appendBigEndianUInt32(&icnsData, UInt32(body.count + 8))
icnsData.append(body)
try icnsData.write(to: icnsURL, options: .atomic)

if let previewPath, !previewPath.isEmpty {
    let previewURL = URL(fileURLWithPath: previewPath)
    try? fm.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    savePNG(downsample(master, to: 512), to: previewURL)
}

print("Generated \(icnsURL.path) (\(icnsData.count) bytes)")
