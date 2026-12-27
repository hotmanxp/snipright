import Foundation
import VideoToolbox
import CoreMedia
import CoreVideo

/// 发给浏览器 `VideoDecoder.configure()` 所需的视频参数。
struct RemoteVideoConfigPayload {
    let codec: RemoteVideoCodec
    let codecString: String
    let description: Data
    let width: Int
    let height: Int
    let fps: Int
    let bitrate: Int
}

/// VideoToolbox 硬件编码器（H.264 / HEVC），低延迟实时模式，输出 AVCC/hvcC 长度前缀帧。
final class RemoteVideoEncoder {
    private let codec: RemoteVideoCodec
    let width: Int
    let height: Int
    let fps: Int
    private var session: VTCompressionSession?
    private let queue = DispatchQueue(label: "com.snipright.remote.encoder", qos: .userInitiated)
    private var configSent = false
    private var forceKeyframe = true
    private var bitrate: Int
    private var isInvalidated = false

    /// 编码器输出参数（首帧前生成一次，或分辨率变化后重新生成）。
    var onConfig: ((RemoteVideoConfigPayload) -> Void)?
    /// 输出一帧：负载（AVCC 长度前缀 NALU）、是否关键帧、显示时间戳（微秒）。
    var onEncoded: ((Data, Bool, UInt64) -> Void)?
    var onError: ((String) -> Void)?

    static func bitrate(width: Int, height: Int, fps: Int, mode: RemoteStreamMode) -> Int {
        let pixels = Double(max(1, width * height))
        let factor = mode == .maxxing ? 0.11 : 0.045
        let minBps: Double = mode == .maxxing ? 2_000_000 : 800_000
        let maxBps: Double = mode == .maxxing ? 40_000_000 : 12_000_000
        return Int(min(max(pixels * Double(fps) * factor, minBps), maxBps))
    }

    init?(width: Int, height: Int, fps: Int, codec: RemoteVideoCodec, bitrate: Int) {
        self.width = width
        self.height = height
        self.fps = fps
        self.codec = codec
        self.bitrate = bitrate

        let codecType: CMVideoCodecType = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let attempts: [[CFString: Any]] = [
            [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
                kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
            ],
            [
                kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true,
            ],
            [:],
        ]
        var created: VTCompressionSession?
        var lastStatus: OSStatus = -1
        for spec in attempts {
            var candidate: VTCompressionSession?
            lastStatus = VTCompressionSessionCreate(
                allocator: kCFAllocatorDefault,
                width: Int32(width),
                height: Int32(height),
                codecType: codecType,
                encoderSpecification: spec as CFDictionary,
                imageBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
                ] as CFDictionary,
                compressedDataAllocator: kCFAllocatorDefault,
                outputCallback: Self.outputCallback,
                refcon: refcon,
                compressionSessionOut: &candidate
            )
            if lastStatus == noErr, let candidate {
                created = candidate
                // 尝试开启低延迟码控（部分编码器 / 系统版本不支持时忽略失败）
                VTSessionSetProperty(candidate, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
                break
            }
        }
        guard let session = created, lastStatus == noErr else {
            NSLog("SnipRight RemoteHost: 创建 VTCompressionSession 失败 status=\(lastStatus)")
            return nil
        }
        self.session = session
        configureSession(session)
    }

