import AppKit

final class CaptureOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(snapshot: ScreenSnapshot, session: CaptureSession) {
        super.init(contentRect: snapshot.screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = false
        contentView = CaptureOverlayView(snapshot: snapshot, session: session)
    }
}

final class CaptureOverlayView: NSView, NSTextFieldDelegate {
    enum Tool: String, CaseIterable {
        case move, rect, ellipse, arrow, line, pen, highlighter, text, mosaic, blur

        var symbolName: String {
            switch self {
            case .move: return "cursorarrow"
            case .rect: return "rectangle"
            case .ellipse: return "oval"
            case .arrow: return "arrow.up.right"
            case .line: return "line.diagonal"
            case .pen: return "pencil.tip"
            case .highlighter: return "highlighter"
            case .text: return "textformat"
            case .mosaic: return "square.grid.3x3.fill"
            case .blur: return "camera.filters"
            }
        }
    }

    enum Phase { case idle, selecting, active, adjusting }
    enum DragMode: Equatable { case none, newSelection, moveSelection, resize(Int), annotation }
    enum ToolbarKind {
        case tool(Tool)
        case undo, redo, save, pin, copy, confirm, cancel
        case color(NSColor)
        case width(CGFloat)
    }
    struct ToolbarButton { let kind: ToolbarKind; let rect: CGRect }
    struct ToolbarLayout {
        let frame: CGRect
        let mainRow: CGRect
        let styleRow: CGRect
        let buttons: [ToolbarButton]
    }

