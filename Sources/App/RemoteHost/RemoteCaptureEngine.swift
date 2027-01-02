import Foundation
import AppKit
import ScreenCaptureKit
import CoreMedia
import CoreVideo

struct RemoteDisplayDescriptor: Codable, Equatable, Identifiable {
    let id: UInt32
    let name: String
    let width: Int
    let height: Int
    let isMain: Bool
}

/// ScreenCaptureKit 屏幕采集 + VideoToolbox 编码驱动。
final class RemoteCaptureEngine: NSObject, SCStreamDelegate, SCStreamOutput {
    var onConfig: ((RemoteVideoConfigPayload) -> Void)?
    var onEncoded: ((Data, Bool, UInt64) -> Void)?
    var onError: ((String) -> Void)?

    private let sampleQueue = DispatchQueue(label: "com.snipright.remote.capture.samples", qos: .userInitiated)
    private let stateLock = NSLock()
    private var stream: SCStream?
    private var encoder: RemoteVideoEncoder?
    private var generation: UInt64 = 0
    private var currentDisplayID: CGDirectDisplayID = CGMainDisplayID()
    private var currentMode: RemoteStreamMode = .maxxing
    private var outputSize: (width: Int, height: Int) = (0, 0)
    private var running = false
    private var bitrateOverride: Int?

