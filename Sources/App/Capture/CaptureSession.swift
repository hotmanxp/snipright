import AppKit

enum CaptureConfirmAction {
    case copy
    case save
    case pin
    /// Enter / 双击：按设置自动复制到剪贴板
    case done
}

final class CaptureSession {
    static let shared = CaptureSession()

    private var windows: [CaptureOverlayWindow] = []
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
                self?.begin(snapshots: snapshots)
            }
        }
    }

    private func begin(snapshots: [ScreenSnapshot]) {
        guard !isActive else { return }
        guard !snapshots.isEmpty else {
            if !ScreenCapturer.hasPermission() {
                _ = ScreenCapturer.requestPermission()
            }
            let alert = NSAlert()
            alert.messageText = "无法获取屏幕画面"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选 SnipRight，然后重新尝试截图。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "取消")
            Dialogs.activateApp()
            if alert.runModal() == .alertFirstButtonReturn {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                    NSWorkspace.shared.open(url)
                }
            }
            return
        }

        previousApp = NSWorkspace.shared.frontmostApplication
        isActive = true
        let mouse = NSEvent.mouseLocation
        var keyWindow: CaptureOverlayWindow?
        for snapshot in snapshots {
            let window = CaptureOverlayWindow(snapshot: snapshot, session: self)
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

    func cancel() {
        finish()
    }

    private func finish() {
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

    func confirm(snapshot: CGImage, viewSize: CGSize, selection: CGRect,
                 annotations: [CaptureAnnotation], screen: NSScreen, action: CaptureConfirmAction) {
        let config = ConfigStore.load()
        guard let image = CaptureRenderer.render(snapshot: snapshot, viewSize: viewSize, selection: selection,
                                                 annotations: annotations,
                                                 mosaicBlock: CGFloat(config.capture.mosaicBlock),
                                                 blurRadius: CGFloat(config.capture.blurRadius)) else {
            Dialogs.error("生成图片失败")
            finish()
            return
        }

        let pixelWidth = image.width
        let pixelHeight = image.height
        var effectiveAction = action
        if action == .done {
            effectiveAction = config.capture.autoCopyOnConfirm ? .copy : .save
        }

        switch effectiveAction {
        case .copy, .done:
            ImageClipboard.copy(image)
            HistoryStore.shared.add(image)
            Toast.show("已复制到剪贴板  \(pixelWidth) × \(pixelHeight)")
        case .save:
            if let url = ImageClipboard.save(image, config: config.capture) {
                HistoryStore.shared.add(image)
                Toast.show("已保存到 \(url.path)")
            }
        case .pin:
            HistoryStore.shared.add(image)
            let globalRect = selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
            PinManager.shared.pin(cgImage: image, screenRect: globalRect)
        }
        finish()
    }
}

/// 图片复制 / 保存辅助
enum ImageClipboard {
    static func copy(_ image: CGImage) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let png = image.pngData() {
            pasteboard.setData(png, forType: .png)
        }
        let rep = NSBitmapImageRep(cgImage: image)
        if let tiff = rep.tiffRepresentation {
            pasteboard.setData(tiff, forType: .tiff)
        }
    }

    @discardableResult
    static func save(_ image: CGImage, config: CaptureConfig) -> URL? {
        let folderPath = SharedUtils.expandPath(config.saveFolder)
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        } catch {
            Dialogs.error("无法创建保存目录：\(folderURL.path)\n\(error.localizedDescription)")
            return nil
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = "\(config.filePrefix)\(formatter.string(from: Date()))"
        let url = SharedUtils.uniqueURL(in: folderURL, baseName: base, ext: config.format.ext)
        let data: Data?
        if config.format == .png {
            data = image.pngData()
        } else {
            data = image.jpegData(quality: 0.92)
        }
        guard let data else {
            Dialogs.error("图片编码失败")
            return nil
        }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            Dialogs.error("保存失败：\(error.localizedDescription)")
            return nil
        }
    }
}