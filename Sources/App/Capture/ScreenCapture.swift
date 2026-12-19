import AppKit
import ScreenCaptureKit

struct ScreenSnapshot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let image: CGImage
}

enum ScreenCapturer {
    static func screenID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    static func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func captureAllScreens() async -> [ScreenSnapshot] {
        let screens = await MainActor.run { NSScreen.screens }
        var images: [CGDirectDisplayID: CGImage] = [:]
        if hasPermission() {
            if #available(macOS 14.0, *) {
                images = await captureViaScreenCaptureKit(screens: screens)
            }
            if images.isEmpty {
                for screen in screens {
                    if let img = CGDisplayCreateImage(screenID(screen)) { images[screenID(screen)] = img }
                }
            }
        } else {
            // 没有屏幕录制权限时，直接走系统 screencapture 命令（单次截屏，不弹出授权弹窗）
            if let fallback = captureViaCLI() {
                if screens.count == 1, let screen = screens.first {
                    images[screenID(screen)] = fallback
                } else if let screen = screens.first(where: { $0.frame.origin == .zero }) ?? screens.first {
                    images[screenID(screen)] = fallback
                }
            }
            if images.isEmpty {
                for screen in screens {
                    if let img = CGDisplayCreateImage(screenID(screen)) { images[screenID(screen)] = img }
                }
            }
        }
        return screens.compactMap { screen in
            let id = screenID(screen)
            guard let image = images[id] else { return nil }
            return ScreenSnapshot(screen: screen, displayID: id, image: image)
        }
    }

    @available(macOS 14.0, *)
    private static func captureViaScreenCaptureKit(screens: [NSScreen]) async -> [CGDirectDisplayID: CGImage] {
        var result: [CGDirectDisplayID: CGImage] = [:]
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            for display in content.displays {
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let pixelSize = pixelSize(for: display, screens: screens)
                let config = SCStreamConfiguration()
                // 注意：SCDisplay.width/height 是“点”尺寸（如 1512×982），
                // 直接填入会得到 1× 逻辑分辨率图（非视网膜）；这里使用物理像素尺寸（如 3024×1964）。
                config.width = pixelSize.width
                config.height = pixelSize.height
                config.showsCursor = false
                config.scalesToFit = false
                config.captureResolution = .best
                if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                    result[display.displayID] = image
                }
            }
        } catch {
            NSLog("SnipRight: ScreenCaptureKit 截图失败：\(error)")
        }
        return result
    }

    /// 将 SCDisplay 的点尺寸换算为当前显示模式的物理像素尺寸（Retina 屏为点尺寸 × backingScaleFactor）
    @available(macOS 14.0, *)
    private static func pixelSize(for display: SCDisplay, screens: [NSScreen]) -> (width: Int, height: Int) {
        var w = max(display.width, 1)
        var h = max(display.height, 1)
        if let mode = CGDisplayCopyDisplayMode(display.displayID), mode.pixelWidth > 0, mode.pixelHeight > 0 {
            let sameOrientation = (mode.pixelWidth >= mode.pixelHeight) == (display.width >= display.height)
            let mw = sameOrientation ? mode.pixelWidth : mode.pixelHeight
            let mh = sameOrientation ? mode.pixelHeight : mode.pixelWidth
            // SCDisplay 已是像素尺寸时不会再放大；仍是点尺寸时取显示模式的原生物理像素
            if mw >= w && mh >= h {
                w = mw
                h = mh
            }
        }
        if let screen = screens.first(where: { screenID($0) == display.displayID }) {
            let scale = max(screen.backingScaleFactor, 1)
            w = max(w, Int((CGFloat(display.width) * scale).rounded()))
            h = max(h, Int((CGFloat(display.height) * scale).rounded()))
        }
        return (w, h)
    }

    private static func captureViaCLI() -> CGImage? {
        let tmp = NSTemporaryDirectory() + "snipright_screen_\(UUID().uuidString).png"
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-t", "png", tmp]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: tmp) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return image
    }
}

/// 屏幕取色 + 窗口探测辅助
enum ScreenSampling {
    static func sample(snapshot: CGImage, viewPoint: CGPoint, viewSize: CGSize) -> (color: NSColor, px: Int, py: Int) {
        let sx = CGFloat(snapshot.width) / max(viewSize.width, 1)
        let sy = CGFloat(snapshot.height) / max(viewSize.height, 1)
        let px = min(max(Int(viewPoint.x * sx), 0), max(snapshot.width - 1, 0))
        let py = min(max(Int((viewSize.height - viewPoint.y) * sy), 0), max(snapshot.height - 1, 0))
        let c = snapshot.pixelColor(x: px, y: py) ?? (128, 128, 128, 255)
        let color = NSColor(srgbRed: CGFloat(c.r) / 255.0, green: CGFloat(c.g) / 255.0,
                            blue: CGFloat(c.b) / 255.0, alpha: 1)
        return (color, px, py)
    }

    struct WindowHit {
        let rect: CGRect        // 转换到指定屏幕的视图坐标
        let ownerName: String
        let title: String
    }

