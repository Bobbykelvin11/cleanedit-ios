import XCTest
import ImageIO
import AVFoundation
@testable import CleanEditCore

final class ImageCleaningTests: XCTestCase {
    let sentinels = ["SENTINEL", "Sentinel", "c2pa", "jumb", "xmpmeta", "ns.adobe.com", "Stable Diffusion", "parameters", "KSampler"]

    func assertNoSentinels(_ data: Data, file: StaticString = #filePath, line: UInt = #line) {
        for s in sentinels {
            XCTAssertFalse(ContainerScanner.contains(data, s), "Cleaned file still contains \"\(s)\"", file: file, line: line)
        }
    }

    func properties(_ data: Data) -> [String: Any] {
        let src = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] ?? [:]
    }

    func testReaderFindsEverythingInDirtyJPEG() {
        let report = ImageMetadataReader.read(data: Fixtures.dirtyJPEG())
        XCTAssertEqual(report.format, "JPEG")
        for flag: MetadataFlag in [.gps, .device, .captureDate, .exif, .xmp, .contentCredentials, .comment, .aiTags] {
            XCTAssertTrue(report.flags.contains(flag), "missing \(flag)")
        }
        XCTAssertTrue(report.fields.contains { $0.group == "XMP" && $0.value.contains("trainedAlgorithmicMedia") })
        XCTAssertTrue(report.fields.contains { $0.group == "TIFF" && $0.value == "SentinelMake" })
    }

    func testJPEGCleanRemovesExifGpsXmpIptcC2PA() throws {
        let dirty = Fixtures.dirtyJPEG()
        let cleaned = try ImageCleaner.clean(data: dirty, options: ImageCleanOptions())
        XCTAssertEqual(cleaned.fileExtension, "jpg")
        assertNoSentinels(cleaned.data)
        let props = properties(cleaned.data)
        print("Cleaned JPEG properties: \(props)")
        print("Cleaned JPEG structure: \(ContainerScanner.scan(cleaned.data).structure)")
        XCTAssertNil(props[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil(props[kCGImagePropertyIPTCDictionary as String])
        let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        XCTAssertNil(exif[kCGImagePropertyExifUserComment as String])
        XCTAssertNil(exif[kCGImagePropertyExifLensModel as String])
        XCTAssertNil(exif[kCGImagePropertyExifDateTimeOriginal as String])
        let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        XCTAssertNil(tiff[kCGImagePropertyTIFFMake as String])
        XCTAssertNil(tiff[kCGImagePropertyTIFFSoftware as String])

        let after = ImageMetadataReader.read(data: cleaned.data)
        let bad: Set<MetadataFlag> = [.gps, .device, .captureDate, .exif, .tiff, .iptc, .xmp, .contentCredentials, .pngText, .aiTags, .comment, .makerNotes]
        XCTAssertTrue(after.flags.isDisjoint(with: bad), "left over: \(after.flags)")
        let scan = ContainerScanner.scan(cleaned.data)
        XCTAssertFalse(scan.hasXMP)
        XCTAssertFalse(scan.hasC2PA)
        XCTAssertFalse(scan.hasIPTCBlock)
        XCTAssertTrue(scan.comments.isEmpty)

        let cmp = CleanComparison(before: ImageMetadataReader.read(data: dirty), after: after)
        XCTAssertTrue(cmp.isClean)
        XCTAssertTrue(cmp.removed.contains(.gps))
        XCTAssertTrue(cmp.removed.contains(.contentCredentials))
    }

    func testPNGTextChunksAndC2PAAreDetectedAndRemoved() throws {
        let dirty = Fixtures.dirtyPNG()
        let before = ImageMetadataReader.read(data: dirty)
        XCTAssertTrue(before.flags.contains(.pngText))
        XCTAssertTrue(before.flags.contains(.aiTags))
        XCTAssertTrue(before.flags.contains(.contentCredentials))
        XCTAssertTrue(before.flags.contains(.xmp))
        XCTAssertTrue(before.fields.contains { $0.group == "PNG text chunks" && $0.key == "parameters" && $0.value.contains("Negative prompt") })

        let cleaned = try ImageCleaner.clean(data: dirty, options: ImageCleanOptions())
        XCTAssertEqual(cleaned.fileExtension, "png")
        assertNoSentinels(cleaned.data)
        let scan = ContainerScanner.scan(cleaned.data)
        XCTAssertTrue(scan.textChunks.isEmpty, "text chunks left: \(scan.textChunks.map { $0.key })")
        XCTAssertFalse(scan.structure.contains { $0.hasPrefix("tEXt") || $0.hasPrefix("iTXt") || $0.hasPrefix("zTXt") || $0.hasPrefix("caBX") })
        let after = ImageMetadataReader.read(data: cleaned.data)
        XCTAssertFalse(after.flags.contains(.pngText))
        XCTAssertFalse(after.flags.contains(.aiTags))
        XCTAssertFalse(after.flags.contains(.contentCredentials))
        XCTAssertFalse(after.flags.contains(.xmp))
    }

    func testFormatConversionToJPEGAndPNG() throws {
        var o = ImageCleanOptions()
        o.format = .jpeg
        let j = try ImageCleaner.clean(data: Fixtures.dirtyPNG(), options: o)
        XCTAssertEqual(j.fileExtension, "jpg")
        XCTAssertEqual(j.data.prefix(2), Data([0xFF, 0xD8]))
        assertNoSentinels(j.data)
        o.format = .png
        let p = try ImageCleaner.clean(data: Fixtures.dirtyJPEG(), options: o)
        XCTAssertEqual(p.fileExtension, "png")
        XCTAssertEqual(p.data.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        assertNoSentinels(p.data)
    }

    func testKeepOrientationBakesRotationIntoPixels() throws {
        let dirty = Fixtures.dirtyJPEG(width: 40, height: 20, orientation: 6)
        let kept = try ImageCleaner.clean(data: dirty, options: ImageCleanOptions())
        XCTAssertEqual(kept.width, 20)
        XCTAssertEqual(kept.height, 40)
        let o = (properties(kept.data)[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
        XCTAssertEqual(o, 1)

        var raw = ImageCleanOptions()
        raw.keepOrientation = false
        let notKept = try ImageCleaner.clean(data: dirty, options: raw)
        XCTAssertEqual(notKept.width, 40)
        XCTAssertEqual(notKept.height, 20)
    }

    func testSetDateToNowWritesOnlyAFreshDate() throws {
        var o = ImageCleanOptions()
        o.setDateToNow = true
        let cleaned = try ImageCleaner.clean(data: Fixtures.dirtyJPEG(), options: o)
        assertNoSentinels(cleaned.data)
        let exif = properties(cleaned.data)[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let date = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String
        XCTAssertNotNil(date)
        XCTAssertNotEqual(date, "2024:01:02 03:04:05")
        XCTAssertNil(properties(cleaned.data)[kCGImagePropertyGPSDictionary as String])
    }

    func testAIHints() {
        XCTAssertTrue(AIHints.matches("Steps: 20, Sampler: Euler a, CFG scale: 7"))
        XCTAssertTrue(AIHints.matches("http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia"))
        XCTAssertTrue(AIHints.matches("Created with Midjourney"))
        XCTAssertFalse(AIHints.matches("Canon EOS R5"))
        XCTAssertTrue(AIHints.isPromptKey("parameters"))
    }

    func testFormatResolution() {
        XCTAssertEqual(ImageCleaner.resolvedFormat(.sameAsSource, sourceType: "public.png"), .png)
        XCTAssertEqual(ImageCleaner.resolvedFormat(.sameAsSource, sourceType: "public.heic"), .heic)
        XCTAssertEqual(ImageCleaner.resolvedFormat(.sameAsSource, sourceType: "org.webmproject.webp"), .jpeg)
        XCTAssertEqual(ImageCleaner.resolvedFormat(.png, sourceType: "public.jpeg"), .png)
    }
}

final class VideoCleaningTests: XCTestCase {
    func tmp(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + name)
    }

    func testGeometryCropsAndRotates() {
        let land = VideoGeometry.compute(naturalSize: CGSize(width: 1920, height: 1080), transform: .identity, aspect: .portrait9x16)
        XCTAssertEqual(land.renderSize, CGSize(width: 608, height: 1080))
        let sq = VideoGeometry.compute(naturalSize: CGSize(width: 1920, height: 1080), transform: .identity, aspect: .square)
        XCTAssertEqual(sq.renderSize, CGSize(width: 1080, height: 1080))
        let rotated = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let port = VideoGeometry.compute(naturalSize: CGSize(width: 1920, height: 1080), transform: rotated, aspect: .original)
        XCTAssertEqual(port.renderSize, CGSize(width: 1080, height: 1920))
        let wide = VideoGeometry.compute(naturalSize: CGSize(width: 1920, height: 1080), transform: rotated, aspect: .landscape16x9)
        XCTAssertEqual(wide.renderSize, CGSize(width: 1080, height: 608))
    }

    func testVideoReaderFindsMetadata() async throws {
        let src = tmp("dirty.mov")
        try await Fixtures.dirtyVideo(at: src)
        let report = await VideoMetadataReader.read(url: src)
        XCTAssertTrue(report.flags.contains(.gps), "\(report.flags)")
        XCTAssertTrue(report.flags.contains(.device))
        XCTAssertTrue(report.flags.contains(.quickTime))
        XCTAssertTrue(report.flags.contains(.aiTags))
        XCTAssertTrue(report.fields.contains { $0.value.contains("SentinelMake") })
    }

    func testVideoCleanLeavesMetadataEmpty() async throws {
        let src = tmp("dirty.mov")
        let out = tmp("clean.mp4")
        try await Fixtures.dirtyVideo(at: src)
        try await VideoCleaner.clean(input: src, output: out, options: VideoCleanOptions())
        let asset = AVURLAsset(url: out)
        let meta = try await asset.load(.metadata)
        XCTAssertTrue(meta.isEmpty, "metadata left: \(meta.map { $0.identifier?.rawValue ?? "?" })")
        let common = try await asset.load(.commonMetadata)
        XCTAssertTrue(common.isEmpty)
        let metaTracks = try await asset.loadTracks(withMediaType: .metadata)
        XCTAssertTrue(metaTracks.isEmpty)
        for t in try await asset.load(.tracks) {
            let tm = try await t.load(.metadata)
            XCTAssertTrue(tm.isEmpty, "track metadata left: \(tm.map { $0.identifier?.rawValue ?? "?" })")
        }
        let data = try Data(contentsOf: out)
        for s in ["SENTINEL", "Sentinel", "ISO6709", "+06.5244", "Stable Diffusion"] {
            XCTAssertFalse(ContainerScanner.contains(data, s), "clean video still contains \(s)")
        }
        let after = await VideoMetadataReader.read(url: out)
        XCTAssertFalse(after.flags.contains(.gps))
        XCTAssertFalse(after.flags.contains(.device))
        XCTAssertFalse(after.flags.contains(.aiTags))
        XCTAssertFalse(after.flags.contains(.quickTime))
    }

    func testVideoTrimMuteAndCrop() async throws {
        let src = tmp("dirty.mov")
        let out = tmp("edit.mp4")
        try await Fixtures.dirtyVideo(at: src, frames: 40)
        var o = VideoCleanOptions()
        o.trimStart = 0.5
        o.trimEnd = 1.5
        o.mute = true
        o.aspect = .square
        try await VideoCleaner.clean(input: src, output: out, options: o)
        let asset = AVURLAsset(url: out)
        let d = try await asset.load(.duration).seconds
        XCTAssertEqual(d, 1.0, accuracy: 0.2)
        let v = try await asset.loadTracks(withMediaType: .video)
        let size = try await v[0].load(.naturalSize)
        XCTAssertEqual(abs(size.width), abs(size.height), accuracy: 2)
        let a = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(a.isEmpty)
        let meta = try await asset.load(.metadata)
        XCTAssertTrue(meta.isEmpty)
    }

    func testSetDateToNowAddsOnlyCreationDate() async throws {
        let src = tmp("dirty.mov")
        let out = tmp("dated.mp4")
        try await Fixtures.dirtyVideo(at: src)
        var o = VideoCleanOptions()
        o.setDateToNow = true
        try await VideoCleaner.clean(input: src, output: out, options: o)
        let data = try Data(contentsOf: out)
        XCTAssertFalse(ContainerScanner.contains(data, "Sentinel"))
        XCTAssertFalse(ContainerScanner.contains(data, "+06.5244"))
    }
}
