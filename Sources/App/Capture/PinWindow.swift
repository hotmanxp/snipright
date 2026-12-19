import AppKit
import ImageIO

final class PinWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PinWindowController: NSObject {
    let window: PinWindow
    let canvas: PinCanvasView
    let cgImage: CGImage
    let image: NSImage
    var baseSize: CGSize
    var scale: CGFloat = 1
    var rotationDegrees: Int = 0
    var flippedH = false
    var flippedV = false
    var alwaysOnTop: Bool
    var clickThrough = false
    var opacity: CGFloat = 1
    let index: Int

    init(cgImage: CGImage, image: NSImage, frame: CGRect, alwaysOnTop: Bool, index: Int) {
        self.cgImage = cgImage
        self.image = image
        self.baseSize = frame.size
        self.alwaysOnTop = alwaysOnTop
        self.index = index
        let window = PinWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = alwaysOnTop ? .floating : .normal
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true
        self.window = window
        self.canvas = PinCanvasView(frame: CGRect(origin: .zero, size: frame.size))
        super.init()
        canvas.controller = self
        canvas.autoresizingMask = [.width, .height]
        window.contentView = canvas
        window.makeFirstResponder(canvas)
    }

    func show() {
        window.orderFrontRegardless()
        window.makeFirstResponder(canvas)
    }

    func close() {
        PinManager.shared.close(self)
    }

    func setClickThrough(_ enabled: Bool) {
        clickThrough = enabled
        window.ignoresMouseEvents = enabled
    }

    func zoom(by factor: CGFloat, around screenPoint: CGPoint? = nil) {
        let newScale = min(max(scale * factor, 0.1), 10)
        guard abs(newScale - scale) > 0.0001 else { return }
        applyScale(newScale, keeping: screenPoint)
    }

    func applyScale(_ newScale: CGFloat, keeping screenPoint: CGPoint? = nil) {
        let frame = window.frame
        let anchor = screenPoint ?? CGPoint(x: frame.midX, y: frame.midY)
        let rx = (anchor.x - frame.minX) / max(frame.width, 1)
        let ry = (anchor.y - frame.minY) / max(frame.height, 1)
        let newSize = CGSize(width: baseSize.width * newScale, height: baseSize.height * newScale)
        let newOrigin = CGPoint(x: anchor.x - rx * newSize.width, y: anchor.y - ry * newSize.height)
        scale = newScale
        window.setFrame(CGRect(origin: newOrigin, size: newSize), display: true)
        canvas.needsDisplay = true
    }

    func fitToScreen() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let factor = min(visible.width / baseSize.width, visible.height / baseSize.height) * 0.9
        applyScale(min(max(factor, 0.1), 10))
        // 居中
        let frame = window.frame
        window.setFrameOrigin(CGPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
    }

    func applyOpacity(_ value: CGFloat) {
        opacity = min(max(value, 0.1), 1)
        window.alphaValue = opacity
    }

    // MARK: - 菜单动作

    @objc func copyImage() {
        ImageClipboard.copy(cgImage)
        Toast.show("已复制贴图")
    }