    private func configureSession(_ session: VTCompressionSession) {
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrate))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps * 2))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 2))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue)
        if codec == .hevc {
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        } else {
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    func encode(pixelBuffer: CVPixelBuffer, presentationTime: CMTime) {
        queue.async { [weak self] in
            guard let self, !self.isInvalidated, let session = self.session else { return }
            var frameProperties: CFDictionary?
            if self.forceKeyframe {
                frameProperties = [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary
                self.forceKeyframe = false
            }
            let status = VTCompressionSessionEncodeFrame(
                session,
                imageBuffer: pixelBuffer,
                presentationTimeStamp: presentationTime,
                duration: .invalid,
                frameProperties: frameProperties,
                sourceFrameRefcon: nil,
                infoFlagsOut: nil
            )
            if status != noErr {
                self.forceKeyframe = true
            }
        }
    }

    func requestKeyframe() {
        queue.async { [weak self] in
            guard let self, !self.isInvalidated else { return }
            self.forceKeyframe = true
        }
    }

    func updateBitrate(_ bps: Int) {
        queue.async { [weak self] in
            guard let self, !self.isInvalidated, let session = self.session else { return }
            self.bitrate = bps
            VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bps))
        }
    }

    /// 停采时同步排空并销毁 VTCompressionSession。
    ///
    /// 必须等 `CompleteFrames` 把在途帧全部输出、再 `Invalidate` 之后才能释放编码器：
    /// VT 的 outputCallback 用未持有（unretained）的 refcon 回调，之前异步 invalidate
    /// 时编码器可能先被释放，回调落到悬空指针上会直接 SIGSEGV；同时未确定性销毁的
    /// VT 会话会一直占着内部像素缓冲（之前观察到的 128MB + 51.9MB 脏页）。
    func invalidate() {
        queue.sync {
            guard !isInvalidated else { return }
            isInvalidated = true
            if let session {
                VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
                VTCompressionSessionInvalidate(session)
                self.session = nil
            }
            onConfig = nil
            onEncoded = nil
            onError = nil
        }
    }

    private static let outputCallback: VTCompressionOutputCallback = { refcon, _, status, _, sampleBuffer in
        guard status == noErr, let sampleBuffer, let refcon else { return }
        let encoder = Unmanaged<RemoteVideoEncoder>.fromOpaque(refcon).takeUnretainedValue()
        encoder.handleOutput(sampleBuffer)
    }

    private func handleOutput(_ sampleBuffer: CMSampleBuffer) {
        queue.async { [weak self] in
            self?.emitEncoded(sampleBuffer)
        }
    }

    private func emitEncoded(_ sampleBuffer: CMSampleBuffer) {
        guard !isInvalidated, let format = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        var isKeyframe = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyframe = !notSync
        }
        if !configSent {
            if let payload = Self.makeConfig(format: format, codec: codec, width: width, height: height, fps: fps, bitrate: bitrate) {
                configSent = true
                onConfig?(payload)
            }
        }
        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        let status = CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLength, dataPointerOut: &dataPointer)
        guard status == kCMBlockBufferNoErr, let dataPointer, totalLength > 0 else { return }
        let payload = Data(bytes: dataPointer, count: totalLength)
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let seconds = CMTimeGetSeconds(pts)
        let micros = seconds.isFinite && seconds > 0 ? UInt64(seconds * 1_000_000) : DispatchTime.now().uptimeNanoseconds / 1000
        onEncoded?(payload, isKeyframe, micros)
    }

    // MARK: - 构造 avcC / hvcC 与 codec 字符串

    static func makeConfig(format: CMFormatDescription, codec: RemoteVideoCodec, width: Int, height: Int, fps: Int, bitrate: Int) -> RemoteVideoConfigPayload? {
        switch codec {
        case .h264:
            return makeH264Config(format: format, width: width, height: height, fps: fps, bitrate: bitrate)
        case .hevc:
            return makeHEVCConfig(format: format, width: width, height: height, fps: fps, bitrate: bitrate)
        }
    }

    private static func makeH264Config(format: CMFormatDescription, width: Int, height: Int, fps: Int, bitrate: Int) -> RemoteVideoConfigPayload? {
        var count = 0
        var nalLength: Int32 = 4
        let probe = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: &nalLength)
        guard probe == noErr, count >= 2, nalLength == 4 else { return nil }
        var sets: [Data] = []
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let pointer, size > 0 else { return nil }
            sets.append(Data(bytes: pointer, count: size))
        }
        let sps = sets[0]
        guard sps.count >= 4 else { return nil }
        var record = Data()
        record.append(0x01)                         // configurationVersion
        record.append(sps[1])                       // AVCProfileIndication
        record.append(sps[2])                       // profile_compatibility
        record.append(sps[3])                       // AVCLevelIndication
        record.append(0xFF)                         // lengthSizeMinusOne = 3
        record.append(0xE1)                         // numOfSequenceParameterSets = 1
        record.append(UInt8((sps.count >> 8) & 0xFF))
        record.append(UInt8(sps.count & 0xFF))
        record.append(sps)
        let ppsSets = Array(sets.dropFirst())
        record.append(UInt8(min(ppsSets.count, 255)))
        for pps in ppsSets {
            record.append(UInt8((pps.count >> 8) & 0xFF))
            record.append(UInt8(pps.count & 0xFF))
            record.append(pps)
        }
        let codecString = String(format: "avc1.%02X%02X%02X", sps[1], sps[2], sps[3])
        return RemoteVideoConfigPayload(codec: .h264, codecString: codecString, description: record, width: width, height: height, fps: fps, bitrate: bitrate)
    }

    private static func makeHEVCConfig(format: CMFormatDescription, width: Int, height: Int, fps: Int, bitrate: Int) -> RemoteVideoConfigPayload? {
        var count = 0
        let probe = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        guard probe == noErr, count >= 3 else { return nil }
        var vps: Data?, sps: Data?, pps: Data?
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            guard status == noErr, let pointer, size >= 2 else { continue }
            let data = Data(bytes: pointer, count: size)
            let nalType = (data[0] >> 1) & 0x3F
            switch nalType {
            case 32: vps = data
            case 33: sps = data
            case 34: pps = data
            default: break
            }
        }
        guard let vps, let sps, let pps, sps.count >= 14 else { return nil }
        let b2 = sps[2]
        let profileSpace = (b2 >> 6) & 0x03
        let tierFlag = (b2 >> 5) & 0x01
        let profileIdc = b2 & 0x1F
        let compat: UInt32 = (UInt32(sps[3]) << 24) | (UInt32(sps[4]) << 16) | (UInt32(sps[5]) << 8) | UInt32(sps[6])
        let constraint = Array(sps[7..<13])
        let levelIdc = sps[13]

        var record = Data()
        record.append(0x01) // configurationVersion
        record.append((profileSpace << 6) | (tierFlag << 5) | (profileIdc & 0x1F))
        record.append(UInt8((compat >> 24) & 0xFF))
        record.append(UInt8((compat >> 16) & 0xFF))
        record.append(UInt8((compat >> 8) & 0xFF))
        record.append(UInt8(compat & 0xFF))
        record.append(contentsOf: constraint)
        record.append(levelIdc)
        record.append(0xF0); record.append(0x00) // min_spatial_segmentation_idc = 0
        record.append(0xFC)                      // parallelismType = 0
        record.append(0xFD)                      // chromaFormat = 1 (4:2:0)
        record.append(0xF8)                      // bitDepthLumaMinus8 = 0
        record.append(0xF8)                      // bitDepthChromaMinus8 = 0
        record.append(0x00); record.append(0x00) // avgFrameRate = 0
        record.append(0x0F)                      // constantFrameRate=0, numTemporalLayers=1, temporalIdNested=1, lengthSizeMinusOne=3
        record.append(0x03)                      // numOfArrays = 3
        let arrays: [(UInt8, Data)] = [(32, vps), (33, sps), (34, pps)]
        for (nalType, data) in arrays {
            record.append(0x80 | (nalType & 0x3F)) // array_completeness = 1
            record.append(0x00); record.append(0x01) // numNalus = 1
            record.append(UInt8((data.count >> 8) & 0xFF))
            record.append(UInt8(data.count & 0xFF))
            record.append(data)
        }

        // HEVC codec 字符串（hvc1.<space><profile>.<compat>.<tier><level>.<constraint>）
        let reversedCompat = reverseBits32(compat)
        let spacePrefix = ["", "A", "B", "C"][Int(profileSpace)]
        let compatHex = String(reversedCompat, radix: 16, uppercase: true)
        var lastNonZero = constraint.count - 1
        while lastNonZero >= 0 && constraint[lastNonZero] == 0 { lastNonZero -= 1 }
        let constraintHex = lastNonZero >= 0 ? constraint[0...lastNonZero].map { String(format: "%02X", $0) }.joined() : "B0"
        let codecString = "hvc1.\(spacePrefix)\(profileIdc).\(compatHex).\(tierFlag == 1 ? "H" : "L")\(levelIdc).\(constraintHex)"
        return RemoteVideoConfigPayload(codec: .hevc, codecString: codecString, description: record, width: width, height: height, fps: fps, bitrate: bitrate)
    }

    private static func reverseBits32(_ value: UInt32) -> UInt32 {
        var x = value
        var result: UInt32 = 0
        for _ in 0..<32 {
            result = (result << 1) | (x & 1)
            x >>= 1
        }
        return result
    }
}