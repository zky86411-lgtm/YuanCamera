import AppKit
import CoreGraphics
import CoreText
import Foundation

let size = 1024
let width = size
let height = size
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

guard let context = CGContext(
    data: nil,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: width * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Failed to create CGContext")
}

let rect = CGRect(x: 0, y: 0, width: width, height: height)
let center = CGPoint(x: 512, y: 512)

// 1. Deep obsidian background with subtle warm ambient light
let bgColors = [
    CGColor(red: 0.14, green: 0.125, blue: 0.115, alpha: 1.0),
    CGColor(red: 0.055, green: 0.055, blue: 0.062, alpha: 1.0),
    CGColor(red: 0.025, green: 0.025, blue: 0.030, alpha: 1.0)
] as CFArray
let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
context.drawRadialGradient(
    bgGradient,
    startCenter: CGPoint(x: 420, y: 610),
    startRadius: 30,
    endCenter: center,
    endRadius: 740,
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// Subtle warm amber rim glow (echoing quiet warm photography)
let amberGlowColors = [
    CGColor(red: 0.92, green: 0.68, blue: 0.42, alpha: 0.28),
    CGColor(red: 0.92, green: 0.68, blue: 0.42, alpha: 0.0)
] as CFArray
let amberGlow = CGGradient(colorsSpace: colorSpace, colors: amberGlowColors, locations: [0.0, 1.0])!
context.drawRadialGradient(
    amberGlow,
    startCenter: CGPoint(x: 680, y: 310),
    startRadius: 10,
    endCenter: CGPoint(x: 680, y: 310),
    endRadius: 430,
    options: []
)

// Subtle cool glass ambient glow at top-left
let coolGlowColors = [
    CGColor(red: 0.72, green: 0.84, blue: 0.96, alpha: 0.20),
    CGColor(red: 0.72, green: 0.84, blue: 0.96, alpha: 0.0)
] as CFArray
let coolGlow = CGGradient(colorsSpace: colorSpace, colors: coolGlowColors, locations: [0.0, 1.0])!
context.drawRadialGradient(
    coolGlow,
    startCenter: CGPoint(x: 290, y: 740),
    startRadius: 10,
    endCenter: CGPoint(x: 290, y: 740),
    endRadius: 380,
    options: []
)

// 2. Outer Liquid Glass lens ring
let outerRadius: CGFloat = 344
let outerRect = CGRect(
    x: center.x - outerRadius,
    y: center.y - outerRadius,
    width: outerRadius * 2,
    height: outerRadius * 2
)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -24), blur: 64, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.72))
context.addEllipse(in: outerRect)
context.setFillColor(CGColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 0.50))
context.fillPath()
context.restoreGState()

// Translucent glass body gradient
context.saveGState()
context.addEllipse(in: outerRect)
context.clip()

let glassColors = [
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.24),
    CGColor(red: 0.82, green: 0.86, blue: 0.92, alpha: 0.09),
    CGColor(red: 0.15, green: 0.15, blue: 0.18, alpha: 0.18),
    CGColor(red: 0.96, green: 0.82, blue: 0.64, alpha: 0.16)
] as CFArray
let glassGrad = CGGradient(colorsSpace: colorSpace, colors: glassColors, locations: [0.0, 0.35, 0.72, 1.0])!
context.drawLinearGradient(
    glassGrad,
    start: CGPoint(x: 220, y: 820),
    end: CGPoint(x: 800, y: 200),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)

// Top curved glass specular highlight
let highlightRect = CGRect(x: center.x - 290, y: center.y + 30, width: 580, height: 340)
let specColors = [
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.28),
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0)
] as CFArray
let specGrad = CGGradient(colorsSpace: colorSpace, colors: specColors, locations: [0.0, 1.0])!
context.saveGState()
context.addEllipse(in: highlightRect)
context.clip()
context.drawLinearGradient(
    specGrad,
    start: CGPoint(x: center.x, y: center.y + 360),
    end: CGPoint(x: center.x, y: center.y + 110),
    options: []
)
context.restoreGState()
context.restoreGState()

// Hairline specular rim light on outer glass ring
let rimGradColors = [
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.72),
    CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.14),
    CGColor(red: 0.98, green: 0.84, blue: 0.64, alpha: 0.45)
] as CFArray
let rimGrad = CGGradient(colorsSpace: colorSpace, colors: rimGradColors, locations: [0.0, 0.5, 1.0])!
context.saveGState()
let rimPath = CGPath(ellipseIn: outerRect.insetBy(dx: 2.5, dy: 2.5), transform: nil)
context.addPath(rimPath)
context.setLineWidth(4.5)
context.setLineCap(.round)
context.replacePathWithStrokedPath()
context.clip()
context.drawLinearGradient(
    rimGrad,
    start: CGPoint(x: 240, y: 800),
    end: CGPoint(x: 780, y: 220),
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
context.restoreGState()

// 3. Inner concentric glass ring (echoes optical lens element)
let innerRadius: CGFloat = 252
let innerRect = CGRect(
    x: center.x - innerRadius,
    y: center.y - innerRadius,
    width: innerRadius * 2,
    height: innerRadius * 2
)
context.saveGState()
context.addEllipse(in: innerRect)
context.setFillColor(CGColor(red: 0.08, green: 0.08, blue: 0.095, alpha: 0.42))
context.fillPath()
context.addEllipse(in: innerRect)
context.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22))
context.setLineWidth(2.5)
context.strokePath()
context.restoreGState()

// Subtle warm optical dot at top-right of inner ring (like camera Leica/Ricoh accent, ultra-minimal)
let dotRect = CGRect(x: center.x + 150, y: center.y + 150, width: 20, height: 20)
context.saveGState()
context.setShadow(offset: .zero, blur: 18, color: CGColor(red: 0.96, green: 0.72, blue: 0.44, alpha: 0.9))
context.setFillColor(CGColor(red: 0.97, green: 0.78, blue: 0.54, alpha: 0.95))
context.fillEllipse(in: dotRect)
context.restoreGState()

// 4. Editorial serif glyph 「源」 in crisp luminous glass-white
let fontNames = ["Songti SC", "STSong", "PingFang SC", "Hiragino Sans GB"]
var selectedFont: CTFont = CTFontCreateWithName("HelveticaNeue" as CFString, 310, nil)
for name in fontNames {
    let candidate = CTFontCreateWithName(name as CFString, 316, nil)
    let resolved = CTFontCopyPostScriptName(candidate) as String
    if resolved.lowercased().contains(name.replacingOccurrences(of: " ", with: "").lowercased().prefix(5)) || name == fontNames.last {
        selectedFont = candidate
        break
    }
}

let attributes: [NSAttributedString.Key: Any] = [
    NSAttributedString.Key(kCTFontAttributeName as String): selectedFont,
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 0.96)
]
let attrString = NSAttributedString(string: "源", attributes: attributes)
let line = CTLineCreateWithAttributedString(attrString)
let glyphBounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)

let textX = center.x - glyphBounds.midX
let textY = center.y - glyphBounds.midY

context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -8),
    blur: 28,
    color: CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.55)
)
context.textPosition = CGPoint(x: textX, y: textY)
CTLineDraw(line, context)
context.restoreGState()

// Export 1024x1024 PNG
guard let cgImage = context.makeImage() else {
    fatalError("Failed to create CGImage")
}
let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fatalError("Failed to encode PNG")
}

let scriptDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let projectRoot = scriptDir.deletingLastPathComponent()
let outURL = projectRoot.appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")

try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outURL)
print("Wrote \(outURL.path) (\(pngData.count) bytes, \(width)x\(height))")