    static let palette: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen,
                                     .systemBlue, .systemPurple, .white, .black]
    static let widths: [CGFloat] = [1.5, 3, 5, 8]

    let snapshot: CGImage
    let image: NSImage
    let screen: NSScreen
    let session: CaptureSession
    let config: AppConfig

    var phase: Phase = .idle
    var selectionRect: CGRect?
    var annotations: [CaptureAnnotation] = []
    var redoStack: [CaptureAnnotation] = []
    var activeTool: Tool = .move
    var currentColor: NSColor = .systemRed
    var lineWidth: CGFloat = 3
    var cursorPoint: CGPoint = .zero
    var hoverHit: ScreenSampling.WindowHit?
    var dragMode: DragMode = .none
    var dragStart: CGPoint = .zero
    var initialSelection: CGRect = .zero
    var currentAnnotation: CaptureAnnotation?
    var textField: NSTextField?
    private var trackingArea: NSTrackingArea?

    init(snapshot: ScreenSnapshot, session: CaptureSession) {
        self.snapshot = snapshot.image
        self.image = NSImage(cgImage: snapshot.image, size: snapshot.screen.frame.size)
        self.screen = snapshot.screen
        self.session = session
        self.config = ConfigStore.load()
        super.init(frame: NSRect(origin: .zero, size: snapshot.screen.frame.size))
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let loc = NSEvent.mouseLocation
        cursorPoint = CGPoint(x: loc.x - window.frame.minX, y: loc.y - window.frame.minY)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - 坐标辅助

    private var scaleX: CGFloat { CGFloat(snapshot.width) / max(bounds.width, 1) }
    private var scaleY: CGFloat { CGFloat(snapshot.height) / max(bounds.height, 1) }

    private func pixelAligned(_ rect: CGRect) -> CGRect {
        let r = rect.standardized.intersection(bounds)
        let sx = scaleX, sy = scaleY
        let x0 = (r.minX * sx).rounded() / sx
        let x1 = (r.maxX * sx).rounded() / sx
        let y0 = (r.minY * sy).rounded() / sy
        let y1 = (r.maxY * sy).rounded() / sy
        let aligned = CGRect(x: x0, y: y0, width: max(x1 - x0, 1 / sx), height: max(y1 - y0, 1 / sy))
        return aligned.intersection(bounds)
    }

    private func handlePoints(for rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.midY),
         CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY),
         CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.midY)]
    }

    private func hitHandle(at point: CGPoint, in rect: CGRect) -> Int? {
        for (index, point2) in handlePoints(for: rect).enumerated() where abs(point.x - point2.x) <= 7 && abs(point.y - point2.y) <= 7 {
            return index
        }
        return nil
    }

    private func resizedRect(index: Int, to point: CGPoint) -> CGRect {
        let initial = initialSelection
        var left = initial.minX, right = initial.maxX, bottom = initial.minY, top = initial.maxY
        let dx = point.x - dragStart.x, dy = point.y - dragStart.y
        switch index {
        case 0: left += dx; top += dy
        case 1: top += dy
        case 2: right += dx; top += dy
        case 3: right += dx
        case 4: right += dx; bottom += dy
        case 5: bottom += dy
        case 6: left += dx; bottom += dy
        default: left += dx
        }
        let width = bounds.width, height = bounds.height
        left = min(max(left, 0), width); right = min(max(right, 0), width)
        bottom = min(max(bottom, 0), height); top = min(max(top, 0), height)
        let minSize: CGFloat = 8
        if right - left < minSize {
            if index == 0 || index == 6 || index == 7 { left = max(0, right - minSize) }
            else { right = min(width, left + minSize) }
        }
        if top - bottom < minSize {
            if index == 0 || index == 1 || index == 2 { top = min(height, bottom + minSize) }
            else { bottom = max(0, top - minSize) }
        }
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    // MARK: - 鼠标事件

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        cursorPoint = point
        if selectionRect == nil && phase == .idle {
            if config.capture.showHoverWindow && config.general.showWindowHighlight {
                hoverHit = ScreenSampling.window(atViewPoint: point, in: screen, viewSize: bounds.size)
            } else {
                hoverHit = nil
            }
        } else {
            hoverHit = nil
        }
        updateCursor(at: point)
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoverHit = nil
        needsDisplay = true
    }

    private func updateCursor(at point: CGPoint) {
        if let selection = selectionRect, toolbarLayout()?.frame.contains(point) == true {
            NSCursor.arrow.set()
        } else if activeTool == .text, let selection = selectionRect, selection.contains(point) {
            NSCursor.iBeam.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        cursorPoint = point
        window?.makeFirstResponder(self)

        if textField != nil { commitText() }

        if let selection = selectionRect {
            if let layout = toolbarLayout(), layout.frame.contains(point) {
                if let button = layout.buttons.first(where: { $0.rect.insetBy(dx: -2, dy: -2).contains(point) }) {
                    handleToolbar(button.kind)
                }
                return
            }
            if phase == .active, let index = hitHandle(at: point, in: selection) {
                dragMode = .resize(index)
                dragStart = point
                initialSelection = selection
                phase = .adjusting
                needsDisplay = true
                return
            }
            if activeTool != .move, selection.contains(point), currentAnnotation == nil {
                if activeTool == .text {
                    beginTextEditing(at: point)
                    return
                }
                startAnnotation(at: point, clampedTo: selection)
                return
            }
            if selection.contains(point) {
                dragMode = .moveSelection
                dragStart = point
                initialSelection = selection
                phase = .adjusting
                needsDisplay = true
                return
            }
            beginNewSelection(at: point)
            return
        }
        beginNewSelection(at: point)
    }

    private func beginNewSelection(at point: CGPoint) {
        annotations = []
        redoStack = []
        selectionRect = nil
        hoverHit = nil
        currentAnnotation = nil
        dragStart = point
        dragMode = .newSelection
        phase = .selecting
        activeTool = .move
        needsDisplay = true
    }

    private func startAnnotation(at point: CGPoint, clampedTo selection: CGRect) {
        let clamped = CGPoint(x: min(max(point.x, selection.minX), selection.maxX),
                              y: min(max(point.y, selection.minY), selection.maxY))
        let kind: AnnotationKind
        switch activeTool {
        case .rect: kind = .rect
        case .ellipse: kind = .ellipse
        case .arrow: kind = .arrow
        case .line: kind = .line
        case .pen: kind = .pen
        case .highlighter: kind = .highlighter
        case .mosaic: kind = .mosaic
        case .blur: kind = .blur
        default: return
        }
        var annotation = CaptureAnnotation(kind: kind, start: clamped, end: clamped,
                                           color: currentColor, lineWidth: lineWidth)
        if kind == .pen || kind == .highlighter { annotation.points = [clamped] }
        currentAnnotation = annotation
        dragMode = .annotation
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        cursorPoint = point
        switch dragMode {
        case .none:
            break
        case .newSelection:
            let rect = CGRect(x: min(dragStart.x, point.x), y: min(dragStart.y, point.y),
                              width: abs(point.x - dragStart.x), height: abs(point.y - dragStart.y))
            selectionRect = rect.standardized.intersection(bounds)
            phase = .selecting
        case .moveSelection:
            guard let selection = selectionRect else { break }
            let rawX = initialSelection.origin.x + (point.x - dragStart.x)
            let rawY = initialSelection.origin.y + (point.y - dragStart.y)
            let x = min(max(rawX, 0), bounds.width - selection.width)
            let y = min(max(rawY, 0), bounds.height - selection.height)
            let dx = x - selection.minX, dy = y - selection.minY
            if dx != 0 || dy != 0 {
                selectionRect = CGRect(x: x, y: y, width: selection.width, height: selection.height)
                for index in annotations.indices { annotations[index].translate(dx: dx, dy: dy) }
            }
        case .resize(let index):
            selectionRect = resizedRect(index: index, to: point)
        case .annotation:
            guard var annotation = currentAnnotation else { break }
            let clampRect = selectionRect ?? bounds
            let clamped = CGPoint(x: min(max(point.x, clampRect.minX), clampRect.maxX),
                                  y: min(max(point.y, clampRect.minY), clampRect.maxY))
            switch annotation.kind {
            case .pen, .highlighter:
                if let last = annotation.points.last,
                   hypot(clamped.x - last.x, clamped.y - last.y) < 2 { break }
                annotation.points.append(clamped)
                annotation.end = clamped
            default:
                annotation.end = clamped
            }
            currentAnnotation = annotation
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch dragMode {
        case .newSelection:
            let moved = hypot(point.x - dragStart.x, point.y - dragStart.y)
            if moved < 4 {
                if let hit = hoverHit {
                    selectionRect = pixelAligned(hit.rect)
                    hoverHit = nil
                    phase = .active
                    activeTool = .move
                } else {
                    selectionRect = nil
                    phase = .idle
                }
            } else if let rect = selectionRect, rect.width >= 2, rect.height >= 2 {
                selectionRect = pixelAligned(rect)
                phase = .active
                activeTool = .move
            } else {
                selectionRect = nil
                phase = .idle
            }
        case .resize:
            if let rect = selectionRect { selectionRect = pixelAligned(rect) }
            phase = .active
        case .moveSelection:
            phase = .active
        case .annotation:
            if let annotation = currentAnnotation, isValid(annotation) {
                annotations.append(annotation)
                redoStack.removeAll()
            }
            currentAnnotation = nil
            phase = .active
        case .none:
            break
        }
        dragMode = .none
        needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        session.cancel()
    }

    private func isValid(_ annotation: CaptureAnnotation) -> Bool {
        switch annotation.kind {
        case .pen, .highlighter:
            return annotation.points.count > 1
        case .line, .arrow:
            return hypot(annotation.end.x - annotation.start.x, annotation.end.y - annotation.start.y) >= 4
        case .text:
            return !(annotation.text ?? "").isEmpty
        default:
            return annotation.rect.width >= 3 && annotation.rect.height >= 3
        }
    }

    // MARK: - 键盘

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 53: // Esc
            if textField != nil { cancelText(); return }
            if selectionRect != nil {
                selectionRect = nil
                annotations = []
                redoStack = []
                activeTool = .move
                phase = .idle
                needsDisplay = true
            } else {
                session.cancel()
            }
            return
        case 36, 76: // Return / Enter
            if selectionRect != nil { confirm(.done) } else if let hit = hoverHit {
                selectionRect = pixelAligned(hit.rect)
                phase = .active
                needsDisplay = true
            }
            return
        case 51, 117: // Delete / Forward Delete
            undo()
            return
        case 123, 124, 125, 126: // 方向键
            guard var rect = selectionRect else { return }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            switch event.keyCode {
            case 123: rect.origin.x -= step
            case 124: rect.origin.x += step
            case 125: rect.origin.y -= step
            default: rect.origin.y += step
            }
            rect.origin.x = min(max(rect.origin.x, 0), bounds.width - rect.width)
            rect.origin.y = min(max(rect.origin.y, 0), bounds.height - rect.height)
            let dx = rect.origin.x - (selectionRect?.origin.x ?? 0)
            let dy = rect.origin.y - (selectionRect?.origin.y ?? 0)
            if dx != 0 || dy != 0 {
                for index in annotations.indices { annotations[index].translate(dx: dx, dy: dy) }
                selectionRect = rect
                needsDisplay = true
            }
            return
        default:
            break
        }

        guard let chars = event.charactersIgnoringModifiers?.lowercased() else { return }
        if command {
            switch chars {
            case "z":
                if event.modifierFlags.contains(.shift) { redo() } else { undo() }
            case "c": if selectionRect != nil { confirm(.copy) }
            case "s": if selectionRect != nil { confirm(.save) }
            case "t", "p": if selectionRect != nil { confirm(.pin) }
            default: break
            }
            return
        }
        if selectionRect != nil, textField == nil {
            switch chars {
            case "v": activeTool = .move
            case "r": activeTool = .rect
            case "o": activeTool = .ellipse
            case "a": activeTool = .arrow
            case "l": activeTool = .line
            case "p": activeTool = .pen
            case "h": activeTool = .highlighter
            case "t": activeTool = .text
            case "m": activeTool = .mosaic
            case "b": activeTool = .blur
            default: return
            }
            needsDisplay = true
        }
    }

    // MARK: - 标注编辑

    private func undo() {
        if textField != nil { commitText() }
        guard let last = annotations.popLast() else { return }
        redoStack.append(last)
        needsDisplay = true
    }

    private func redo() {
        guard let item = redoStack.popLast() else { return }
        annotations.append(item)
        needsDisplay = true
    }

    private var textFontSize: CGFloat {
        max(16, min(44, 12 + lineWidth * 2.6))
    }

    private func beginTextEditing(at point: CGPoint) {
        commitText()
        let fontSize = textFontSize
        let field = NSTextField(frame: NSRect(x: point.x, y: point.y - fontSize * 0.9,
                                              width: 240, height: fontSize * 1.5))
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: .semibold)
        field.textColor = currentColor
        field.placeholderString = "输入文字，回车确认"
        field.delegate = self
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        addSubview(field)
        textField = field
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    private func commitText() {
        guard let field = textField else { return }
        let value = field.stringValue
        let origin = CGPoint(x: field.frame.minX, y: field.frame.minY + (field.font?.pointSize ?? 18) * 0.12)
        textField = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.append(CaptureAnnotation(kind: .text, start: origin, end: origin,
                                                 color: currentColor, lineWidth: lineWidth,
                                                 text: value, fontSize: field.font?.pointSize ?? 18))
            redoStack.removeAll()
        }
        needsDisplay = true
    }

    private func cancelText() {
        textField?.removeFromSuperview()
        textField = nil
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitText()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelText()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitText()
    }

    // MARK: - 确认操作

    private func confirm(_ action: CaptureConfirmAction) {
        if textField != nil { commitText() }
        guard let selection = selectionRect else { return }
        session.confirm(snapshot: snapshot, viewSize: bounds.size, selection: selection,
                        annotations: annotations, screen: screen, action: action)
    }

    private func handleToolbar(_ kind: ToolbarKind) {
        switch kind {
        case .tool(let tool): activeTool = tool
        case .undo: undo()
        case .redo: redo()
        case .save: confirm(.save)
        case .pin: confirm(.pin)
        case .copy: confirm(.copy)
        case .confirm: confirm(.done)
        case .cancel: session.cancel()
        case .color(let color): currentColor = color
        case .width(let width): lineWidth = width
        }
        needsDisplay = true
    }

    // MARK: - 工具栏布局

    private func toolbarLayout() -> ToolbarLayout? {
        guard let selection = selectionRect, phase == .active || phase == .adjusting else { return nil }
        let pad: CGFloat = 6
        let btnW: CGFloat = 30, btnH: CGFloat = 30, sepW: CGFloat = 11
        let mainW = pad + CGFloat(Tool.allCases.count) * btnW + sepW + 2 * btnW + sepW
            + 3 * btnW + sepW + 2 * btnW + pad
        let styleContentW = CGFloat(Self.palette.count) * 24 + sepW + CGFloat(Self.widths.count) * 26
        let styleW = pad * 2 + styleContentW
        let width = max(mainW, styleW)
        let height: CGFloat = pad + btnH + 3 + 26 + pad
        let W = bounds.width, H = bounds.height
        var x = selection.midX - width / 2
        x = min(max(x, 8), max(8, W - width - 8))
        let gap: CGFloat = 10
        var y: CGFloat
        if selection.minY - gap - height >= 8 {
            y = selection.minY - gap - height
        } else if selection.maxY + gap + height <= H - 8 {
            y = selection.maxY + gap
        } else {
            y = min(max(selection.minY + gap, 8), H - height - 8)
        }
        let frame = CGRect(x: x, y: y, width: width, height: height)
        var buttons: [ToolbarButton] = []
        let mainY = frame.maxY - pad - btnH
        var cursor = frame.minX + pad
        func add(_ kind: ToolbarKind, width buttonWidth: CGFloat = btnW) {
            buttons.append(ToolbarButton(kind: kind, rect: CGRect(x: cursor, y: mainY, width: buttonWidth, height: btnH)))
            cursor += buttonWidth
        }
        for tool in Tool.allCases { add(.tool(tool)) }
        cursor += sepW
        add(.undo); add(.redo)
        cursor += sepW
        add(.save); add(.pin); add(.copy)
        cursor += sepW
        add(.confirm); add(.cancel)

        let styleY = frame.minY + pad + 1
        var sx = frame.minX + (width - styleContentW) / 2
        for color in Self.palette {
            buttons.append(ToolbarButton(kind: .color(color), rect: CGRect(x: sx, y: styleY, width: 24, height: 24)))
            sx += 24
        }
        sx += sepW
        for width in Self.widths {
            buttons.append(ToolbarButton(kind: .width(width), rect: CGRect(x: sx, y: styleY, width: 26, height: 24)))
            sx += 26
        }
        return ToolbarLayout(frame: frame,
                             mainRow: CGRect(x: frame.minX, y: mainY, width: width, height: btnH),
                             styleRow: CGRect(x: frame.minX, y: styleY, width: width, height: 24),
                             buttons: buttons)
    }

    // MARK: - 绘制

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        let full = CGRect(origin: .zero, size: size)
        ctx.interpolationQuality = .high
        ctx.draw(snapshot, in: full)

        let dimColor = NSColor(white: 0, alpha: 0.38).cgColor

        if let selection = selectionRect {
            ctx.setFillColor(dimColor)
            ctx.fill(full)
            redrawSnapshot(in: selection, ctx: ctx)

            ctx.saveGState()
            ctx.clip(to: selection)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            AnnotationRenderer.draw(annotations: annotations, in: ctx, snapshot: snapshot, viewSize: size,
                                    mosaicBlock: CGFloat(config.capture.mosaicBlock),
                                    blurRadius: CGFloat(config.capture.blurRadius))
            if let current = currentAnnotation {
                AnnotationRenderer.draw(annotation: current, in: ctx, snapshot: snapshot, viewSize: size,
                                        mosaicBlock: CGFloat(config.capture.mosaicBlock),
                                        blurRadius: CGFloat(config.capture.blurRadius))
            }
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()

            // 选区边框
            ctx.setStrokeColor(NSColor(srgbRed: 0.2, green: 0.55, blue: 1.0, alpha: 1).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(selection.insetBy(dx: 0.75, dy: 0.75))

            if phase == .active, dragMode == .none, textField == nil {
                drawHandles(for: selection, ctx: ctx)
            }
            drawSizeLabel(for: selection, ctx: ctx)
            if phase == .active || phase == .adjusting {
                drawToolbar(ctx: ctx)
            }
        } else {
            ctx.setFillColor(dimColor)
            ctx.fill(full)
            if let hit = hoverHit {
                redrawSnapshot(in: hit.rect, ctx: ctx)
                ctx.setStrokeColor(NSColor(srgbRed: 0.2, green: 0.55, blue: 1.0, alpha: 1).cgColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(hit.rect.insetBy(dx: 1.25, dy: 1.25))
                drawWindowLabel(hit, ctx: ctx)
            }
            drawIdleHint(ctx: ctx)
        }

        if config.capture.showMagnifier && (phase == .idle || phase == .selecting) && dragMode != .annotation {
            drawMagnifier(ctx: ctx)
        }
    }

    private func redrawSnapshot(in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.interpolationQuality = .high
        ctx.draw(snapshot, in: CGRect(origin: .zero, size: bounds.size))
        ctx.restoreGState()
    }

    private func drawHandles(for rect: CGRect, ctx: CGContext) {
        for point in handlePoints(for: rect) {
            let r = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            let path = CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(NSColor(srgbRed: 0.2, green: 0.55, blue: 1.0, alpha: 1).cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }
    }

    private func drawSizeLabel(for rect: CGRect, ctx: CGContext) {
        let pxW = Int(round(rect.width * scaleX))
        let pxH = Int(round(rect.height * scaleY))
        let text = "\(pxW) × \(pxH)"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pillW = textSize.width + 14, pillH = textSize.height + 6
        var x = rect.minX
        var y = rect.maxY + 6
        if y + pillH > bounds.height - 4 { y = rect.maxY - pillH - 6 }
        if y < 4 { y = 4 }
        x = min(max(x, 4), bounds.width - pillW - 4)
        let pill = CGRect(x: x, y: y, width: pillW, height: pillH)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.setFillColor(NSColor(white: 0, alpha: 0.72).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (text as NSString).draw(at: CGPoint(x: pill.minX + 7, y: pill.minY + 3), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawWindowLabel(_ hit: ScreenSampling.WindowHit, ctx: CGContext) {
        var label = hit.ownerName
        if !hit.title.isEmpty, hit.title != hit.ownerName { label += " — " + hit.title }
        if label.count > 60 { label = String(label.prefix(60)) + "…" }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let pillW = min(textSize.width + 16, bounds.width - 16), pillH = textSize.height + 8
        var x = hit.rect.minX
        var y = hit.rect.maxY + 6
        if y + pillH > bounds.height - 6 { y = hit.rect.maxY - pillH - 6 }
        if y < 4 { y = 4 }
        x = min(max(x, 4), bounds.width - pillW - 4)
        let pill = CGRect(x: x, y: y, width: pillW, height: pillH)
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.setFillColor(NSColor(srgbRed: 0.2, green: 0.55, blue: 1.0, alpha: 0.92).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        (label as NSString).draw(at: CGPoint(x: pill.minX + 8, y: pill.minY + 4), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawIdleHint(ctx: CGContext) {
        let text = "拖动框选区域 · 单击选择窗口 · Enter 复制 · Esc 取消"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pill = CGRect(x: (bounds.width - textSize.width - 24) / 2,
                          y: bounds.height - textSize.height - 52,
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

    private func drawMagnifier(ctx: CGContext) {
        let sample = ScreenSampling.sample(snapshot: snapshot, viewPoint: cursorPoint, viewSize: bounds.size)
        let lines = [sample.color.hexString, sample.color.formatted(.rgb), "\(sample.px), \(sample.py)"]
        LoupeRenderer.drawLoupe(ctx: ctx, viewSize: bounds.size, anchor: cursorPoint, snapshot: snapshot,
                                pixelX: sample.px, pixelY: sample.py,
                                zoom: CGFloat(config.capture.magnifierZoom),
                                color: sample.color, textLines: lines)
    }

    private func drawToolbar(ctx: CGContext) {
        guard let layout = toolbarLayout() else { return }
        let frame = layout.frame
        ctx.saveGState()
        let path = CGPath(roundedRect: frame, cornerWidth: 11, cornerHeight: 11, transform: nil)
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 14, color: NSColor(white: 0, alpha: 0.35).cgColor)
        ctx.addPath(path)
        ctx.setFillColor(NSColor(white: 1, alpha: 0.97).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor(white: 0, alpha: 0.12).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()

        // 分隔线
        let mainButtons = layout.buttons.filter { $0.rect.midY > frame.midY }
        let styleButtons = layout.buttons.filter { $0.rect.midY <= frame.midY }
        ctx.setStrokeColor(NSColor(white: 0, alpha: 0.12).cgColor)
        ctx.setLineWidth(1)
        for group in [mainButtons, styleButtons] {
            for (a, b) in zip(group, group.dropFirst()) where b.rect.minX - a.rect.maxX > 4 {
                let x = (a.rect.maxX + b.rect.minX) / 2
                ctx.move(to: CGPoint(x: x, y: a.rect.minY + 5))
                ctx.addLine(to: CGPoint(x: x, y: a.rect.maxY - 5))
                ctx.strokePath()
            }
        }
        for button in layout.buttons { drawButton(button, ctx: ctx) }
    }

    private func drawButton(_ button: ToolbarButton, ctx: CGContext) {
        let rect = button.rect
        ctx.saveGState()
        switch button.kind {
        case .tool(let tool):
            let selected = activeTool == tool
            if selected {
                ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerWidth: 6, cornerHeight: 6, transform: nil))
                ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor)
                ctx.fillPath()
            }
            drawSymbol(tool.symbolName, in: rect,
                       color: selected ? .controlAccentColor : NSColor(white: 0.15, alpha: 1))
        case .undo:
            drawSymbol("arrow.uturn.backward", in: rect,
                       color: annotations.isEmpty ? NSColor(white: 0.5, alpha: 0.4) : NSColor(white: 0.15, alpha: 1))
        case .redo:
            drawSymbol("arrow.uturn.forward", in: rect,
                       color: redoStack.isEmpty ? NSColor(white: 0.5, alpha: 0.4) : NSColor(white: 0.15, alpha: 1))
        case .save:
            drawSymbol("square.and.arrow.down", in: rect, color: NSColor(white: 0.15, alpha: 1))
        case .pin:
            drawSymbol("pin", in: rect, color: NSColor(white: 0.15, alpha: 1))
        case .copy:
            drawSymbol("doc.on.doc", in: rect, color: NSColor(white: 0.15, alpha: 1))
        case .confirm:
            drawSymbol("checkmark.circle.fill", in: rect, color: .systemGreen)
        case .cancel:
            drawSymbol("xmark.circle.fill", in: rect, color: .systemRed)
        case .color(let color):
            let circle = rect.insetBy(dx: 4, dy: 4)
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setStrokeColor(NSColor(white: 0, alpha: 0.28).cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: circle)
            if color.hexString == currentColor.hexString {
                ctx.setStrokeColor(NSColor.controlAccentColor.cgColor)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: circle.insetBy(dx: -2.5, dy: -2.5))
            }
        case .width(let width):
            if abs(width - lineWidth) < 0.01 {
                ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 1, dy: 2), cornerWidth: 5, cornerHeight: 5, transform: nil))
                ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor)
                ctx.fillPath()
            }
            let dot = max(2.5, min(width, 7.5))
            ctx.setFillColor(NSColor(white: 0.15, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: rect.midX - dot / 2, y: rect.midY - dot / 2, width: dot, height: dot))
        }
        ctx.restoreGState()
    }

    private func drawSymbol(_ name: String, in rect: CGRect, color: NSColor) {
        guard let symbol = NSImage.symbol(name, size: 14, weight: .medium, color: color) else { return }
        let symbolSize = symbol.size
        let target = CGRect(x: rect.midX - symbolSize.width / 2, y: rect.midY - symbolSize.height / 2,
                            width: symbolSize.width, height: symbolSize.height)
        symbol.draw(in: target, from: .zero, operation: .sourceOver, fraction: 1)
    }
}