    /// 获取鼠标所在屏幕点下的最上层普通窗口
    static func window(atViewPoint point: CGPoint, in screen: NSScreen, viewSize: CGSize) -> WindowHit? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let myPID = ProcessInfo.processInfo.processIdentifier
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != myPID else { continue }
            guard let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0.05 else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { continue }
            if rect.width < 30 || rect.height < 30 { continue }
            // CG 全局坐标（左上原点）-> Cocoa 全局坐标（左下原点）
            let global = CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
            let local = CGRect(x: global.minX - screen.frame.minX, y: global.minY - screen.frame.minY,
                               width: global.width, height: global.height)
            if local.contains(point) && local.intersects(CGRect(origin: .zero, size: viewSize)) {
                let owner = info[kCGWindowOwnerName as String] as? String ?? ""
                let title = info[kCGWindowName as String] as? String ?? ""
                return WindowHit(rect: local.intersection(CGRect(origin: .zero, size: viewSize)),
                                 ownerName: owner, title: title)
            }
        }
        return nil
    }
}

/// 放大镜渲染（截图与取色共用）
enum LoupeRenderer {
    static func drawLoupe(ctx: CGContext, viewSize: CGSize, anchor: CGPoint, snapshot: CGImage,
                          pixelX: Int, pixelY: Int, zoom: CGFloat, color: NSColor, textLines: [String]) {
        let loupeSize = CGSize(width: 138, height: 98)
        let padding: CGFloat = 9
        let lineHeight: CGFloat = 15
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor(white: 0.12, alpha: 1),
        ]
        let measured = textLines.map { ($0 as NSString).size(withAttributes: attributes) }
        let textWidth = measured.map { $0.width }.max() ?? 0
        let cardWidth = max(loupeSize.width + padding * 2, textWidth + padding * 2 + 26)
        let textHeight = CGFloat(textLines.count) * lineHeight
        let cardHeight = padding + loupeSize.height + 6 + textHeight + padding

        var origin = CGPoint(x: anchor.x + 22, y: anchor.y + 22)
        if origin.x + cardWidth > viewSize.width - 6 { origin.x = anchor.x - 22 - cardWidth }
        if origin.y + cardHeight > viewSize.height - 6 { origin.y = anchor.y - 22 - cardHeight }
        origin.x = min(max(origin.x, 6), max(6, viewSize.width - cardWidth - 6))
        origin.y = min(max(origin.y, 6), max(6, viewSize.height - cardHeight - 6))

        let cardRect = CGRect(origin: origin, size: CGSize(width: cardWidth, height: cardHeight))

        // 卡片背景
        ctx.saveGState()
        let bgPath = CGPath(roundedRect: cardRect, cornerWidth: 10, cornerHeight: 10, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 12, color: NSColor(white: 0, alpha: 0.35).cgColor)
        ctx.addPath(bgPath)
        ctx.setFillColor(NSColor(white: 1, alpha: 0.97).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(bgPath)
        ctx.setStrokeColor(NSColor(white: 0, alpha: 0.12).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        // 放大区域
        let loupeRect = CGRect(x: cardRect.minX + (cardWidth - loupeSize.width) / 2,
                               y: cardRect.maxY - padding - loupeSize.height,
                               width: loupeSize.width, height: loupeSize.height)
        ctx.saveGState()
        let clip = CGPath(roundedRect: loupeRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
        ctx.addPath(clip)
        ctx.clip()

        let pxPt = viewSize.width / CGFloat(max(snapshot.width, 1))
        let zoomPx = pxPt * zoom
        let destW = CGFloat(snapshot.width) * zoomPx
        let destH = CGFloat(snapshot.height) * zoomPx
        let centerX = CGFloat(pixelX) + 0.5
        let centerY = CGFloat(pixelY) + 0.5
        let destX = loupeRect.midX - centerX * zoomPx
        let destY = loupeRect.midY + centerY * zoomPx - destH
        ctx.interpolationQuality = .none
        ctx.draw(snapshot, in: CGRect(x: destX, y: destY, width: destW, height: destH))

        // 十字准线
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.65).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: loupeRect.midX, y: loupeRect.minY))
        ctx.addLine(to: CGPoint(x: loupeRect.midX, y: loupeRect.maxY))
        ctx.move(to: CGPoint(x: loupeRect.minX, y: loupeRect.midY))
        ctx.addLine(to: CGPoint(x: loupeRect.maxX, y: loupeRect.midY))
        ctx.strokePath()

        // 中心像素框
        let boxSize = max(zoomPx, 3)
        let box = CGRect(x: loupeRect.midX - boxSize / 2, y: loupeRect.midY - boxSize / 2,
                         width: boxSize, height: boxSize)
        ctx.setStrokeColor(NSColor(srgbRed: 1, green: 0.25, blue: 0.25, alpha: 1).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(box)
        ctx.restoreGState()

        ctx.addPath(clip)
        ctx.setStrokeColor(NSColor(white: 0, alpha: 0.25).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        // 色块 + 文本
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let swatch = CGRect(x: cardRect.minX + padding, y: cardRect.minY + padding + 2, width: 18, height: 18)
        let swatchPath = NSBezierPath(roundedRect: swatch, xRadius: 4, yRadius: 4)
        color.setFill()
        swatchPath.fill()
        NSColor(white: 0, alpha: 0.25).setStroke()
        swatchPath.lineWidth = 1
        swatchPath.stroke()

        for (index, line) in textLines.enumerated() {
            let y = cardRect.minY + padding + textHeight - CGFloat(index + 1) * lineHeight + 1
            (line as NSString).draw(at: CGPoint(x: cardRect.minX + padding + 26, y: y), withAttributes: attributes)
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}