import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

/// Reads everything CleanEdit can find in an image: ImageIO properties (EXIF, TIFF, GPS, IPTC, PNG,
/// maker notes…) plus raw container data (XMP packets, C2PA / JUMBF, PNG text chunks, comments).
public enum ImageMetadataReader {
    /// Basic image facts every encoder writes (not identifying).
    static let trivialExif: Set<String> = ["ColorSpace", "PixelXDimension", "PixelYDimension", "ExifVersion", "FlashPixVersion", "ComponentsConfiguration"]
    static let trivialTIFF: Set<String> = ["Orientation", "XResolution", "YResolution", "ResolutionUnit"]
    static let deviceKeys: Set<String> = ["Make", "Model", "Software", "HostComputer", "LensMake", "LensModel", "BodySerialNumber", "LensSerialNumber", "CameraOwnerName", "Artist"]
    static let dateKeys: Set<String> = ["DateTime", "DateTimeOriginal", "DateTimeDigitized", "OffsetTime", "OffsetTimeOriginal", "OffsetTimeDigitized", "SubsecTimeOriginal", "DateCreated", "TimeCreated", "DigitalCreationDate", "DigitalCreationTime"]

    public static func read(url: URL) -> MetadataReport {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return MetadataReport(kind: "Photo", format: url.pathExtension.uppercased(), notes: ["Could not read the file."])
        }
        return read(data: data)
    }

    public static func read(data: Data) -> MetadataReport {
        var report = MetadataReport(kind: "Photo", format: "Image")
        report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "File size", value: ContainerScanner.byteString(data.count)))
        if let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) {
            if let t = CGImageSourceGetType(src) as String? {
                report.format = UTType(t)?.preferredFilenameExtension?.uppercased() ?? t
            }
            report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "Format", value: report.format))
            let count = CGImageSourceGetCount(src)
            if count > 1 { report.notes.append("This file holds \(count) images or frames. Only the first is kept when cleaning.") }
            if count > 0, let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] {
                addProperties(props, to: &report)
            }
        }
        let scan = ContainerScanner.scan(data)
        if !scan.structure.isEmpty {
            for s in scan.structure.prefix(60) {
                report.fields.append(MetadataField(group: "File structure", key: "Block", value: s))
            }
        }
        if scan.hasIPTCBlock { report.flags.insert(.iptc) }
        if let packet = scan.xmpPacket {
            report.flags.insert(.xmp)
            let pairs = ContainerScanner.xmpFields(packet)
            if pairs.isEmpty {
                report.fields.append(MetadataField(group: "XMP", key: "Packet", value: packet))
            }
            for (k, v) in pairs {
                report.fields.append(MetadataField(group: "XMP", key: k, value: v))
                classify(key: k, value: v, into: &report)
            }
            if AIHints.matches(packet) { report.flags.insert(.aiTags) }
        }
        if scan.hasC2PA {
            report.flags.insert(.contentCredentials)
            report.fields.append(MetadataField(group: "Content Credentials", key: "C2PA / JUMBF manifest", value: "Found (signed provenance data, often added by AI tools and some cameras)"))
        }
        for (k, v) in scan.textChunks {
            report.flags.insert(.pngText)
            report.fields.append(MetadataField(group: "PNG text chunks", key: k, value: v))
            if AIHints.isPromptKey(k) || AIHints.matches(v) || AIHints.matches(k) { report.flags.insert(.aiTags) }
        }
        for c in scan.comments {
            report.flags.insert(.comment)
            report.fields.append(MetadataField(group: "Comments", key: "Comment", value: c))
            if AIHints.matches(c) { report.flags.insert(.aiTags) }
        }
        return report
    }

    static func groupName(_ key: String) -> String {
        switch key {
        case "{Exif}": return "EXIF"
        case "{ExifAux}": return "EXIF (extra)"
        case "{GPS}": return "GPS"
        case "{TIFF}": return "TIFF"
        case "{IPTC}": return "IPTC"
        case "{PNG}": return "PNG"
        case "{JFIF}": return "JFIF"
        case "{MakerApple}": return "Maker notes (Apple)"
        case "{HEIF}", "{HEICS}": return "HEIF"
        default:
            if key.hasPrefix("{Maker") { return "Maker notes" }
            return key.trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
        }
    }

    static func addProperties(_ props: [String: Any], to report: inout MetadataReport) {
        for key in props.keys.sorted() {
            let value = props[key]!
            if let dict = value as? [String: Any] {
                let group = groupName(key)
                var nonTrivial = 0
                for (k, v) in flatten(dict) {
                    report.fields.append(MetadataField(group: group, key: k, value: v))
                    classify(key: k, value: v, into: &report)
                    switch key {
                    case "{Exif}": if !trivialExif.contains(k) { nonTrivial += 1 }
                    case "{TIFF}": if !trivialTIFF.contains(k) { nonTrivial += 1 }
                    default: nonTrivial += 1
                    }
                }
                guard nonTrivial > 0 else { continue }
                switch key {
                case "{GPS}": report.flags.insert(.gps)
                case "{Exif}", "{ExifAux}": report.flags.insert(.exif)
                case "{TIFF}": report.flags.insert(.tiff)
                case "{IPTC}": report.flags.insert(.iptc)
                case "{PNG}":
                    // Text keys that ImageIO surfaces from PNG chunks.
                    let textKeys: Set<String> = ["Author", "Comment", "Copyright", "CreationTime", "Description", "Software", "Title", "Disclaimer", "Warning", "Source"]
                    if dict.keys.contains(where: { textKeys.contains($0) }) { report.flags.insert(.pngText) }
                default:
                    if key.hasPrefix("{Maker") { report.flags.insert(.makerNotes) }
                }
            } else {
                report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: key, value: describe(value)))
            }
        }
    }

    static func classify(key: String, value: String, into report: inout MetadataReport) {
        let bare = key.components(separatedBy: ":").last ?? key
        if deviceKeys.contains(bare) || bare == "CreatorTool" { report.flags.insert(.device) }
        if dateKeys.contains(bare) || bare == "CreateDate" || bare == "DateTimeOriginal" { report.flags.insert(.captureDate) }
        if bare.hasPrefix("GPS") || bare == "Latitude" || bare == "Longitude" { report.flags.insert(.gps) }
        if bare == "UserComment" || bare == "ImageDescription" { report.flags.insert(.comment) }
        if AIHints.matches(value) || bare == "DigitalSourceType" && value.lowercased().contains("algorithmic") { report.flags.insert(.aiTags) }
    }

    static func flatten(_ dict: [String: Any], prefix: String = "") -> [(String, String)] {
        var out: [(String, String)] = []
        for k in dict.keys.sorted() {
            let name = prefix.isEmpty ? k : prefix + "." + k
            if let sub = dict[k] as? [String: Any] {
                out += flatten(sub, prefix: name)
            } else {
                out.append((name, describe(dict[k]!)))
            }
        }
        return out
    }

    static func describe(_ v: Any) -> String {
        switch v {
        case let s as String: return s
        case let d as Data: return "\(d.count) bytes of data"
        case let n as NSNumber: return n.stringValue
        case let a as [Any]: return a.map { describe($0) }.joined(separator: ", ")
        default: return String(describing: v)
        }
    }
}