    @objc func saveImage() {
        let panel = NSSavePanel()
        panel.title = "保存贴图"
        panel.allowedContentTypes = [.png]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        panel.nameFieldStringValue = "贴图_\(formatter.string(from: Date())).png"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            guard let data = self.cgImage.pngData() else { return }
            do {
                try data.write(to: url)
                Toast.show("贴图已保存到 \(url.path)")
            } catch {
                Dialogs.error("保存失败：\(error.localizedDescription)")
            }
        }
    }

    @objc func toggleAlwaysOnTop() {
        alwaysOnTop.toggle()
        window.level = alwaysOnTop ? .floating : .normal
    }

    @objc func toggleClickThrough() {
        setClickThrough(!clickThrough)
        if clickThrough { Toast.show("贴图已开启鼠标穿透，可在菜单栏「全部贴图」中恢复") }
    }

    @objc func rotate90() {
        rotationDegrees = (rotationDegrees + 90) % 360
        if rotationDegrees % 180 == 90 {
            let center = CGPoint(x: window.frame.midX, y: window.frame.midY)
            let swapped = CGSize(width: baseSize.height, height: baseSize.width)
            baseSize = swapped
            let newSize = CGSize(width: swapped.width * scale, height: swapped.height * scale)
            window.setFrame(CGRect(x: center.x - newSize.width / 2, y: center.y - newSize.height / 2,
                                   width: newSize.width, height: newSize.height), display: true)
        }
        canvas.needsDisplay = true
    }

    @objc func flipHorizontal() {
        flippedH.toggle()
        canvas.needsDisplay = true
    }

    @objc func flipVertical() {
        flippedV.toggle()
        canvas.needsDisplay = true
    }

    @objc func setScalePreset(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? NSNumber else { return }
        applyScale(CGFloat(value.doubleValue))
    }

    @objc func fitAction() {
        fitToScreen()
    }

    @objc func setOpacityPreset(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? NSNumber else { return }
        applyOpacity(CGFloat(value.doubleValue))
    }

    @objc func closeAllAction() {
        PinManager.shared.closeAll()
    }

    // MARK: - 右键菜单

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, key: String = "", state: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            item.state = state ? .on : .off
            menu.addItem(item)
        }
        add("复制图片", #selector(copyImage), key: "c")
        add("另存为…", #selector(saveImage), key: "s")
        menu.addItem(.separator())
        add("贴图置顶", #selector(toggleAlwaysOnTop), state: alwaysOnTop)
        add("鼠标穿透", #selector(toggleClickThrough), state: clickThrough)
        menu.addItem(.separator())
        add("旋转 90°", #selector(rotate90))
        add("水平翻转", #selector(flipHorizontal), state: flippedH)
        add("垂直翻转", #selector(flipVertical), state: flippedV)

        let scaleMenu = NSMenu()
        scaleMenu.autoenablesItems = false
        for preset in [0.5, 1.0, 1.5, 2.0] {
            let item = NSMenuItem(title: "\(Int(preset * 100))%", action: #selector(setScalePreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: preset)
            scaleMenu.addItem(item)
        }
        let fit = NSMenuItem(title: "适应屏幕", action: #selector(fitAction), keyEquivalent: "")
        fit.target = self
        scaleMenu.addItem(fit)
        let scaleItem = NSMenuItem(title: "缩放", action: nil, keyEquivalent: "")
        scaleItem.submenu = scaleMenu
        menu.addItem(scaleItem)

        let opacityMenu = NSMenu()
        opacityMenu.autoenablesItems = false
        for preset in [1.0, 0.8, 0.6, 0.4, 0.2] {
            let item = NSMenuItem(title: "\(Int(preset * 100))%", action: #selector(setOpacityPreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSNumber(value: preset)
            opacityMenu.addItem(item)
        }
        let opacityItem = NSMenuItem(title: "透明度", action: nil, keyEquivalent: "")
        opacityItem.submenu = opacityMenu
        menu.addItem(opacityItem)

        menu.addItem(.separator())
        add("关闭贴图", #selector(closeAction), key: "w")
        add("关闭全部贴图", #selector(closeAllAction))
        return menu
    }

    @objc func closeAction() {
        close()
    }
}

final class PinCanvasView: NSView {
    weak var controller: PinWindowController?
    private var dragStartScreen: CGPoint = .zero
    private var windowOrigin: CGPoint = .zero

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let controller else { return }
        let rotated = controller.rotationDegrees % 180 != 0
        let drawSize = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        ctx.saveGState()
        ctx.translateBy(x: bounds.midX, y: bounds.midY)
        ctx.rotate(by: CGFloat(controller.rotationDegrees) * .pi / 180)
        ctx.scaleBy(x: controller.flippedH ? -1 : 1, y: controller.flippedV ? -1 : 1)
        ctx.interpolationQuality = .high
        let rect = CGRect(x: -drawSize.width / 2, y: -drawSize.height / 2,
                          width: drawSize.width, height: drawSize.height)
        controller.image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        ctx.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        guard let controller else { return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            if ConfigStore.load().capture.closePinOnDoubleClick {
                controller.close()
            } else {
                controller.applyScale(1.0)
            }
            return
        }
        dragStartScreen = NSEvent.mouseLocation
        windowOrigin = window?.frame.origin ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartScreen.x
        let dy = current.y - dragStartScreen.y
        window?.setFrameOrigin(CGPoint(x: windowOrigin.x + dx, y: windowOrigin.y + dy))
    }

    override func scrollWheel(with event: NSEvent) {
        guard let controller else { return }
        if event.modifierFlags.contains(.option) || event.modifierFlags.contains(.control) {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.005 : event.scrollingDeltaY * 0.05
            controller.applyOpacity(controller.opacity + delta)
        } else {
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.08
            let factor = max(0.5, min(1.5, 1 + delta))
            let local = event.locationInWindow
            let screenPoint = window?.convertPoint(toScreen: local)
            controller.zoom(by: factor, around: screenPoint)
        }
    }

    override func magnify(with event: NSEvent) {
        guard let controller else { return }
        controller.zoom(by: max(0.5, 1 + event.magnification))
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let controller else { return }
        let menu = controller.buildMenu()
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func keyDown(with event: NSEvent) {
        guard let controller else { return }
        let command = event.modifierFlags.contains(.command)
        if command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": controller.copyImage()
            case "s": controller.saveImage()
            case "w": controller.close()
            case "0": controller.applyScale(1.0)
            default: break
            }
            return
        }
        switch event.keyCode {
        case 53:
            controller.close()
        case 123, 124, 125, 126:
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            var origin = window?.frame.origin ?? .zero
            switch event.keyCode {
            case 123: origin.x -= step
            case 124: origin.x += step
            case 125: origin.y -= step
            default: origin.y += step
            }
            window?.setFrameOrigin(origin)
        default:
            break
        }
    }
}

final class PinManager {
    static let shared = PinManager()
    private(set) var pins: [PinWindowController] = []
    private var nextIndex = 1

    private init() {}

    func pin(cgImage: CGImage, screenRect: CGRect?) {
        let config = ConfigStore.load()
        var frame: CGRect
        if let screenRect, screenRect.width >= 1, screenRect.height >= 1 {
            frame = screenRect
        } else {
            let pointSize = CGSize(width: CGFloat(cgImage.width) / 2, height: CGFloat(cgImage.height) / 2)
            var fitSize = pointSize
            if let screen = NSScreen.main {
                let maxW = screen.visibleFrame.width * 0.7
                let maxH = screen.visibleFrame.height * 0.7
                let fit = min(1, maxW / max(pointSize.width, 1), maxH / max(pointSize.height, 1))
                fitSize = CGSize(width: pointSize.width * fit, height: pointSize.height * fit)
            }
            let mouse = NSEvent.mouseLocation
            frame = CGRect(x: mouse.x - fitSize.width / 2, y: mouse.y - fitSize.height / 2,
                           width: fitSize.width, height: fitSize.height)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
                let vf = screen.frame
                frame.origin.x = min(max(frame.origin.x, vf.minX), vf.maxX - frame.width)
                frame.origin.y = min(max(frame.origin.y, vf.minY), vf.maxY - frame.height)
            }
        }
        let pointSize = frame.size
        let nsImage = NSImage(cgImage: cgImage, size: pointSize)
        let controller = PinWindowController(cgImage: cgImage, image: nsImage, frame: frame,
                                             alwaysOnTop: config.capture.pinAlwaysOnTop, index: nextIndex)
        nextIndex += 1
        pins.append(controller)
        controller.show()
    }

    func pinFromClipboard() {
        let pasteboard = NSPasteboard.general
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
           let image = NSImage(data: data),
           let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            pin(cgImage: cg, screenRect: nil)
            return
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL] {
            for url in urls {
                if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                   let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    pin(cgImage: cg, screenRect: nil)
                    return
                }
            }
        }
        Toast.show("剪贴板里没有图片")
    }

    func close(_ controller: PinWindowController) {
        controller.window.orderOut(nil)
        pins.removeAll { $0 === controller }
    }

    func closeAll() {
        for pin in pins { pin.window.orderOut(nil) }
        pins.removeAll()
    }

    func resetClickThrough() {
        for pin in pins where pin.clickThrough { pin.setClickThrough(false) }
        Toast.show("已恢复全部贴图的鼠标操作")
    }
}