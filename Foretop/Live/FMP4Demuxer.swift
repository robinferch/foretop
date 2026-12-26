import AudioToolbox
import CoreMedia
import Foundation

/// Minimal fragmented-MP4 reader for go2rtc's MSE stream: one init segment, then one
/// `moof` + `mdat` per frame. Produces sample buffers for Apple's hardware decoders.
nonisolated struct FMP4Demuxer {
    enum Sample { case video(CMSampleBuffer, keyframe: Bool), audio(CMSampleBuffer) }

    private struct Track {
        var isVideo = false
        var timescale: Int32 = 90_000
        var format: CMFormatDescription?
        var defaultDuration: UInt32 = 0
        var defaultSize: UInt32 = 0
        var defaultFlags: UInt32 = 0
    }

    private var buffer = Data()
    private var tracks: [UInt32: Track] = [:]
    private var fragments: [Fragment] = []
    private var moofSize = 0

    private struct Fragment {
        var track: UInt32
        var decodeTime: UInt64
        var dataOffset: Int
        var samples: [(duration: UInt32, size: Int, flags: UInt32, offset: Int32)]
    }

    var videoFormat: CMFormatDescription? { tracks.values.first { $0.isVideo }?.format }
    var hasAudio: Bool { tracks.values.contains { !$0.isVideo && $0.format != nil } }

    /// Feeds bytes and returns every complete sample they contain.
    mutating func append(_ data: Data) -> [Sample] {
        buffer.append(data)
        var output: [Sample] = []
        var offset = 0
        buffer.withUnsafeBytes { bytes in
            while bytes.count - offset >= 8 {
                var size = Int(bytes.u32(offset))
                let type = bytes.fourCC(offset + 4)
                var header = 8
                if size == 1, bytes.count - offset >= 16 {
                    size = Int(clamping: bytes.u64(offset + 8))
                    header = 16
                }
                // A corrupt size would otherwise make us buffer forever.
                guard size >= header, size < 64 << 20 else { offset = bytes.count; break }
                guard bytes.count - offset >= size else { break }
                let body = (offset + header)..<(offset + size)
                switch type {
                case "moov": parseMovie(bytes, body)
                case "moof":
                    fragments = parseFragment(bytes, body)
                    moofSize = size
                case "mdat":
                    output += samples(bytes, body)
                    fragments = []
                default: break
                }
                offset += size
            }
        }
        if offset > 0 { buffer = Data(buffer.dropFirst(offset)) }
        return output
    }

    private static func boxes(_ bytes: UnsafeRawBufferPointer, _ range: Range<Int>, _ visit: (String, Range<Int>) -> Void) {
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            let size = Int(bytes.u32(offset))
            guard size >= 8, offset + size <= range.upperBound else { return }
            visit(bytes.fourCC(offset + 4), (offset + 8)..<(offset + size))
            offset += size
        }
    }

    // MARK: Init segment

    private mutating func parseMovie(_ bytes: UnsafeRawBufferPointer, _ range: Range<Int>) {
        var found: [UInt32: Track] = [:]
        var defaults: [(UInt32, UInt32, UInt32, UInt32)] = []
        Self.boxes(bytes, range) { type, body in
            if type == "trak" {
                var id: UInt32 = 0
                var track = Track()
                Self.boxes(bytes, body) { type, body in
                    if type == "tkhd" {
                        id = bytes.u32(body.lowerBound + (bytes[body.lowerBound] == 1 ? 20 : 12))
                    } else if type == "mdia" {
                        Self.boxes(bytes, body) { type, body in
                            if type == "mdhd" {
                                track.timescale = Int32(bitPattern: bytes.u32(body.lowerBound + (bytes[body.lowerBound] == 1 ? 20 : 12)))
                            } else if type == "hdlr" {
                                track.isVideo = bytes.fourCC(body.lowerBound + 8) == "vide"
                            } else if type == "minf" {
                                Self.boxes(bytes, body) { type, body in
                                    guard type == "stbl" else { return }
                                    Self.boxes(bytes, body) { type, body in
                                        if type == "stsd", body.count > 16 {
                                            track.format = Self.format(bytes, (body.lowerBound + 8)..<body.upperBound)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                found[id] = track
            } else if type == "mvex" {
                Self.boxes(bytes, body) { type, body in
                    if type == "trex", body.count >= 24 {
                        let at = body.lowerBound
                        defaults.append((bytes.u32(at + 4), bytes.u32(at + 12), bytes.u32(at + 16), bytes.u32(at + 20)))
                    }
                }
            }
        }
        for (id, duration, size, flags) in defaults {
            found[id]?.defaultDuration = duration
            found[id]?.defaultSize = size
            found[id]?.defaultFlags = flags
        }
        tracks = found
    }

    private static func format(_ bytes: UnsafeRawBufferPointer, _ range: Range<Int>) -> CMFormatDescription? {
        var result: CMFormatDescription?
        boxes(bytes, range) { type, body in
            switch type {
            case "avc1", "avc3", "hvc1", "hev1":
                guard body.count > 78 else { return }
                boxes(bytes, (body.lowerBound + 78)..<body.upperBound) { inner, body in
                    let config = Data(bytes[body])
                    if inner == "avcC" { result = h264(config) } else if inner == "hvcC" { result = hevc(config) }
                }
            case "mp4a", "Opus", "opus", "fLaC":
                guard body.count > 28 else { return }
                let channels = UInt32(bytes.u16(body.lowerBound + 16))
                let rate = Double(bytes.u32(body.lowerBound + 24) >> 16)
                boxes(bytes, (body.lowerBound + 28)..<body.upperBound) { inner, body in
                    result = audio(type: type, inner: inner, config: Data(bytes[body]), channels: channels, rate: rate) ?? result
                }
            default: break
            }
        }
        return result
    }

    private static func h264(_ config: Data) -> CMFormatDescription? {
        let config = [UInt8](config)
        guard config.count > 7 else { return nil }
        var sets: [[UInt8]] = []
        var at = 5
        for mask in [UInt8(0x1F), 0xFF] {
            guard at < config.count else { return nil }
            let count = Int(config[at] & mask)
            at += 1
            for _ in 0..<count {
                guard at + 2 <= config.count else { return nil }
                let size = Int(config[at]) << 8 | Int(config[at + 1])
                guard at + 2 + size <= config.count else { return nil }
                sets.append(Array(config[(at + 2)..<(at + 2 + size)]))
                at += 2 + size
            }
        }
        return withParameterSets(sets) { pointers, sizes, output in
            CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: Int32(config[4] & 3) + 1, formatDescriptionOut: output)
        }
    }

    private static func hevc(_ config: Data) -> CMFormatDescription? {
        let config = [UInt8](config)
        guard config.count > 23 else { return nil }
        var sets: [[UInt8]] = []
        var at = 23
        for _ in 0..<config[22] {
            guard at + 3 <= config.count else { return nil }
            let kind = config[at] & 0x3F
            let count = Int(config[at + 1]) << 8 | Int(config[at + 2])
            at += 3
            for _ in 0..<count {
                guard at + 2 <= config.count else { return nil }
                let size = Int(config[at]) << 8 | Int(config[at + 1])
                guard at + 2 + size <= config.count else { return nil }
                if (32...34).contains(kind) { sets.append(Array(config[(at + 2)..<(at + 2 + size)])) }
                at += 2 + size
            }
        }
        return withParameterSets(sets) { pointers, sizes, output in
            CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sizes,
                nalUnitHeaderLength: Int32(config[21] & 3) + 1, extensions: nil, formatDescriptionOut: output)
        }
    }

    private static func withParameterSets(_ sets: [[UInt8]], _ make: (UnsafePointer<UnsafePointer<UInt8>>, UnsafePointer<Int>, UnsafeMutablePointer<CMFormatDescription?>) -> OSStatus) -> CMFormatDescription? {
        guard sets.count >= 2 else { return nil }
        // One contiguous buffer keeps every pointer valid for the duration of the call.
        let joined = sets.flatMap(\.self)
        let sizes = sets.map(\.count)
        var format: CMFormatDescription?
        joined.withUnsafeBufferPointer { base in
            var offset = 0
            let pointers = sizes.map { size -> UnsafePointer<UInt8> in
                defer { offset += size }
                return base.baseAddress! + offset
            }
            _ = make(pointers, sizes, &format)
        }
        return format
    }

    private static func audio(type: String, inner: String, config: Data, channels: UInt32, rate: Double) -> CMFormatDescription? {
        var description = AudioStreamBasicDescription()
        description.mSampleRate = rate
        description.mChannelsPerFrame = max(channels, 1)
        var cookie = Data()
        switch (type, inner) {
        case ("mp4a", "esds"):
            description.mFormatID = kAudioFormatMPEG4AAC
            description.mFramesPerPacket = 1024
            cookie = config.dropFirst(4)
        case ("Opus", "dOps"), ("opus", "dOps"):
            description.mFormatID = kAudioFormatOpus
            description.mSampleRate = 48_000
            description.mFramesPerPacket = 960
        case ("fLaC", "dfLa"):
            description.mFormatID = kAudioFormatFLAC
            description.mBitsPerChannel = 0
            description.mFormatFlags = kAppleLosslessFormatFlag_16BitSourceData
            cookie = config
        default: return nil
        }
        var format: CMFormatDescription?
        _ = Data(cookie).withUnsafeBytes { bytes in
            CMAudioFormatDescriptionCreate(
                allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                magicCookieSize: bytes.count, magicCookie: bytes.isEmpty ? nil : bytes.baseAddress,
                extensions: nil, formatDescriptionOut: &format)
        }
        return format
    }

    // MARK: Fragments

    private func parseFragment(_ bytes: UnsafeRawBufferPointer, _ range: Range<Int>) -> [Fragment] {
        var result: [Fragment] = []
        Self.boxes(bytes, range) { type, body in
            guard type == "traf" else { return }
            var id: UInt32 = 0
            var duration: UInt32 = 0, size: UInt32 = 0, flags: UInt32 = 0
            var time: UInt64 = 0
            Self.boxes(bytes, body) { type, body in
                let head = bytes.u32(body.lowerBound)
                var at = body.lowerBound + 4
                func next() -> UInt32 {
                    defer { at += 4 }
                    return at + 4 <= body.upperBound ? bytes.u32(at) : 0
                }
                switch type {
                case "tfhd":
                    id = next()
                    let track = tracks[id]
                    duration = track?.defaultDuration ?? 0
                    size = track?.defaultSize ?? 0
                    flags = track?.defaultFlags ?? 0
                    if head & 0x01 != 0 { at += 8 }
                    if head & 0x02 != 0 { at += 4 }
                    if head & 0x08 != 0 { duration = next() }
                    if head & 0x10 != 0 { size = next() }
                    if head & 0x20 != 0 { flags = next() }
                case "tfdt":
                    time = head >> 24 == 1 ? bytes.u64(at) : UInt64(next())
                case "trun":
                    let count = Int(next())
                    guard count < 10_000 else { return }
                    let dataOffset = head & 0x01 != 0 ? Int(Int32(bitPattern: next())) : 0
                    let first = head & 0x04 != 0 ? next() : nil
                    var fragment = Fragment(track: id, decodeTime: time, dataOffset: dataOffset, samples: [])
                    for index in 0..<count {
                        let sampleDuration = head & 0x100 != 0 ? next() : duration
                        let sampleSize = head & 0x200 != 0 ? next() : size
                        var sampleFlags = head & 0x400 != 0 ? next() : flags
                        let offset = head & 0x800 != 0 ? Int32(bitPattern: next()) : 0
                        if index == 0, let first { sampleFlags = first }
                        fragment.samples.append((sampleDuration, Int(sampleSize), sampleFlags, offset))
                    }
                    result.append(fragment)
                default: break
                }
            }
        }
        return result
    }

    private func samples(_ bytes: UnsafeRawBufferPointer, _ range: Range<Int>) -> [Sample] {
        var output: [Sample] = []
        // trun offsets are relative to the start of the moof that precedes this mdat.
        let moofStart = range.lowerBound - 8 - moofSize
        for fragment in fragments {
            guard let track = tracks[fragment.track], let format = track.format else { continue }
            var at = fragment.dataOffset > 0 ? moofStart + fragment.dataOffset : range.lowerBound
            var time = fragment.decodeTime
            for sample in fragment.samples {
                guard sample.size > 0, at >= range.lowerBound, at + sample.size <= range.upperBound else { break }
                let payload = UnsafeRawBufferPointer(rebasing: bytes[at..<(at + sample.size)])
                let keyframe = sample.flags & 0x1_0000 == 0
                let timing = CMSampleTimingInfo(
                    duration: CMTime(value: Int64(sample.duration), timescale: track.timescale),
                    presentationTimeStamp: CMTime(value: Int64(time) + Int64(sample.offset), timescale: track.timescale),
                    decodeTimeStamp: .invalid)
                if let buffer = Self.sampleBuffer(payload, format: format, timing: timing, isVideo: track.isVideo, keyframe: keyframe) {
                    output.append(track.isVideo ? .video(buffer, keyframe: keyframe) : .audio(buffer))
                }
                at += sample.size
                time += UInt64(sample.duration)
            }
        }
        return output
    }

    private static func sampleBuffer(_ payload: UnsafeRawBufferPointer, format: CMFormatDescription, timing: CMSampleTimingInfo, isVideo: Bool, keyframe: Bool) -> CMSampleBuffer? {
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: payload.count, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: payload.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr,
              let block, CMBlockBufferReplaceDataBytes(with: payload.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: payload.count) == noErr
        else { return nil }
        var timing = timing
        var size = payload.count
        var buffer: CMSampleBuffer?
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                                        sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &buffer) == noErr, let buffer else { return nil }
        if isVideo, let list = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: true) as? [NSMutableDictionary], let first = list.first {
            // Live view: show each frame as soon as it's decoded instead of building up latency.
            first[kCMSampleAttachmentKey_DisplayImmediately] = true
            first[kCMSampleAttachmentKey_NotSync] = !keyframe
        }
        return buffer
    }
}

extension UnsafeRawBufferPointer {
    nonisolated fileprivate func u16(_ at: Int) -> UInt16 { at + 2 <= count ? UInt16(bigEndian: loadUnaligned(fromByteOffset: at, as: UInt16.self)) : 0 }
    nonisolated fileprivate func u32(_ at: Int) -> UInt32 { at + 4 <= count ? UInt32(bigEndian: loadUnaligned(fromByteOffset: at, as: UInt32.self)) : 0 }
    nonisolated fileprivate func u64(_ at: Int) -> UInt64 { at + 8 <= count ? UInt64(bigEndian: loadUnaligned(fromByteOffset: at, as: UInt64.self)) : 0 }
    nonisolated fileprivate func fourCC(_ at: Int) -> String { at + 4 <= count ? String(decoding: self[at..<(at + 4)], as: UTF8.self) : "" }
}