public struct ImageCleanOptions: Codable, Hashable {
    public enum Format: String, Codable, CaseIterable, Identifiable {
        case sameAsSource, jpeg, heic, png
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .sameAsSource: return "Same as original"
            case .jpeg: return "JPEG"
            case .heic: return "HEIC"
            case .png: return "PNG"
            }
        }
    }

    public var format: Format = .sameAsSource
    /// 0.1 ... 1.0 for JPEG / HEIC.
    public var quality: Double = 0.92
    /// Bake the EXIF orientation into the pixels so the photo looks the same, then drop the tag.
    public var keepOrientation = true
    /// Write a single fresh capture date (now) instead of no date at all.
    public var setDateToNow = false

    public init() {}
}

public struct CleanedImage {
    public let data: Data
    public let fileExtension: String
    public let typeIdentifier: String
    public let width: Int
    public let height: Int
}

/// Re-encodes the pixels into a brand-new file with ImageIO. No source properties, XMP, ICC extras,
/// auxiliary images, PNG chunks or C2PA boxes are copied: only the decoded pixels go into the new file.
public enum ImageCleaner {
    public enum CleanError: LocalizedError {
        case unreadable, encodeFailed
        public var errorDescription: String? {
            switch self {
            case .unreadable: return "This image could not be read."
            case .encodeFailed: return "The cleaned image could not be written."
            }
        }
    }

