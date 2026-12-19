import AppKit
import CoreImage

enum AnnotationKind: String {
    case rect
    case ellipse
    case arrow
    case line
    case pen
    case highlighter
    case text
    case mosaic
    case blur
}

struct CaptureAnnotation {
    var kind: AnnotationKind
    var start: CGPoint
    var end: CGPoint
    var points: [CGPoint] = []
    var color: NSColor
    var lineWidth: CGFloat
    var text: String?
    var fontSize: CGFloat = 18

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    mutating func translate(dx: CGFloat, dy: CGFloat) {
        start.x += dx
        start.y += dy
        end.x += dx
        end.y += dy
        points = points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
    }
}

enum AnnotationRenderer {
    private static let ciContext = CIContext(options: nil)

    static func draw(annotations: [CaptureAnnotation], in ctx: CGContext, snapshot: CGImage, viewSize: CGSize,
                     mosaicBlock: CGFloat, blurRadius: CGFloat) {
        for annotation in annotations {
            draw(annotation: annotation, in: ctx, snapshot: snapshot, viewSize: viewSize,
                 mosaicBlock: mosaicBlock, blurRadius: blurRadius)
        }
    }

    static func draw(annotation a: CaptureAnnotation, in ctx: CGContext, snapshot: CGImage, viewSize: CGSize,
                     mosaicBlock: CGFloat, blurRadius: CGFloat) {
        ctx.saveGState()
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        switch a.kind {
        case .rect:
            let r = a.rect.insetBy(dx: a.lineWidth / 2, dy: a.lineWidth / 2)
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.stroke(r)

        case .ellipse:
            let r = a.rect.insetBy(dx: a.lineWidth / 2, dy: a.lineWidth / 2)
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.strokeEllipse(in: r)

        case .line:
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.move(to: a.start)
            ctx.addLine(to: a.end)
            ctx.strokePath()

        case .arrow:
            let angle = atan2(a.end.y - a.start.y, a.end.x - a.start.x)
            let length = hypot(a.end.x - a.start.x, a.end.y - a.start.y)
            let headLength = min(max(10, a.lineWidth * 4.2), max(length, 1))
            let spread: CGFloat = .pi / 7
            let base = CGPoint(x: a.end.x - headLength * 0.75 * cos(angle),
                               y: a.end.y - headLength * 0.75 * sin(angle))
            let left = CGPoint(x: a.end.x - headLength * cos(angle - spread),
                               y: a.end.y - headLength * sin(angle - spread))
            let right = CGPoint(x: a.end.x - headLength * cos(angle + spread),
                                y: a.end.y - headLength * sin(angle + spread))
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.move(to: a.start)
            ctx.addLine(to: base)
            ctx.strokePath()
            ctx.setFillColor(a.color.cgColor)
            ctx.move(to: a.end)
            ctx.addLine(to: left)
            ctx.addLine(to: right)
            ctx.closePath()
            ctx.fillPath()

        case .pen:
            let pts = a.points.isEmpty ? [a.start, a.end] : a.points
            guard pts.count > 1 else { break }
            ctx.setStrokeColor(a.color.cgColor)
            ctx.setLineWidth(a.lineWidth)
            ctx.move(to: pts[0])
            for p in pts.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()

        case .highlighter:
            let pts = a.points.isEmpty ? [a.start, a.end] : a.points
            guard pts.count > 1 else { break }
            ctx.setBlendMode(.normal)
            ctx.setStrokeColor(a.color.withAlphaComponent(0.38).cgColor)
            ctx.setLineWidth(max(a.lineWidth * 4, 12))
            ctx.move(to: pts[0])
            for p in pts.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()

        case .text:
            guard let text = a.text, !text.isEmpty else { break }
            let font = NSFont.systemFont(ofSize: a.fontSize, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: a.color]
            (text as NSString).draw(at: a.start, withAttributes: attrs)

        case .mosaic:
            drawMosaic(rect: a.rect, block: mosaicBlock, snapshot: snapshot, viewSize: viewSize, in: ctx)

        case .blur:
            drawBlur(rect: a.rect, radius: blurRadius, snapshot: snapshot, viewSize: viewSize, in: ctx)
        }
        ctx.restoreGState()
    }

