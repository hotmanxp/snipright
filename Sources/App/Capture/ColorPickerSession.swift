import AppKit

final class ColorPickerWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class ColorPickerSession {
    static let shared = ColorPickerSession()
    private var windows: [ColorPickerWindow] = []
    private var previousApp: NSRunningApplication?
    private var isCapturing = false
    private(set) var isActive = false

    private init() {}

    func start() {
        guard !isActive, !isCapturing else { return }
        guard ScreenCapturer.hasPermission() else {
            _ = ScreenCapturer.requestPermission()
            Toast.show("需要屏幕录制权限：请在系统设置中允许 SnipRight 录制屏幕，然后重试")
            return
        }
        isCapturing = true
        Task { [weak self] in
            let snapshots = await ScreenCapturer.captureAllScreens()
            await MainActor.run {
                self?.isCapturing = false
                self?.begin(snapshots)
            }
        }
    }

    private func begin(_ snapshots: [ScreenSnapshot]) {
        guard !isActive else { return }
        guard !snapshots.isEmpty else {
            if !ScreenCapturer.hasPermission() {
                _ = ScreenCapturer.requestPermission()
            }
            Dialogs.alert("无法取色", "没有获取到屏幕画面，请在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选 SnipRight。")
            return
        }
        previousApp = NSWorkspace.shared.frontmostApplication
        isActive = true
        let mouse = NSEvent.mouseLocation
        var keyWindow: ColorPickerWindow?
        for snapshot in snapshots {
            let window = ColorPickerWindow(contentRect: snapshot.screen.frame, styleMask: .borderless,
                                           backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.acceptsMouseMovedEvents = true
            window.sharingType = .none
            window.contentView = ColorPickerView(snapshot: snapshot, session: self)
            window.setFrame(snapshot.screen.frame, display: true)
            window.orderFrontRegardless()
            windows.append(window)
            if snapshot.screen.frame.contains(mouse) { keyWindow = window }
        }
        let target = keyWindow ?? windows.first
        NSApp.activate(ignoringOtherApps: true)
        target?.makeKey()
        if let target { target.makeFirstResponder(target.contentView) }
        NSCursor.crosshair.set()
    }

    func finish() {
        guard isActive else { return }
        isActive = false
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        NSCursor.arrow.set()
        if let previous = previousApp, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate(options: [])
        }
        previousApp = nil
    }

    func copyColor(_ color: NSColor, format: ColorFormat) {
        let text = color.formatted(format)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        Toast.show("已复制颜色  \(text)")
        finish()
    }
}

final class ColorPickerView: NSView {
    let snapshot: CGImage
    let screen: NSScreen
    let session: ColorPickerSession
    let config: AppConfig
    var cursorPoint: CGPoint = .zero
    var format: ColorFormat
    private var trackingArea: NSTrackingArea?

    init(snapshot: ScreenSnapshot, session: ColorPickerSession) {
        self.snapshot = snapshot.image
        self.screen = snapshot.screen
        self.session = session
        self.config = ConfigStore.load()
        self.format = self.config.capture.colorFormat
        super.init(frame: NSRect(origin: .zero, size: snapshot.screen.frame.size))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        cursorPoint = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        cursorPoint = convert(event.locationInWindow, from: nil)
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        cursorPoint = point
        let sample = ScreenSampling.sample(snapshot: snapshot, viewPoint: point, viewSize: bounds.size)
        session.copyColor(sample.color, format: format)
    }

    override func rightMouseDown(with event: NSEvent) {
        session.finish()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            session.finish()
        case 48: // Tab 切换格式
            let all = ColorFormat.allCases
            if let index = all.firstIndex(of: format) {
                format = all[(index + 1) % all.count]
            }
            needsDisplay = true
        case 36:
            let sample = ScreenSampling.sample(snapshot: snapshot, viewPoint: cursorPoint, viewSize: bounds.size)
            session.copyColor(sample.color, format: format)
        default:
            break
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        ctx.interpolationQuality = .high
        ctx.draw(snapshot, in: CGRect(origin: .zero, size: size))

        // 顶部提示
        let hint = "单击复制颜色（当前格式：\(format.title) · Tab 切换） · Esc / 右键 取消"
        drawPill(hint, centerX: size.width / 2, topY: size.height - 46, ctx: ctx)

        // 放大镜
        let sample = ScreenSampling.sample(snapshot: snapshot, viewPoint: cursorPoint, viewSize: size)
        let lines = [
            sample.color.formatted(format),
            sample.color.hexString,
            sample.color.formatted(.rgb),
            sample.color.formatted(.hsl),
            "\(sample.px), \(sample.py)",
        ]
        LoupeRenderer.drawLoupe(ctx: ctx, viewSize: size, anchor: cursorPoint, snapshot: snapshot,
                                pixelX: sample.px, pixelY: sample.py, zoom: 12,
                                color: sample.color, textLines: lines)
    }

    private func drawPill(_ text: String, centerX: CGFloat, topY: CGFloat, ctx: CGContext) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pill = CGRect(x: centerX - (textSize.width + 24) / 2, y: topY - textSize.height - 12,
                          width: textSize.width + 24, height: textSize.height + 12)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.setFillColor(NSColor(white: 0, alpha: 0.62).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (text as NSString).draw(at: CGPoint(x: pill.minX + 12, y: pill.minY + 6), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }
}