import CoreMedia
import CoreVideo

/// Decodes MPEG-1 off the main thread. iOS has no decoder for the format Frigate uses for
/// Birdseye and for cameras that aren't in go2rtc.
actor MPEG1Decoder {
    struct Frame: @unchecked Sendable { let buffer: CMSampleBuffer }

    private final class Handle {
        let pointer: OpaquePointer
        init?() { guard let pointer = mpeg1_create() else { return nil }; self.pointer = pointer }
        deinit { mpeg1_destroy(pointer) }
    }

    private let handle = Handle()
    private var pool: CVPixelBufferPool?
    private var size = (width: 0, height: 0)
    private var format: CMVideoFormatDescription?

    func decode(_ data: Data) -> [Frame] {
        guard let stream = handle?.pointer else { return [] }
        data.withUnsafeBytes { bytes in
            if let base = bytes.bindMemory(to: UInt8.self).baseAddress { mpeg1_feed(stream, base, bytes.count) }
        }
        var frames: [Frame] = []
        var width: Int32 = 0, height: Int32 = 0
        while mpeg1_next(stream, &width, &height) != 0 {
            if let frame = frame(stream, Int(width), Int(height)) { frames.append(frame) }
        }
        return frames
    }

    private func frame(_ stream: OpaquePointer, _ width: Int, _ height: Int) -> Frame? {
        guard width > 1, height > 1 else { return nil }
        if pool == nil || size != (width, height) {
            size = (width, height)
            format = nil
            let attributes: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        }
        var pixels: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels) == kCVReturnSuccess, let pixels else { return nil }
        CVPixelBufferLockBaseAddress(pixels, [])
        if let luma = CVPixelBufferGetBaseAddressOfPlane(pixels, 0), let chroma = CVPixelBufferGetBaseAddressOfPlane(pixels, 1) {
            mpeg1_copy(stream, luma.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRowOfPlane(pixels, 0), chroma.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRowOfPlane(pixels, 1))
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        if format == nil { CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixels, formatDescriptionOut: &format) }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixels, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return nil }
        if let list = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] { list.first?[kCMSampleAttachmentKey_DisplayImmediately] = true }
        return Frame(buffer: sample)
    }
}