    private static func sourceRect(for rect: CGRect, snapshot: CGImage, viewSize: CGSize) -> CGRect? {
        let r = rect.intersection(CGRect(origin: .zero, size: viewSize)).integral
        guard r.width > 2, r.height > 2 else { return nil }
        let sx = CGFloat(snapshot.width) / viewSize.width
        let sy = CGFloat(snapshot.height) / viewSize.height
        let src = CGRect(x: r.minX * sx, y: (viewSize.height - r.maxY) * sy,
                         width: r.width * sx, height: r.height * sy).integral
        return src.intersection(CGRect(x: 0, y: 0, width: snapshot.width, height: snapshot.height))
    }

    private static func drawMosaic(rect: CGRect, block: CGFloat, snapshot: CGImage, viewSize: CGSize, in ctx: CGContext) {
        let r = rect.intersection(CGRect(origin: .zero, size: viewSize))
        guard let src = sourceRect(for: rect, snapshot: snapshot, viewSize: viewSize),
              let crop = snapshot.cropping(to: src) else { return }
        let blockSize = max(block, 4)
        let smallW = max(1, Int(round(r.width / blockSize)))
        let smallH = max(1, Int(round(r.height / blockSize)))
        guard let small = CGContext(data: nil, width: smallW, height: smallH, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        small.interpolationQuality = .medium
        small.draw(crop, in: CGRect(x: 0, y: 0, width: smallW, height: smallH))
        guard let tiny = small.makeImage() else { return }
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.interpolationQuality = .none
        ctx.draw(tiny, in: r)
        ctx.restoreGState()
    }

    private static func drawBlur(rect: CGRect, radius: CGFloat, snapshot: CGImage, viewSize: CGSize, in ctx: CGContext) {
        let r = rect.intersection(CGRect(origin: .zero, size: viewSize))
        guard let src = sourceRect(for: rect, snapshot: snapshot, viewSize: viewSize),
              let crop = snapshot.cropping(to: src) else { return }
        let scale = CGFloat(snapshot.width) / viewSize.width
        let input = CIImage(cgImage: crop)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(max(radius * scale, 4), forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let blurred = ciContext.createCGImage(output, from: input.extent) else { return }
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.draw(blurred, in: r)
        ctx.restoreGState()
    }
}

enum CaptureRenderer {
    /// 将选区与标注合成为最终图片（按屏幕像素分辨率输出）
    static func render(snapshot: CGImage, viewSize: CGSize, selection: CGRect,
                       annotations: [CaptureAnnotation], mosaicBlock: CGFloat, blurRadius: CGFloat) -> CGImage? {
        guard selection.width >= 1, selection.height >= 1, viewSize.width > 0, viewSize.height > 0 else { return nil }
        let scaleX = CGFloat(snapshot.width) / viewSize.width
        let scaleY = CGFloat(snapshot.height) / viewSize.height
        let pxW = max(1, Int(round(selection.width * scaleX)))
        let pxH = max(1, Int(round(selection.height * scaleY)))
        guard let ctx = CGContext(data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: CGFloat(pxW) / selection.width, y: CGFloat(pxH) / selection.height)
        ctx.translateBy(x: -selection.minX, y: -selection.minY)
        ctx.draw(snapshot, in: CGRect(origin: .zero, size: viewSize))
        ctx.clip(to: selection)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        AnnotationRenderer.draw(annotations: annotations, in: ctx, snapshot: snapshot, viewSize: viewSize,
                                mosaicBlock: mosaicBlock, blurRadius: blurRadius)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}