    var isRunning: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return running
    }

    var activeDisplayID: CGDirectDisplayID {
        stateLock.lock(); defer { stateLock.unlock() }
        return currentDisplayID
    }

    var activeSize: (width: Int, height: Int) {
        stateLock.lock(); defer { stateLock.unlock() }
        return outputSize
    }

    // MARK: - 启动 / 停止

    func start(displayID: CGDirectDisplayID?, config: RemoteHostConfig, mode: RemoteStreamMode, bitrateOverride: Int? = nil, completion: @escaping (Result<Void, Error>) -> Void) {
        stop()
        stateLock.lock()
        generation &+= 1
        let gen = generation
        currentMode = mode
        self.bitrateOverride = bitrateOverride
        stateLock.unlock()

        Task { [weak self] in
            guard let self else { return }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                self.beginStream(generation: gen, displays: content.displays, displayID: displayID, config: config, mode: mode, bitrateOverride: bitrateOverride, completion: completion)
            } catch {
                completion(.failure(error))
            }
        }
    }

    private func beginStream(generation gen: UInt64, displays: [SCDisplay], displayID: CGDirectDisplayID?, config: RemoteHostConfig, mode: RemoteStreamMode, bitrateOverride _: Int?, completion: @escaping (Result<Void, Error>) -> Void) {
        stateLock.lock()
        let stillCurrent = gen == generation
        let latestBitrateOverride = self.bitrateOverride
        stateLock.unlock()
        guard stillCurrent else { completion(.failure(RemoteHostError("已取消"))) ; return }
        guard !displays.isEmpty else {
            completion(.failure(RemoteHostError("没有可采集的显示器（请确认已授予「屏幕录制」权限）")))
            return
        }
        let wanted = displayID ?? CGMainDisplayID()
        let display = displays.first(where: { $0.displayID == wanted })
            ?? displays.first(where: { $0.displayID == CGMainDisplayID() })
            ?? displays[0]

        let nativeW = max(2, display.width)
        let nativeH = max(2, display.height)
        let scale = min(1.0, Double(config.maxDimension) / Double(max(nativeW, nativeH)))
        let width = max(2, Int((Double(nativeW) * scale).rounded() / 2) * 2)
        let height = max(2, Int((Double(nativeH) * scale).rounded() / 2) * 2)
        let fps = config.maxFrameRate
        let autoBitrate = RemoteVideoEncoder.bitrate(width: width, height: height, fps: fps, mode: mode)
        let bitrate = latestBitrateOverride ?? autoBitrate
        guard let encoder = RemoteVideoEncoder(width: width, height: height, fps: fps, codec: config.codec, bitrate: bitrate) else {
            completion(.failure(RemoteHostError("无法创建 \(config.codec == .hevc ? "HEVC" : "H.264") 视频编码器")))
            return
        }
        encoder.onConfig = { [weak self] payload in
            guard let self, self.isCurrent(generation: gen) else { return }
            self.onConfig?(payload)
        }
        encoder.onEncoded = { [weak self] data, keyframe, pts in
            guard let self, self.isCurrent(generation: gen) else { return }
            self.onEncoded?(data, keyframe, pts)
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let streamConfig = SCStreamConfiguration()
        streamConfig.width = width
        streamConfig.height = height
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        streamConfig.queueDepth = 5
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.showsCursor = config.showCursor
        streamConfig.scalesToFit = true
        streamConfig.capturesAudio = false
        streamConfig.captureResolution = .best

        let newStream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        do {
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        } catch {
            encoder.invalidate()
            completion(.failure(error))
            return
        }

        stateLock.lock()
        if gen != generation {
            stateLock.unlock()
            encoder.invalidate()
            completion(.failure(RemoteHostError("已取消")))
            return
        }
        self.stream = newStream
        self.encoder = encoder
        self.currentDisplayID = display.displayID
        self.outputSize = (width, height)
        stateLock.unlock()

        newStream.startCapture { [weak self] error in
            guard let self else { return }
            if let error {
                self.stateLock.lock()
                let wasCurrent = gen == self.generation
                let failedEncoder: RemoteVideoEncoder? = wasCurrent ? self.encoder : nil
                if wasCurrent {
                    self.stream = nil
                    self.encoder = nil
                    self.running = false
                }
                self.stateLock.unlock()
                if wasCurrent {
                    try? newStream.removeStreamOutput(self, type: .screen)
                    failedEncoder?.invalidate()
                    completion(.failure(error))
                }
                return
            }
            self.stateLock.lock()
            if gen == self.generation {
                self.running = true
            }
            self.stateLock.unlock()
            completion(.success(()))
        }
    }

    func stop() {
        stateLock.lock()
        generation &+= 1
        let oldStream = stream
        let oldEncoder = encoder
        stream = nil
        encoder = nil
        running = false
        outputSize = (0, 0)
        bitrateOverride = nil
        stateLock.unlock()
        oldEncoder?.invalidate()
        if let oldStream {
            // 让 SCStream 活到 stop 完成并移除 output，确保内部采集管线与像素缓冲随 stream 一起释放。
            oldStream.stopCapture { [self] _ in
                try? oldStream.removeStreamOutput(self, type: .screen)
            }
        }
    }

    func requestKeyframe() {
        stateLock.lock()
        let current = encoder
        stateLock.unlock()
        current?.requestKeyframe()
    }

    func updateMode(_ mode: RemoteStreamMode) {
        stateLock.lock()
        currentMode = mode
        let current = encoder
        let size = outputSize
        let override = bitrateOverride
        stateLock.unlock()
        guard let current, size.width > 0, size.height > 0 else { return }
        let bps = override ?? RemoteVideoEncoder.bitrate(width: size.width, height: size.height, fps: current.fps, mode: mode)
        current.updateBitrate(bps)
    }

    /// 控制端指定的码率上限（bps；nil 表示按分辨率/帧率/模式自动计算）。
    func setBitrateOverride(_ bps: Int?) {
        stateLock.lock()
        bitrateOverride = bps
        let current = encoder
        let size = outputSize
        let mode = currentMode
        stateLock.unlock()
        guard let current, size.width > 0, size.height > 0 else { return }
        let effective = bps ?? RemoteVideoEncoder.bitrate(width: size.width, height: size.height, fps: current.fps, mode: mode)
        current.updateBitrate(effective)
    }

    private func isCurrent(generation gen: UInt64) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return gen == generation
    }

    private func activeEncoder(for stream: SCStream) -> RemoteVideoEncoder? {
        stateLock.lock(); defer { stateLock.unlock() }
        guard self.stream === stream, running || encoder != nil else { return nil }
        return encoder
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        autoreleasepool {
            guard type == .screen, sampleBuffer.isValid else { return }
            if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let raw = attachments.first?[SCStreamFrameInfo.status] as? Int,
               let status = SCFrameStatus(rawValue: raw), status != .complete {
                return
            }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard let encoder = activeEncoder(for: stream) else { return }
            encoder.encode(pixelBuffer: pixelBuffer, presentationTime: pts)
        }
    }

    // MARK: - SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        stateLock.lock()
        let wasCurrent = (self.stream === stream)
        let stoppedEncoder: RemoteVideoEncoder? = wasCurrent ? encoder : nil
        if wasCurrent {
            self.stream = nil
            encoder = nil
            running = false
        }
        stateLock.unlock()
        guard wasCurrent else { return }
        try? stream.removeStreamOutput(self, type: .screen)
        stoppedEncoder?.invalidate()
        onError?("屏幕采集已停止：\(error.localizedDescription)")
    }

    // MARK: - 显示器列表

    static func listDisplays(completion: @escaping ([RemoteDisplayDescriptor]) -> Void) {
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
                completion([])
                return
            }
            let screens = NSScreen.screens
            let mainID = CGMainDisplayID()
            let list: [RemoteDisplayDescriptor] = content.displays.map { display in
                var name = "显示器 \(display.displayID)"
                if let screen = screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID }) {
                    if !screen.localizedName.isEmpty { name = screen.localizedName }
                }
                return RemoteDisplayDescriptor(id: display.displayID, name: name, width: display.width, height: display.height, isMain: display.displayID == mainID)
            }
            completion(list)
        }
    }
}

struct RemoteHostError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}