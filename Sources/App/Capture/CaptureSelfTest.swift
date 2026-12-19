import AppKit

/// 截图渲染自检：用合成图片验证选区合成与全部标注（矩形 / 椭圆 / 箭头 / 直线 / 画笔 / 荧光笔 / 文字 / 马赛克 / 模糊）
enum CaptureSelfTest {
    static func run(outputPath: String = "/tmp/snipright_selftest.png") -> Bool {
        let viewSize = CGSize(width: 800, height: 500)
        let pixelW = 1600, pixelH = 1000
        guard let ctx = CGContext(data: nil, width: pixelW, height: pixelH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        // 背景：深色底 + 彩色网格 + 圆形，便于观察马赛克 / 模糊效果
        ctx.setFillColor(NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.2, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
        let palette: [NSColor] = [
            .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal,
            .systemBlue, .systemIndigo, .systemPurple, .systemPink, .white,
        ]
        for row in 0..<10 {
            for col in 0..<16 {
                let color = palette[(row * 3 + col) % palette.count]
                ctx.setFillColor(color.withAlphaComponent(0.85).cgColor)
                ctx.fill(CGRect(x: 40 + col * 96, y: 40 + row * 92, width: 80, height: 76))
            }
        }
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.7).cgColor)
        ctx.setLineWidth(4)
        for i in 0..<8 {
            ctx.strokeEllipse(in: CGRect(x: 120 + i * 180, y: 300 + (i % 3) * 70, width: 120, height: 120))
        }
        let sampleText = "SnipRight 截图 标注 示例 文字 1234567890"
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (sampleText as NSString).draw(at: CGPoint(x: 120, y: 900), withAttributes: [
            .font: NSFont.systemFont(ofSize: 56, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        NSGraphicsContext.restoreGraphicsState()
        guard let snapshot = ctx.makeImage() else { return false }

        // 下面的坐标均为视图坐标系（y 向上，800 × 500）
        let annotations: [CaptureAnnotation] = [
            CaptureAnnotation(kind: .rect, start: CGPoint(x: 30, y: 390), end: CGPoint(x: 250, y: 470),
                              color: .systemRed, lineWidth: 4),
            CaptureAnnotation(kind: .ellipse, start: CGPoint(x: 300, y: 390), end: CGPoint(x: 480, y: 470),
                              color: .systemYellow, lineWidth: 4),
            CaptureAnnotation(kind: .arrow, start: CGPoint(x: 60, y: 80), end: CGPoint(x: 240, y: 180),
                              color: .systemPink, lineWidth: 4),
            CaptureAnnotation(kind: .line, start: CGPoint(x: 520, y: 390), end: CGPoint(x: 760, y: 470),
                              color: .systemCyan, lineWidth: 4),
            CaptureAnnotation(kind: .pen, start: CGPoint(x: 280, y: 60), end: CGPoint(x: 460, y: 200),
                              points: [CGPoint(x: 280, y: 60), CGPoint(x: 320, y: 160), CGPoint(x: 380, y: 80),
                                       CGPoint(x: 430, y: 190), CGPoint(x: 460, y: 200)],
                              color: .systemGreen, lineWidth: 4),
            CaptureAnnotation(kind: .highlighter, start: CGPoint(x: 500, y: 60), end: CGPoint(x: 760, y: 150),
                              points: [CGPoint(x: 500, y: 150), CGPoint(x: 760, y: 60)],
                              color: .systemYellow, lineWidth: 6),
            CaptureAnnotation(kind: .text, start: CGPoint(x: 300, y: 260), end: CGPoint(x: 300, y: 260),
                              color: .systemRed, lineWidth: 2, text: "SnipRight 文字标注", fontSize: 22),
            CaptureAnnotation(kind: .mosaic, start: CGPoint(x: 60, y: 200), end: CGPoint(x: 260, y: 330),
                              color: .white, lineWidth: 1),
            CaptureAnnotation(kind: .blur, start: CGPoint(x: 560, y: 200), end: CGPoint(x: 760, y: 330),
                              color: .white, lineWidth: 1),
        ]
        let selection = CGRect(x: 12, y: 12, width: 776, height: 476)
        guard let rendered = CaptureRenderer.render(snapshot: snapshot, viewSize: viewSize, selection: selection,
                                                    annotations: annotations, mosaicBlock: 10, blurRadius: 10),
              let png = rendered.pngData() else { return false }
        do {
            try png.write(to: URL(fileURLWithPath: outputPath))
            return true
        } catch {
            return false
        }
    }
}