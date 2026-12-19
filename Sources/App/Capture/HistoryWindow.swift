import AppKit
import SwiftUI
import ImageIO

final class HistoryWindowController {
    static let shared = HistoryWindowController()
    private var window: NSWindow?
    private var hosting: NSHostingController<HistoryView>?

    private init() {}

    func show() {
        if window == nil {
            let controller = NSHostingController(rootView: HistoryView())
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 580),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable],
                             backing: .buffered, defer: false)
            w.title = "截图历史"
            w.contentViewController = controller
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("SnipRightHistoryWindow")
            w.center()
            window = w
            hosting = controller
        }
        Dialogs.activateApp()
        window?.makeKeyAndOrderFront(nil)
    }
}

final class HistoryModel: ObservableObject {
    @Published var items: [URL] = []
    private var observer: NSObjectProtocol?

    init() {
        reload()
        observer = NotificationCenter.default.addObserver(forName: .historyDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func reload() {
        items = HistoryStore.shared.items()
    }
}

struct HistoryView: View {
    @StateObject private var model = HistoryModel()

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("最近截图")
                    .font(.headline)
                Text("\(model.items.count) 张")
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    PinManager.shared.pinFromClipboard()
                } label: {
                    Label("贴图剪贴板图片", systemImage: "pin")
                }
                Button(role: .destructive) {
                    if Dialogs.confirm("清空历史记录", "将删除全部 \(model.items.count) 条历史截图，此操作不可恢复。", confirmTitle: "清空", destructive: true) {
                        HistoryStore.shared.clear()
                        model.reload()
                    }
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .disabled(model.items.isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if model.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 44))
                        .foregroundStyle(.tertiary)
                    Text("还没有截图历史")
                        .font(.title3)
                    Text("按 F1 开始截图，确认后的截图会自动保存在这里")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(model.items, id: \.self) { url in
                            HistoryCard(url: url) { model.reload() }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 680, minHeight: 480)
        .onAppear { model.reload() }
    }
}

struct HistoryCard: View {
    let url: URL
    let onDelete: () -> Void
    @State private var image: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(height: 138)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
            .onTapGesture(count: 2) { pin() }
            .help("双击贴到屏幕上")

            Text(displayName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(spacing: 6) {
                actionButton("复制", "doc.on.doc", action: copy)
                actionButton("贴图", "pin", action: pin)
                actionButton("保存", "square.and.arrow.down", action: save)
                actionButton("删除", "trash", action: {
                    HistoryStore.shared.remove(url)
                    onDelete()
                })
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.06)))
        .onAppear {
            if image == nil { image = NSImage(contentsOf: url) }
        }
    }

    private var displayName: String {
        url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "Snip_", with: "")
            .replacingOccurrences(of: "_", with: " ")
    }

    private func actionButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.caption2)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func loadCGImage() -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func copy() {
        guard let cg = loadCGImage() else { return }
        ImageClipboard.copy(cg)
        Toast.show("已复制到剪贴板")
    }

    private func pin() {
        guard let cg = loadCGImage() else { return }
        PinManager.shared.pin(cgImage: cg, screenRect: nil)
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = url.lastPathComponent.replacingOccurrences(of: "Snip_", with: "Snip_")
        if panel.runModal() == .OK, let dest = panel.url {
            do {
                try FileManager.default.copyItem(at: url, to: dest)
                Toast.show("已保存到 \(dest.path)")
            } catch {
                Dialogs.error("保存失败：\(error.localizedDescription)")
            }
        }
    }
}