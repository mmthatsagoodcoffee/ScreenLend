import Foundation
import VideoToolbox
import CoreVideo
import CoreMedia

final class HEVC444Encoder {
    private var session: VTCompressionSession?
    private let width: Int
    private let height: Int
    private let fps: Int
    private let bitrateBps: Int
    private let onEncodedFrame: (Data, Bool) -> Void
    private var frameIndex: Int64 = 0
    private let lock = NSLock()
    private var forceNextKeyFrame = true
    private(set) var usingHardware = false

    init(width: Int, height: Int, fps: Int, bitrateMbps: Int, onEncodedFrame: @escaping (Data, Bool) -> Void) {
        self.width = width
        self.height = height
        self.fps = fps
        self.bitrateBps = bitrateMbps * 1_000_000
        self.onEncodedFrame = onEncodedFrame
    }

    func start() throws {
        let srcAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height
        ]
        let encoderSpec: [CFString: Any] = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true
        ]

        var s: VTCompressionSession?
        let st = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(width),
            height: Int32(height),
            codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: encoderSpec as CFDictionary,
            imageBufferAttributes: srcAttrs as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &s
        )
        guard st == noErr, let session = s else {
            throw NSError(domain: "HEVC444Encoder", code: Int(st), userInfo: [NSLocalizedDescriptionKey: "VTCompressionSessionCreate failed (\(st))"])
        }

        // True HEVC RExt 4:4:4 hardware profile on Apple Silicon
        let profileStatus = VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ProfileLevel, value: "HEVC_Main444_AutoLevel" as CFString)
        guard profileStatus == noErr else {
            VTCompressionSessionInvalidate(session)
            throw NSError(domain: "HEVC444Encoder", code: Int(profileStatus), userInfo: [NSLocalizedDescriptionKey: "Failed to set HEVC_Main444_AutoLevel (\(profileStatus))"])
        }

        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, value: kCFBooleanTrue)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: fps * 10))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 10.0))
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrateBps))
        let maxBytesPerSec = Double(bitrateBps) / 4.0
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_DataRateLimits, value: [maxBytesPerSec, 1.0] as CFArray)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ColorPrimaries, value: kCVImageBufferColorPrimaries_ITU_R_709_2)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_TransferFunction, value: kCVImageBufferTransferFunction_ITU_R_709_2)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_YCbCrMatrix, value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)

        let prepStatus = VTCompressionSessionPrepareToEncodeFrames(session)
        guard prepStatus == noErr else {
            VTCompressionSessionInvalidate(session)
            throw NSError(domain: "HEVC444Encoder", code: Int(prepStatus), userInfo: [NSLocalizedDescriptionKey: "PrepareToEncodeFrames failed (\(prepStatus))"])
        }

        var hwVal: CFTypeRef?
        VTSessionCopyProperty(session, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, allocator: kCFAllocatorDefault, valueOut: &hwVal)
        self.usingHardware = (hwVal as? NSNumber)?.boolValue ?? false
        self.session = session
    }

    func requestKeyFrame() {
        lock.lock()
        forceNextKeyFrame = true
        lock.unlock()
    }

    func encode(pixelBuffer: CVPixelBuffer, forceKeyFrame: Bool = false) {
        guard let session = self.session else { return }

        lock.lock()
        let doKey = forceKeyFrame || forceNextKeyFrame
        if doKey { forceNextKeyFrame = false }
        let idx = frameIndex
        frameIndex += 1
        lock.unlock()

        let pts = CMTime(value: idx, timescale: CMTimeScale(fps))
        let dur = CMTime(value: 1, timescale: CMTimeScale(fps))
        let props: CFDictionary? = doKey ? ([kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary) : nil

        let encodeCallStatus = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: dur,
            frameProperties: props,
            infoFlagsOut: nil
        ) { [weak self] status, _, sampleBuffer in
            if status != noErr {
                fputs("[encoder] callback error: \(status)\n", stderr)
                return
            }
            guard let self = self, let sb = sampleBuffer else { return }
            self.handleEncodedSample(sb)
        }
        if encodeCallStatus != noErr {
            fputs("[encoder] VTCompressionSessionEncodeFrame error: \(encodeCallStatus)\n", stderr)
        }
    }

    private func handleEncodedSample(_ sampleBuffer: CMSampleBuffer) {
        var isKeyFrame = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyFrame = !notSync
        }

        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLen: Int = 0
        var dataPtr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLen, dataPointerOut: &dataPtr) == kCMBlockBufferNoErr,
              let basePtr = dataPtr else { return }

        let startCode: [UInt8] = [0x00, 0x00, 0x00, 0x01]
        var annexB = Data()
        annexB.reserveCapacity(totalLen + 256)

        var nalHeaderLen: Int32 = 4
        if let desc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var psCount: Int = 0
            CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(desc, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &psCount, nalUnitHeaderLengthOut: &nalHeaderLen)

            if isKeyFrame && psCount > 0 {
                for i in 0..<psCount {
                    var psPtr: UnsafePointer<UInt8>?
                    var psSize: Int = 0
                    let st = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(desc, parameterSetIndex: i, parameterSetPointerOut: &psPtr, parameterSetSizeOut: &psSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
                    if st == noErr, let p = psPtr, psSize > 0 {
                        annexB.append(contentsOf: startCode)
                        annexB.append(p, count: psSize)
                    }
                }
            }
        }

        let lenSize = Int(nalHeaderLen)
        var offset = 0
        let rawBytes = UnsafeRawPointer(basePtr)
        while offset + lenSize <= totalLen {
            var naluLen: Int = 0
            for b in 0..<lenSize {
                naluLen = (naluLen << 8) | Int(rawBytes.load(fromByteOffset: offset + b, as: UInt8.self))
            }
            offset += lenSize
            guard naluLen > 0, offset + naluLen <= totalLen else { break }
            annexB.append(contentsOf: startCode)
            annexB.append(rawBytes.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: naluLen)
            offset += naluLen
        }

        if !annexB.isEmpty {
            // Append an HEVC Access Unit Delimiter (NAL_AUD=35, pic_type=2) so FFmpeg's raw hevc
            // parser flushes this access unit immediately instead of waiting for the next frame.
            annexB.append(contentsOf: [0x00, 0x00, 0x00, 0x01, 0x46, 0x01, 0x50])
            onEncodedFrame(annexB, isKeyFrame)
        }
    }

    func stop() {
        if let s = session {
            VTCompressionSessionInvalidate(s)
            session = nil
        }
    }
}
