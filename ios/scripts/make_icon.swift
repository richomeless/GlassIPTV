// يولّد أيقونة الآيفون 1024×1024 بنفس روح أيقونة الأندرويد:
// خلفية داكنة متدرجة، مربع زجاجي، ومثلث تشغيل ملوّن متعدد الأوجه.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                          bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { exit(1) }
let s = CGFloat(size)
func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}
func gradient(_ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
    let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [])
}

// الخلفية: #0B1026 ← #241A4A مع وهج أزرق
gradient([col(0.043, 0.063, 0.149), col(0.141, 0.102, 0.290)],
         CGPoint(x: 0, y: s), CGPoint(x: s, y: 0))
let glow = CGGradient(colorsSpace: cs,
                      colors: [col(0.18, 0.48, 1.0, 0.45), col(0.18, 0.48, 1.0, 0)] as CFArray,
                      locations: nil)!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: s * 0.65, y: s * 0.55), startRadius: 0,
                       endCenter: CGPoint(x: s * 0.65, y: s * 0.55), endRadius: s * 0.45, options: [])

// المربع الزجاجي
let rect = CGRect(x: s * 0.24, y: s * 0.24, width: s * 0.52, height: s * 0.52)
let path = CGPath(roundedRect: rect, cornerWidth: s * 0.09, cornerHeight: s * 0.09, transform: nil)
ctx.saveGState()
ctx.addPath(path)
ctx.clip()
gradient([col(1, 1, 1, 0.22), col(1, 1, 1, 0.06)],
         CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY))
ctx.restoreGState()
ctx.addPath(path)
ctx.setStrokeColor(col(1, 1, 1, 0.45))
ctx.setLineWidth(s * 0.006)
ctx.strokePath()

// مثلث التشغيل الملوّن (نفس أوجه أيقونة الأندرويد تقريبًا، بإحداثيات 108)
func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: s * x / 108, y: s * (108 - y) / 108) }
let facets: [([CGPoint], CGColor)] = [
    ([pt(44, 52), pt(60, 30), pt(56, 55)], col(0.50, 0.84, 1.0)),
    ([pt(60, 30), pt(76, 53), pt(56, 55)], col(0.69, 0.49, 1.0)),
    ([pt(76, 53), pt(72, 61), pt(56, 55)], col(0.49, 1.0, 0.70)),
    ([pt(72, 61), pt(38, 78), pt(56, 55)], col(0.23, 0.42, 1.0)),
    ([pt(38, 78), pt(44, 52), pt(56, 55)], col(0.78, 0.71, 1.0)),
]
for (points, color) in facets {
    ctx.beginPath()
    ctx.move(to: points[0])
    for p in points.dropFirst() { ctx.addLine(to: p) }
    ctx.closePath()
    ctx.setFillColor(color)
    ctx.fillPath()
}

// نجمة صغيرة أعلى اليمين
let cx = s * 74.5 / 108, cy = s * (108 - 41) / 108, r1 = s * 0.045, r2 = s * 0.012
ctx.beginPath()
for i in 0..<8 {
    let ang = CGFloat(i) * .pi / 4
    let r = i % 2 == 0 ? r1 : r2
    let p = CGPoint(x: cx + r * cos(ang), y: cy + r * sin(ang))
    if i == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
}
ctx.closePath()
ctx.setFillColor(col(1, 1, 1, 0.95))
ctx.fillPath()

guard let img = ctx.makeImage(),
      let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: outPath) as CFURL,
                                                 UTType.png.identifier as CFString, 1, nil) else { exit(1) }
CGImageDestinationAddImage(dest, img, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
print("icon written: \(outPath)")
