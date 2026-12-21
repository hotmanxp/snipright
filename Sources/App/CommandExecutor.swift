import AppKit
import CryptoKit
import UniformTypeIdentifiers
import ImageIO

enum HashUtil {
    static func hashes(for url: URL) throws -> [(String, String)] {
        var md5 = Insecure.MD5()
        var sha1 = Insecure.SHA1()
        var sha256 = SHA256()
        var sha512 = SHA512()
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while autoreleasepool(invoking: { () -> Bool in
            let data = handle.readData(ofLength: 1024 * 1024)
            if data.isEmpty { return false }
            md5.update(data: data)
            sha1.update(data: data)
            sha256.update(data: data)
            sha512.update(data: data)
            return true
        }) {}
        func hex<T: Sequence>(_ digest: T) -> String where T.Element == UInt8 {
            digest.map { String(format: "%02x", $0) }.joined()
        }
        return [
            ("MD5", hex(md5.finalize())),
            ("SHA1", hex(sha1.finalize())),
            ("SHA256", hex(sha256.finalize())),
            ("SHA512", hex(sha512.finalize())),
        ]
    }
}

final class CommandExecutor {
    static let shared = CommandExecutor()
    private init() {}

    func execute(_ command: MainCommand) {
        let config = ConfigStore.load()
        switch command {
        case .newFile(let templateID, let directory):
            createFile(templateID: templateID, directory: directory, config: config)
        case .open(let paths):
            for path in paths { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        case .openWith(let appPath, let paths):
            openWith(appPath: appPath, paths: paths)
        case .runScript(let id, let paths):
            runScript(id: id, paths: paths, config: config)
        case .openInApp(let appPath, let paths, let mode):
            openInApp(appPath: appPath, paths: paths, mode: mode)
        case .copyText(let text):
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            let preview = text.replacingOccurrences(of: "\n", with: "、")
            Toast.show("已复制：\(preview.count > 46 ? String(preview.prefix(46)) + "…" : preview)")
        case .hideFiles(let paths):
            setFlags(paths: paths, flag: "hidden", enable: true, doneText: "已隐藏")
        case .unhideFiles(let paths):
            setFlags(paths: paths, flag: "hidden", enable: false, doneText: "已取消隐藏")
        case .copyTo(let dest, let paths, let move):
            copyOrMove(dest: dest, paths: paths, move: move)
        case .embedFolder(let paths, let directory):
            embedFolder(paths: paths, directory: directory)
        case .unembedFolder(let paths):
            unembedFolder(paths: paths)
        case .compress(let paths):
            compress(paths: paths)
        case .decompress(let paths):
            decompress(paths: paths)
        case .fileHash(let paths):
            showHashes(paths: paths)
        case .showInfo(let paths):
            showInfo(paths: paths)
        case .convertImage(let paths, let format):
            convertImages(paths: paths, format: format)
        case .setWallpaper(let path):
            setWallpaper(path: path)
        case .trash(let paths):
            trash(paths: paths)
        case .setIcon(let paths):
            setIcon(paths: paths)
        case .resetIcon(let paths):
            resetIcon(paths: paths)
        case .lock(let paths, let lock):
            setFlags(paths: paths, flag: "uchg", enable: lock, doneText: lock ? "已锁定" : "已解锁")
        case .toggleSystemHiddenFiles:
            toggleSystemHiddenFiles()
        case .reveal(let paths):
            NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
        case .chooseFiles:
            chooseFilesAndReveal()
        case .lanShare(let paths):
            shareToLan(paths: paths)
        case .lanSend(let paths):
            sendToLan(paths: paths)
        case .snip:
            CaptureSession.shared.start()
        case .pinClipboard:
            PinManager.shared.pinFromClipboard()
        case .pickColor:
            ColorPickerSession.shared.start()
        case .showHistory:
            HistoryWindowController.shared.show()
        case .showSettings:
            SettingsWindowController.shared.show()
        case .showLanShare:
            LanShareWindowController.shared.show()
        case .showQuickMenu:
            AppDelegate.shared?.showQuickMenu()
        case .closeAllPins:
            PinManager.shared.closeAll()
        case .resetPinClickThrough:
            PinManager.shared.resetClickThrough()
        case .toast(let message):
            Toast.show(message)
        }
    }

    // MARK: - 新建文件

    private func createFile(templateID: String, directory: String, config: AppConfig) {
        let dirURL = URL(fileURLWithPath: SharedUtils.expandPath(directory), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            Dialogs.error("无法创建目录：\(error.localizedDescription)")
            return
        }
        guard let template = config.templates.first(where: { $0.id == templateID }) ?? config.templates.first else {
            Dialogs.error("找不到对应的文件模板")
            return
        }
        let dest: URL
        if let fileName = template.fileName, !fileName.isEmpty {
            dest = SharedUtils.uniqueURL(in: dirURL, baseName: fileName, ext: "")
        } else {
            dest = SharedUtils.uniqueURL(in: dirURL, baseName: template.baseName, ext: template.ext)
        }
        do {
            if let content = template.content {
                try Data(content.utf8).write(to: dest, options: .atomic)
            } else if let templatePath = template.templatePath, FileManager.default.fileExists(atPath: templatePath) {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: templatePath), to: dest)
            } else if let resource = template.resource,
                      let source = Bundle.main.url(forResource: resource, withExtension: nil, subdirectory: "Templates")
                        ?? Bundle.main.url(forResource: resource, withExtension: nil) {
                try FileManager.default.copyItem(at: source, to: dest)
            } else {
                try Data().write(to: dest, options: .atomic)
            }
            if template.ext.lowercased() == "sh" {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dest.path)
            }
            NSWorkspace.shared.activateFileViewerSelecting([dest])
            if config.general.openAfterCreate { NSWorkspace.shared.open(dest) }
            Toast.show("已创建 \(dest.lastPathComponent)")
        } catch {
            Dialogs.error("创建文件失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 打开应用

    private func openWith(appPath: String, paths: [String]) {
        let appURL = URL(fileURLWithPath: SharedUtils.expandPath(appPath))
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            Dialogs.error("未找到应用：\(appPath)\n请在「偏好设置」中检查该应用的路径。")
            return
        }
        if paths.isEmpty {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
            return
        }
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { _, error in
            if let error {
                DispatchQueue.main.async { Dialogs.error("打开失败：\(error.localizedDescription)") }
            }
        }
    }

    private func openInApp(appPath: String, paths: [String], mode: String) {
        var resolved: [URL] = []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            let target = mode == "folder" && !SharedUtils.isDirectory(url) ? url.deletingLastPathComponent() : url
            if !resolved.contains(target) { resolved.append(target) }
        }
        openWith(appPath: appPath, paths: resolved.map { $0.path })
    }

    // MARK: - 脚本

    private func runScript(id: String, paths: [String], config: AppConfig) {
        guard let script = config.scripts.first(where: { $0.id == id }) else {
            Dialogs.error("找不到脚本：\(id)")
            return
        }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        let common = config.commonFolders.first.map { SharedUtils.expandPath($0.path) }
        let expanded = SharedUtils.expandScript(script.content, paths: urls, kind: script.kind, commonFolder: common)

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("snipright-script-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        guard let outputHandle = try? FileHandle(forWritingTo: outputURL) else { return }

        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            if script.kind == .shell {
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = ["-c", expanded]
            } else {
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", expanded]
            }
            var env = ProcessInfo.processInfo.environment
            env["SNIPRIGHT_PATHS"] = urls.map { $0.path }.joined(separator: "\n")
            env["SNIPRIGHT_NAMES"] = urls.map { $0.lastPathComponent }.joined(separator: "\n")
            process.environment = env
            if let first = urls.first {
                process.currentDirectoryURL = SharedUtils.isDirectory(first) ? first : first.deletingLastPathComponent()
            }
            process.standardOutput = outputHandle
            process.standardError = outputHandle
            var status: Int32 = -1
            do {
                try process.run()
                process.waitUntilExit()
                status = process.terminationStatus
            } catch {
                DispatchQueue.main.async {
                    Dialogs.error("无法执行脚本「\(script.name)」：\(error.localizedDescription)")
                }
                return
            }
            try? outputHandle.close()
            let output = (try? String(contentsOf: outputURL, encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            try? FileManager.default.removeItem(at: outputURL)
            DispatchQueue.main.async {
                if status == 0 {
                    Toast.show("已运行脚本：\(script.name)")
                } else {
                    Dialogs.error("脚本「\(script.name)」执行失败（退出码 \(status)）\n\(String(output.suffix(600)))")
                }
            }
        }
    }

    // MARK: - 文件属性

    private func setFlags(paths: [String], flag: String, enable: Bool, doneText: String) {
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        let value = flag == "uchg" ? (enable ? "uchg" : "nouchg") : (enable ? "hidden" : "nohidden")
        process.arguments = [value] + existing
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                Toast.show("\(doneText) \(existing.count) 项")
            } else {
                Dialogs.error("操作失败，可能没有权限。")
            }
        } catch {
            Dialogs.error(error.localizedDescription)
        }
    }

    private func copyOrMove(dest: String, paths: [String], move: Bool) {
        let destURL = URL(fileURLWithPath: SharedUtils.expandPath(dest), isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destURL, withIntermediateDirectories: true)
        } catch {
            Dialogs.error("无法访问目标目录：\(error.localizedDescription)")
            return
        }
        var done = 0
        for path in paths {
            let src = URL(fileURLWithPath: path)
            let ext = src.pathExtension
            let base = ext.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let target = SharedUtils.uniqueURL(in: destURL, baseName: base, ext: ext)
            do {
                if move { try FileManager.default.moveItem(at: src, to: target) }
                else { try FileManager.default.copyItem(at: src, to: target) }
                done += 1
            } catch {
                Dialogs.error("\(move ? "移动" : "复制")「\(src.lastPathComponent)」失败：\(error.localizedDescription)")
            }
        }
        if done > 0 {
            Toast.show("已\(move ? "移动" : "复制") \(done) 项到「\(destURL.lastPathComponent)」")
        }
    }

    private func embedFolder(paths: [String], directory: String) {
        guard let first = paths.first else { return }
        guard let name = Dialogs.prompt(title: "嵌入文件夹", message: "输入新文件夹名称，选中的 \(paths.count) 个项目将移动到该文件夹中",
                                        defaultValue: "新建文件夹"), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let parent = URL(fileURLWithPath: first).deletingLastPathComponent()
        let folder = SharedUtils.uniqueURL(in: parent, baseName: name.trimmingCharacters(in: .whitespaces), ext: "")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for path in paths {
                let src = URL(fileURLWithPath: path)
                let ext = src.pathExtension
                let base = ext.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
                let target = SharedUtils.uniqueURL(in: folder, baseName: base, ext: ext)
                try FileManager.default.moveItem(at: src, to: target)
            }
            NSWorkspace.shared.activateFileViewerSelecting([folder])
            Toast.show("已嵌入 \(paths.count) 项到「\(folder.lastPathComponent)」")
        } catch {
            Dialogs.error("嵌入失败：\(error.localizedDescription)")
        }
    }

    private func unembedFolder(paths: [String]) {
        var moved = 0
        for path in paths {
            let folder = URL(fileURLWithPath: path)
            guard SharedUtils.isDirectory(folder),
                  let children = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                               options: [.skipsHiddenFiles]) else { continue }
            let parent = folder.deletingLastPathComponent()
            do {
                for child in children {
                    let ext = child.pathExtension
                    let base = ext.isEmpty ? child.lastPathComponent : child.deletingPathExtension().lastPathComponent
                    let target = SharedUtils.uniqueURL(in: parent, baseName: base, ext: ext)
                    try FileManager.default.moveItem(at: child, to: target)
                    moved += 1
                }
                try FileManager.default.removeItem(at: folder)
            } catch {
                Dialogs.error("取消嵌入失败：\(error.localizedDescription)")
            }
        }
        if moved > 0 { Toast.show("已取消嵌入，移出 \(moved) 项") }
    }

    private func compress(paths: [String]) {
        var outputs: [URL] = []
        var failed: [String] = []
        for path in paths {
            let src = URL(fileURLWithPath: path)
            let ext = src.pathExtension.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let dest = SharedUtils.uniqueURL(in: src.deletingLastPathComponent(), baseName: ext, ext: "zip")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", src.path, dest.path]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    outputs.append(dest)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                    failed.append(src.lastPathComponent)
                }
            } catch {
                try? FileManager.default.removeItem(at: dest)
                failed.append(src.lastPathComponent)
            }
        }
        if !outputs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(outputs)
            Toast.show(outputs.count == 1 ? "已压缩为 \(outputs[0].lastPathComponent)" : "已压缩 \(outputs.count) 个项目")
        }
        if !failed.isEmpty {
            Dialogs.error("压缩失败：\(failed.joined(separator: "、"))")
        }
    }

    private func decompress(paths: [String]) {
        var outputs: [URL] = []
        for path in paths {
            let src = URL(fileURLWithPath: path)
            let lower = src.lastPathComponent.lowercased()
            let baseName: String
            if lower.hasSuffix(".tar.gz") { baseName = String(src.lastPathComponent.dropLast(7)) }
            else if lower.hasSuffix(".tgz") { baseName = String(src.lastPathComponent.dropLast(4)) }
            else { baseName = src.deletingPathExtension().lastPathComponent }

            let destDir = SharedUtils.uniqueURL(in: src.deletingLastPathComponent(), baseName: baseName, ext: "")
            do {
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
                let process = Process()
                if lower.hasSuffix(".zip") {
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    process.arguments = ["-x", "-k", src.path, destDir.path]
                } else if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") {
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                    process.arguments = ["-xzf", src.path, "-C", destDir.path]
                } else {
                    try? FileManager.default.removeItem(at: destDir)
                    Toast.show("暂不支持解压 \(src.lastPathComponent)")
                    continue
                }
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    outputs.append(destDir)
                } else {
                    Toast.show("解压 \(src.lastPathComponent) 失败")
                }
            } catch {
                Dialogs.error("解压失败：\(error.localizedDescription)")
            }
        }
        if !outputs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(outputs)
            Toast.show("已解压 \(outputs.count) 个项目")
        }
    }

    // MARK: - 哈希 / 简介 / 图片

    private func showHashes(paths: [String]) {
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            var lines: [String] = []
            for path in existing {
                let url = URL(fileURLWithPath: path)
                lines.append("■ \(url.lastPathComponent)")
                lines.append("  路径：\(path)")
                if SharedUtils.isDirectory(url) {
                    lines.append("  （文件夹，跳过哈希计算）")
                } else {
                    do {
                        for (name, value) in try HashUtil.hashes(for: url) {
                            lines.append("  \(name)  \(value)")
                        }
                    } catch {
                        lines.append("  计算失败：\(error.localizedDescription)")
                    }
                }
                lines.append("")
            }
            let text = lines.joined(separator: "\n")
            DispatchQueue.main.async { TextPanelController.show(title: "文件哈希", text: text) }
        }
    }

    private func showInfo(paths: [String]) {
        guard !paths.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let byteFormatter = ByteCountFormatter()
            byteFormatter.countStyle = .file
            var lines: [String] = []
            for path in paths {
                let url = URL(fileURLWithPath: path)
                guard let values = try? url.resourceValues(forKeys: [
                    .isDirectoryKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey,
                    .isHiddenKey, .isSymbolicLinkKey,
                ]) else {
                    lines.append("■ \(url.lastPathComponent)\n  无法读取信息\n")
                    continue
                }
                lines.append("■ \(url.lastPathComponent)")
                lines.append("  路径：\(path)")
                lines.append("  类型：\(values.isDirectory == true ? "文件夹" : "文件")")
                if values.isDirectory == true {
                    let count = (try? FileManager.default.contentsOfDirectory(atPath: path).count) ?? 0
                    lines.append("  包含项目：\(count) 个")
                } else if let size = values.fileSize {
                    lines.append("  大小：\(byteFormatter.string(fromByteCount: Int64(size)))（\(size) 字节）")
                }
                if let created = values.creationDate { lines.append("  创建时间：\(formatter.string(from: created))") }
                if let modified = values.contentModificationDate { lines.append("  修改时间：\(formatter.string(from: modified))") }
                let attrs = try? FileManager.default.attributesOfItem(atPath: path)
                if let posix = attrs?[.posixPermissions] as? Int {
                    lines.append("  权限：\(String(format: "%o", posix))")
                }
                if let owner = attrs?[.ownerAccountName] as? String { lines.append("  所有者：\(owner)") }
                lines.append("  隐藏：\(values.isHidden == true ? "是" : "否")")
                if values.isSymbolicLink == true { lines.append("  符号链接：是") }
                lines.append("")
            }
            let text = lines.joined(separator: "\n")
            DispatchQueue.main.async { TextPanelController.show(title: "文件简介", text: text) }
        }
    }

    private func convertImages(paths: [String], format: String) {
        let targetExt = format.lowercased() == "jpg" ? "jpg" : "png"
        var outputs: [URL] = []
        for path in paths {
            let src = URL(fileURLWithPath: path)
            guard let source = CGImageSourceCreateWithURL(src as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            let base = src.deletingPathExtension().lastPathComponent
            let dest = SharedUtils.uniqueURL(in: src.deletingLastPathComponent(), baseName: base, ext: targetExt)
            let data = targetExt == "png" ? cgImage.pngData() : cgImage.jpegData(quality: 0.9)
            guard let data, (try? data.write(to: dest, options: .atomic)) != nil else { continue }
            outputs.append(dest)
        }
        if outputs.isEmpty {
            Dialogs.alert("没有可转换的图片", "请选择 PNG / JPG / HEIC 等图片文件。")
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(outputs)
            Toast.show("已转换 \(outputs.count) 张图片为 \(targetExt.uppercased())")
        }
    }

    private func setWallpaper(path: String) {
        var url = URL(fileURLWithPath: path)
        if path.isEmpty || !FileManager.default.fileExists(atPath: path) {
            guard let picked = Dialogs.chooseImage() else { return }
            url = picked
        }
        for screen in NSScreen.screens {
            try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        }
        Toast.show("已设为桌面壁纸")
    }

    private func trash(paths: [String]) {
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        let names = existing.prefix(3).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "、")
        let suffix = existing.count > 3 ? " 等 \(existing.count) 项" : ""
        guard Dialogs.confirm("彻底删除", "将直接删除「\(names)\(suffix)」，不经过废纸篓，此操作不可恢复。",
                              confirmTitle: "彻底删除", destructive: true) else { return }
        var failed = 0
        for path in existing {
            do { try FileManager.default.removeItem(atPath: path) } catch { failed += 1 }
        }
        if failed > 0 {
            Dialogs.error("有 \(failed) 项删除失败，可能没有权限（或文件已被锁定）。")
        } else {
            Toast.show("已彻底删除 \(existing.count) 项")
        }
    }

    private func setIcon(paths: [String]) {
        guard let imageURL = Dialogs.chooseImage() else { return }
        guard let image = NSImage(contentsOf: imageURL) else {
            Dialogs.error("无法读取所选图片")
            return
        }
        var done = 0
        for path in paths {
            if NSWorkspace.shared.setIcon(image, forFile: path, options: []) { done += 1 }
        }
        if done > 0 { Toast.show("已为 \(done) 项设置自定义图标") }
        else { Dialogs.error("设置图标失败") }
    }

    private func resetIcon(paths: [String]) {
        var done = 0
        for path in paths {
            if NSWorkspace.shared.setIcon(nil, forFile: path, options: []) { done += 1 }
        }
        Toast.show("已恢复 \(done) 项的默认图标")
    }

    private func toggleSystemHiddenFiles() {
        let readProcess = Process()
        readProcess.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        readProcess.arguments = ["read", "com.apple.finder", "AppleShowAllFiles"]
        let pipe = Pipe()
        readProcess.standardOutput = pipe
        readProcess.standardError = Pipe()
        var currentlyShown = false
        if (try? readProcess.run()) != nil {
            readProcess.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            currentlyShown = (value == "1" || value == "true" || value == "yes")
        }
        let newValue = currentlyShown ? "NO" : "YES"
        let writeProcess = Process()
        writeProcess.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        writeProcess.arguments = ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", newValue == "YES" ? "true" : "false"]
        try? writeProcess.run()
        writeProcess.waitUntilExit()
        let killProcess = Process()
        killProcess.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killProcess.arguments = ["Finder"]
        try? killProcess.run()
        killProcess.waitUntilExit()
        Toast.show(newValue == "YES" ? "已显示系统隐藏文件，访达将自动重启" : "已隐藏系统隐藏文件，访达将自动重启")
    }

    private func chooseFilesAndReveal() {
        let urls = Dialogs.chooseFiles(title: "选择文件(夹)…", allowsMultiple: true, directories: true)
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    // MARK: - 局域网传输

    private func ensureLanShareEnabled() {
        if !ConfigModel.shared.config.lanShare.enabled {
            ConfigModel.shared.mutate { $0.lanShare.enabled = true }
        }
    }

    private func shareToLan(paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        ensureLanShareEnabled()
        LanShareManager.shared.share(urls)
        LanShareWindowController.shared.show()
    }

    private func sendToLan(paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        ensureLanShareEnabled()
        LanShareManager.shared.prepareSend(paths: urls.map { $0.path })
        LanShareWindowController.shared.show()
    }
}