#!/usr/bin/env swift
// 生成 AppIcon.icns：蓝紫渐变圆角图标 + 白色选区框与光标箭头。
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let px = Int(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let s = size

    // macOS 图标网格：内容区域约 824/1024，圆角半径约 185/1024
    let inset = s * 0.098
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // 渐变底色
    cg.saveGState()
    cg.addPath(path)
    cg.clip()
    let colors = [
        CGColor(red: 0.20, green: 0.52, blue: 1.0, alpha: 1),
        CGColor(red: 0.45, green: 0.28, blue: 0.95, alpha: 1),
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    cg.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    // 顶部高光
    let hl = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.22), CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                        locations: [0, 1])!
    cg.drawRadialGradient(hl, startCenter: CGPoint(x: s * 0.36, y: s * 0.80), startRadius: 0,
                          endCenter: CGPoint(x: s * 0.36, y: s * 0.80), endRadius: s * 0.55, options: [])
    cg.restoreGState()

    // 选区取景框（四角 L 形）
    let frame = rect.insetBy(dx: rect.width * 0.17, dy: rect.height * 0.17)
    let arm = frame.width * 0.26
    let lw = s * 0.048
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
    cg.setLineWidth(lw)
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    let corners: [(CGPoint, CGPoint, CGPoint)] = [
        (CGPoint(x: frame.minX, y: frame.maxY - arm), CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.minX + arm, y: frame.maxY)),
        (CGPoint(x: frame.maxX - arm, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY - arm)),
        (CGPoint(x: frame.minX, y: frame.minY + arm), CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.minX + arm, y: frame.minY)),
        (CGPoint(x: frame.maxX - arm, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY + arm)),
    ]
    for (a, b, c) in corners {
        cg.move(to: a); cg.addLine(to: b); cg.addLine(to: c); cg.strokePath()
    }

    // 中央光标箭头
    let cx = s * 0.50, cy = s * 0.50
    let u = s * 0.001
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: cx - 78 * u, y: cy + 92 * u))
    arrow.addLine(to: CGPoint(x: cx - 78 * u, y: cy - 78 * u))
    arrow.addLine(to: CGPoint(x: cx - 20 * u, y: cy - 22 * u))
    arrow.addLine(to: CGPoint(x: cx + 22 * u, y: cy - 96 * u))
    arrow.addLine(to: CGPoint(x: cx + 52 * u, y: cy - 82 * u))
    arrow.addLine(to: CGPoint(x: cx + 10 * u, y: cy - 6 * u))
    arrow.addLine(to: CGPoint(x: cx + 88 * u, y: cy - 4 * u))
    arrow.closeSubpath()
    cg.addPath(arrow)
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    cg.fillPath()
    // 箭头描边阴影
    cg.addPath(arrow)
    cg.setStrokeColor(CGColor(red: 0.1, green: 0.15, blue: 0.5, alpha: 0.35))
    cg.setLineWidth(s * 0.012)
    cg.setLineJoin(.round)
    cg.strokePath()

    // 取色小圆点（右下）
    let dotR = s * 0.052
    let dot = CGRect(x: frame.maxX - dotR * 2.1, y: frame.minY - dotR * 0.5, width: dotR * 2, height: dotR * 2)
    cg.setFillColor(CGColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1))
    cg.fillEllipse(in: dot)
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    cg.setLineWidth(s * 0.014)
    cg.strokeEllipse(in: dot)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let outputs: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in outputs {
    let rep = drawIcon(size: CGFloat(px))
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: iconset.appendingPathComponent(name))
}
print("iconset written to", iconset.path)