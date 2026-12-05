import Foundation
import ImageIO
import CoreGraphics
import AVFoundation
import UniformTypeIdentifiers

/// Builds test files that carry every kind of metadata CleanEdit must remove.
enum Fixtures {
    static let xmpPacket = """
    <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?><x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:Iptc4xmpExt="http://iptc.org/std/Iptc4xmpExt/2008-02-29/" xmp:CreatorTool="SENTINEL Generator"><Iptc4xmpExt:DigitalSourceType>http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia</Iptc4xmpExt:DigitalSourceType><dc:format>SENTINEL_XMP</dc:format></rdf:Description></rdf:RDF></x:xmpmeta><?xpacket end="w"?>
    """

    /// A tiny JUMBF superbox with a C2PA description box (enough for detection).
    static var jumbf: [UInt8] {
        var label = Array("c2pa".utf8); label.append(0)
        let jumdPayload: [UInt8] = Array(repeating: 0x11, count: 16) + [0x03] + label
        let jumd = be32(8 + jumdPayload.count) + Array("jumd".utf8) + jumdPayload
        let jumb = be32(8 + jumd.count) + Array("jumb".utf8) + jumd
        return jumb
    }

    static func be32(_ v: Int) -> [UInt8] { [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }

    static func pattern(width: Int, height: Int, alpha: Bool = false) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 1, green: 0.8, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 3))
        return ctx.makeImage()!
    }

    static func encode(_ image: CGImage, type: UTType, properties: [CFString: Any] = [:]) -> Data {
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(dest))
        return out as Data
    }

    /// JPEG with EXIF, TIFF (device), GPS, IPTC from ImageIO, plus injected XMP (APP1),
    /// C2PA JUMBF (APP11) and a COM comment.
    static func dirtyJPEG(width: Int = 40, height: Int = 20, orientation: Int = 1) -> Data {
        let props: [CFString: Any] = [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 6.5244, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 3.3792, kCGImagePropertyGPSLongitudeRef: "E",
            ] as CFDictionary,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifUserComment: "SENTINEL_EXIF_COMMENT",
                kCGImagePropertyExifLensModel: "SentinelLens",
                kCGImagePropertyExifDateTimeOriginal: "2024:01:02 03:04:05",
            ] as CFDictionary,
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "SentinelMake",
                kCGImagePropertyTIFFModel: "SentinelModel",
                kCGImagePropertyTIFFSoftware: "SentinelSoftware",
                kCGImagePropertyTIFFOrientation: orientation,
            ] as CFDictionary,
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCaptionAbstract: "SENTINEL_IPTC caption",
            ] as CFDictionary,
        ]
        var b = [UInt8](encode(pattern(width: width, height: height), type: .jpeg, properties: props))
        var inject: [UInt8] = []
        inject += segment(0xE1, Array("http://ns.adobe.com/xap/1.0/".utf8) + [0] + Array(xmpPacket.utf8))
        inject += segment(0xEB, Array("JP".utf8) + [0, 0, 0, 0, 0, 1] + jumbf)
        inject += segment(0xFE, Array("SENTINEL comment: made with Stable Diffusion".utf8))
        // Insert after the first segment (APP0/APP1) so decoders stay happy.
        let firstLen = Int(b[4]) << 8 | Int(b[5])
        b.insert(contentsOf: inject, at: 4 + firstLen)
        return Data(b)
    }

    static func segment(_ marker: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let len = payload.count + 2
        return [0xFF, marker, UInt8(len >> 8), UInt8(len & 0xFF)] + payload
    }

    /// PNG with Stable Diffusion / ComfyUI style text chunks, XMP iTXt and a C2PA caBX chunk.
    static func dirtyPNG() -> Data {
        var b = [UInt8](encode(pattern(width: 32, height: 24, alpha: true), type: .png))
        var chunks: [UInt8] = []
        chunks += pngChunk("tEXt", Array("parameters".utf8) + [0] + Array("SENTINEL a portrait of a cat\nNegative prompt: blurry\nSteps: 20, Sampler: Euler a, CFG scale: 7, Model: sdxl".utf8))
        chunks += pngChunk("tEXt", Array("prompt".utf8) + [0] + Array("{\"3\": {\"class_type\": \"KSampler\", \"SENTINEL\": 1}}".utf8))
        chunks += pngChunk("iTXt", Array("XML:com.adobe.xmp".utf8) + [0, 0, 0, 0, 0] + Array(xmpPacket.utf8))
        chunks += pngChunk("caBX", jumbf)
        b.insert(contentsOf: chunks, at: b.count - 12) // before IEND
        return Data(b)
    }

    static func pngChunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let t = Array(type.utf8)
        return be32(data.count) + t + data + be32(Int(crc32(t + data)))
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
            table[i] = c
        }
        var crc: UInt32 = 0xFFFFFFFF
        for b in bytes { crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFFFFFF
    }

    /// A 1-second H.264 .mov with location, make, software, title, description and creation date.
    static func dirtyVideo(at url: URL, width: Int = 160, height: Int = 120, frames: Int = 20) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        func item(_ id: AVMetadataIdentifier, _ v: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = v as NSString
            m.dataType = kCMMetadataBaseDataType_UTF8 as String
            return m
        }
        writer.metadata = [
            item(.quickTimeMetadataLocationISO6709, "+06.5244+003.3792/"),
            item(.quickTimeMetadataMake, "SentinelMake"),
            item(.quickTimeMetadataModel, "SentinelModel"),
            item(.quickTimeMetadataSoftware, "SentinelSoftware"),
            item(.quickTimeMetadataTitle, "SENTINEL_TITLE"),
            item(.quickTimeMetadataDescription, "SENTINEL made with Stable Diffusion"),
            item(.quickTimeMetadataCreationDate, "2024-01-02T03:04:05Z"),
        ]
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "fixture", code: 1) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let buffer = pb else { throw NSError(domain: "fixture", code: 2) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(30 + i * 8), CVPixelBufferGetBytesPerRow(buffer) * height)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 20))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? NSError(domain: "fixture", code: 3) }
    }
}
