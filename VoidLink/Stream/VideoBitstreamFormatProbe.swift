//
//  VideoBitstreamFormatProbe.swift
//  VoidLink
//
//  Created by True砖家 on 2026/11/29.
//  Copyright © 2026 True砖家 on Bilibili. All rights reserved.
//


import Foundation
import CoreMedia

/// The stream layouts supported by the renderer's bi-planar output paths.
@objc final class VideoBitstreamFormat: NSObject {
    @objc let bitDepth: Int
    /// 1 means 4:2:0, 3 means 4:4:4 (the H.26x chroma_format_idc values).
    @objc let chromaFormat: Int
    /// nil means the format description supplies no range; preserve the user's fallback.
    @objc let fullRange: NSNumber?

    fileprivate init?(bitDepth: Int, chromaFormat: Int, fullRange: NSNumber? = nil) {
        guard [8, 10].contains(bitDepth), [1, 3].contains(chromaFormat) else { return nil }
        self.bitDepth = bitDepth
        self.chromaFormat = chromaFormat
        self.fullRange = fullRange
    }
}

/// Reads layout from compressed stream headers, without changing session negotiation.
@objc final class VideoBitstreamFormatProbe: NSObject {
    @objc(probeFormatDescription:)
    static func probe(_ description: CMFormatDescription) -> VideoBitstreamFormat? {
        guard let layout = probeLayout(description) else { return nil }
        // CoreMedia derives this extension from H.264/HEVC SPS VUI. Our AV1
        // format-description builder supplies it from sequence_header.color_range.
        // av1C alone contains no range flag; absence must not be interpreted as Full.
        let range = CMFormatDescriptionGetExtension(description,
            extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? NSNumber
        return VideoBitstreamFormat(bitDepth: layout.bitDepth, chromaFormat: layout.chromaFormat,
                                    fullRange: range)
    }

    private static func probeLayout(_ description: CMFormatDescription) -> VideoBitstreamFormat? {
        let codec = CMFormatDescriptionGetMediaSubType(description)
        if codec == kCMVideoCodecType_AV1 {
            let atoms = CMFormatDescriptionGetExtension(description,
                extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
            guard let record = atoms?["av1C"] as? Data else { return nil }
            return probeAV1Configuration(record)
        }
        guard codec == kCMVideoCodecType_H264 || codec == kCMVideoCodecType_HEVC else { return nil }
        var count = 0
        var pointer: UnsafePointer<UInt8>?
        var size = 0
        func read(_ index: Int) -> OSStatus {
            if codec == kCMVideoCodecType_HEVC {
                return CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(description,
                    parameterSetIndex: index, parameterSetPointerOut: &pointer,
                    parameterSetSizeOut: &size, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
            }
            return CMVideoFormatDescriptionGetH264ParameterSetAtIndex(description,
                parameterSetIndex: index, parameterSetPointerOut: &pointer,
                parameterSetSizeOut: &size, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
        }
        guard read(0) == noErr else { return nil }
        let parameterSetCount = count
        for index in 0..<parameterSetCount {
            guard read(index) == noErr, let pointer, size > 0 else { return nil }
            let type = codec == kCMVideoCodecType_HEVC ? (pointer[0] >> 1) & 0x3f : pointer[0] & 0x1f
            if type == (codec == kCMVideoCodecType_HEVC ? 33 : 7) {
                let data = Data(bytes: pointer, count: size)
                return codec == kCMVideoCodecType_HEVC ? probeHEVCSPS(data) : probeH264SPS(data)
            }
        }
        return nil
    }

    static func probeH264SPS(_ data: Data) -> VideoBitstreamFormat? {
        let bytes = [UInt8](data)
        guard bytes.count > 1, bytes[0] & 0x80 == 0, bytes[0] & 0x1f == 7,
              var bits = Bits(escaped: Array(bytes.dropFirst())) else { return nil }
        do {
            let profile = try bits.read(8)
            try bits.skip(16) // constraints and level_idc
            guard try bits.ue() <= 31 else { return nil }
            let extendedProfiles = [44, 83, 86, 100, 110, 118, 122, 128, 134, 135, 138, 139, 144, 244]
            guard extendedProfiles.contains(profile) else {
                guard [66, 77, 88].contains(profile) else { return nil }
                return VideoBitstreamFormat(bitDepth: 8, chromaFormat: 1)
            }
            let chroma = try bits.ue()
            guard chroma <= 3 else { return nil }
            if chroma == 3, try bits.read(1) != 0 { return nil } // separate colour planes
            let luma = try bits.ue()
            let chromaDepth = try bits.ue()
            guard luma == chromaDepth, luma <= 2 else { return nil }
            return VideoBitstreamFormat(bitDepth: 8 + luma, chromaFormat: chroma)
        } catch { return nil }
    }

    static func probeHEVCSPS(_ data: Data) -> VideoBitstreamFormat? {
        let bytes = [UInt8](data)
        guard bytes.count > 2, bytes[0] & 0x80 == 0, (bytes[0] >> 1) & 0x3f == 33,
              bytes[1] & 7 != 0, var bits = Bits(escaped: Array(bytes.dropFirst(2))) else { return nil }
        do {
            try bits.skip(4)
            let sublayers = try bits.read(3)
            guard sublayers <= 6 else { return nil }
            try bits.skip(1 + 96) // nesting flag and general profile_tier_level
            var profiles = [Int]()
            var levels = [Int]()
            for _ in 0..<sublayers {
                profiles.append(try bits.read(1))
                levels.append(try bits.read(1))
            }
            if sublayers > 0 { try bits.skip((8 - sublayers) * 2) }
            for index in 0..<sublayers {
                if profiles[index] != 0 { try bits.skip(88) }
                if levels[index] != 0 { try bits.skip(8) }
            }
            guard try bits.ue() <= 15 else { return nil }
            let chroma = try bits.ue()
            guard chroma <= 3 else { return nil }
            if chroma == 3, try bits.read(1) != 0 { return nil }
            guard try bits.ue() > 0, try bits.ue() > 0 else { return nil } // dimensions
            if try bits.read(1) != 0 {
                for _ in 0..<4 { _ = try bits.ue() } // conformance window
            }
            let luma = try bits.ue()
            let chromaDepth = try bits.ue()
            guard luma == chromaDepth, luma <= 2 else { return nil }
            return VideoBitstreamFormat(bitDepth: 8 + luma, chromaFormat: chroma)
        } catch { return nil }
    }

    /// Uses the existing FFmpeg-generated AV1CodecConfigurationRecord.
    static func probeAV1Configuration(_ data: Data) -> VideoBitstreamFormat? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0x81, bytes[1] >> 5 <= 2,
              bytes[2] & 0x30 == 0 else { return nil } // no twelve-bit or monochrome output
        let x = (bytes[2] >> 3) & 1
        let y = (bytes[2] >> 2) & 1
        guard x == y else { return nil } // renderer has no 4:2:2 path
        return VideoBitstreamFormat(bitDepth: bytes[2] & 0x40 != 0 ? 10 : 8,
                                    chromaFormat: x == 1 ? 1 : 3)
    }
}

private struct Bits {
    private let bytes: [UInt8]
    private var offset = 0
    private enum Failure: Error { case invalid }

    init?(escaped: [UInt8]) {
        var result = [UInt8]()
        var zeros = 0
        for (index, byte) in escaped.enumerated() {
            if zeros >= 2 && byte == 3 {
                guard index + 1 < escaped.count, escaped[index + 1] <= 3 else { return nil }
                zeros = 0
                continue
            }
            result.append(byte)
            zeros = byte == 0 ? zeros + 1 : 0
        }
        bytes = result
    }

    mutating func read(_ count: Int) throws -> Int {
        guard count >= 0, count <= 31, count <= bytes.count * 8 - offset else { throw Failure.invalid }
        var value = 0
        for _ in 0..<count {
            value = (value << 1) | Int((bytes[offset / 8] >> (7 - offset % 8)) & 1)
            offset += 1
        }
        return value
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, count <= bytes.count * 8 - offset else { throw Failure.invalid }
        offset += count
    }

    mutating func ue() throws -> Int {
        var zeros = 0
        while try read(1) == 0 {
            zeros += 1
            guard zeros <= 30 else { throw Failure.invalid }
        }
        return (1 << zeros) - 1 + (try read(zeros))
    }
}
