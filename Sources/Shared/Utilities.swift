import Foundation
import AppKit

public enum SharedUtils {
    /// POSIX shell 单引号转义
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// AppleScript 字符串字面量
    public static func appleScriptQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) { return isDir.boolValue }
        return false
    }

    public static func uniqueURL(in directory: URL, baseName: String, ext: String) -> URL {
        let fm = FileManager.default
        let name = ext.isEmpty ? baseName : "\(baseName).\(ext)"
        var candidate = directory.appendingPathComponent(name)
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(baseName) \(index)" : "\(baseName) \(index).\(ext)"
            candidate = directory.appendingPathComponent(nextName)
            index += 1
        }
        return candidate
    }

    public static func uniqueURL(forPath path: String) -> URL {
        let url = URL(fileURLWithPath: path)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { return url }
        let directory = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = ext.isEmpty ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
        return uniqueURL(in: directory, baseName: base, ext: ext)
    }

    /// 展开脚本占位符
    public static func expandScript(_ content: String, paths: [URL], kind: ScriptKind, commonFolder: String?) -> String {
        let names = paths.map { $0.lastPathComponent }
        let baseNames = paths.map { $0.deletingPathExtension().lastPathComponent }
        let exts = paths.map { $0.pathExtension }.filter { !$0.isEmpty }
        var parentPaths: [String] = []
        for url in paths {
            let parent = isDirectory(url) ? url.path : url.deletingLastPathComponent().path
            if !parentPaths.contains(parent) { parentPaths.append(parent) }
        }
        let quote: (String) -> String = kind == .shell ? shellQuote : appleScriptQuote
        let join: (String) -> String = kind == .shell ? { $0 } : { $0 } // 分隔符两者都用空格
        let rfpath = paths.map { quote($0.path) }.joined(separator: " ")
        let rfpos = parentPaths.map { quote($0) }.joined(separator: " ")
        let rfname = names.map { quote($0) }.joined(separator: " ")
        let rfnam = baseNames.map { quote($0) }.joined(separator: " ")
        let rfext = exts.joined(separator: " ")
        let common = quote(commonFolder ?? parentPaths.first ?? NSHomeDirectory())

        var result = content
        result = result.replacingOccurrences(of: "@rftocommonpath", with: common)
        result = result.replacingOccurrences(of: "@rfpath", with: rfpath)
        result = result.replacingOccurrences(of: "@rfpos", with: rfpos)
        result = result.replacingOccurrences(of: "@rfname", with: rfname)
        result = result.replacingOccurrences(of: "@rfnam", with: rfnam)
        result = result.replacingOccurrences(of: "@rfext", with: rfext)
        _ = join
        return result
    }

    /// 展开路径中的 ~
    public static func expandPath(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}

public extension NSImage {
    /// 使用 SF Symbol 生成指定颜色与字号的图标
    static func symbol(_ name: String, size: CGFloat = 15, weight: NSFont.Weight = .medium, color: NSColor = .labelColor) -> NSImage? {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        return base.withSymbolConfiguration(config)
    }

    static func appIcon(at path: String, size: CGFloat = 16) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: size, height: size)
        // NSWorkspace 图标包含多档大尺寸表示，直接跨进程传给 Finder 会非常慢；
        // 这里压成单张 2x 小位图，菜单里只需要 16pt。
        let scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
        let px = Int(ceil(size * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return icon }
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size),
                  from: NSRect(origin: .zero, size: icon.size),
                  operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let small = NSImage(size: NSSize(width: size, height: size))
        small.addRepresentation(rep)
        return small
    }
}

public extension CGImage {
    /// 读取指定像素颜色（RGBA）
    func pixelColor(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(self, in: CGRect(x: -CGFloat(x), y: -CGFloat(height - 1 - y), width: CGFloat(width), height: CGFloat(height)))
        return (pixel[0], pixel[1], pixel[2], pixel[3])
    }

    func pngData() -> Data? {
        let rep = NSBitmapImageRep(cgImage: self)
        return rep.representation(using: .png, properties: [:])
    }

    func jpegData(quality: CGFloat = 0.9) -> Data? {
        let rep = NSBitmapImageRep(cgImage: self)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }
}

public extension NSColor {
    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#000000" }
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    func formatted(_ format: ColorFormat) -> String {
        guard let rgb = usingColorSpace(.sRGB) else { return hexString }
        let r = rgb.redComponent, g = rgb.greenComponent, b = rgb.blueComponent
        switch format {
        case .hex: return hexString
        case .hexNoHash: return String(hexString.dropFirst())
        case .rgb: return String(format: "rgb(%d, %d, %d)", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
        case .hsl:
            let maxV = max(r, g, b), minV = min(r, g, b)
            let l = (maxV + minV) / 2
            var h: CGFloat = 0, s: CGFloat = 0
            if maxV != minV {
                let d = maxV - minV
                s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
                switch maxV {
                case r: h = (g - b) / d + (g < b ? 6 : 0)
                case g: h = (b - r) / d + 2
                default: h = (r - g) / d + 4
                }
                h *= 60
            }
            return String(format: "hsl(%d, %d%%, %d%%)", Int(round(h)), Int(round(s * 100)), Int(round(l * 100)))
        case .nsColor:
            return String(format: "NSColor(red: %.3f, green: %.3f, blue: %.3f, alpha: 1.0)", r, g, b)
        }
    }
}