    public static func clean(data: Data, options: ImageCleanOptions) throws -> CleanedImage {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0 else { throw CleanError.unreadable }
        let srcType = CGImageSourceGetType(src) as String?
        let image: CGImage
        if options.keepOrientation {
            let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]
            let w = (props?[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
            let h = (props?[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, max(w, h)),
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                image = cg
            } else if let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                image = cg
            } else { throw CleanError.unreadable }
        } else {
            guard let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw CleanError.unreadable }
            image = cg
        }
        return try encode(image, sourceType: srcType, options: options)
    }

    public static func resolvedFormat(_ format: ImageCleanOptions.Format, sourceType: String?) -> ImageCleanOptions.Format {
        guard format == .sameAsSource else { return format }
        guard let s = sourceType, let t = UTType(s) else { return .jpeg }
        if t.conforms(to: .png) { return .png }
        if t.conforms(to: .heic) || t.conforms(to: .heif) { return .heic }
        return .jpeg
    }

    public static func encode(_ image: CGImage, sourceType: String?, options: ImageCleanOptions) throws -> CleanedImage {
        let fresh = redraw(image) ?? image
        let first = resolvedFormat(options.format, sourceType: sourceType)
        for format in first == .jpeg ? [first] : [first, .jpeg] {
            let type: UTType = format == .png ? .png : (format == .heic ? .heic : .jpeg)
            let out = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil) else { continue }
            var props: [CFString: Any] = [:]
            if format != .png {
                props[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.1, options.quality))
            }
            if options.setDateToNow {
                let now = exifDate(Date())
                props[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: now, kCGImagePropertyExifDateTimeDigitized: now] as CFDictionary
                props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFDateTime: now] as CFDictionary
            }
            CGImageDestinationAddImage(dest, fresh, props as CFDictionary)
            if CGImageDestinationFinalize(dest), out.length > 0 {
                return CleanedImage(data: out as Data, fileExtension: format == .png ? "png" : (format == .heic ? "heic" : "jpg"),
                                    typeIdentifier: type.identifier, width: fresh.width, height: fresh.height)
            }
        }
        throw CleanError.encodeFailed
    }

    /// Draws the pixels into a new bitmap so nothing attached to the decoded image survives.
    static func redraw(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        let alpha = image.alphaInfo
        let hasAlpha = !(alpha == .none || alpha == .noneSkipLast || alpha == .noneSkipFirst)
        let info = hasAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        var spaces: [CGColorSpace] = []
        if let cs = image.colorSpace, cs.model == .rgb { spaces.append(cs) }
        if image.colorSpace?.isWideGamutRGB == true, let p3 = CGColorSpace(name: CGColorSpace.displayP3) { spaces.append(p3) }
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB) { spaces.append(srgb) }
        for cs in spaces {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: info) else { continue }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            if let out = ctx.makeImage() { return out }
        }
        return nil
    }

    public static func exifDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f.string(from: d)
    }
}
