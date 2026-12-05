import Foundation

/// Walks the raw bytes of an image file (JPEG segments, PNG chunks, generic search for HEIC/WebP/AVIF)
/// to find data that ImageIO does not report: XMP packets, C2PA / JUMBF boxes, PNG text chunks, comments.
public struct ContainerScan {
    public var structure: [String] = []
    public var xmpPacket: String?
    public var hasExifBlock = false
    public var hasIPTCBlock = false
    public var hasC2PA = false
    public var textChunks: [(key: String, value: String)] = []
    public var comments: [String] = []

    public var hasXMP: Bool { xmpPacket != nil }
}

public enum ContainerScanner {
    static let xmpNamespace = Array("http://ns.adobe.com/xap/1.0/\u{0}".utf8)
    static let xmpExtNamespace = Array("http://ns.adobe.com/xmp/extension/\u{0}".utf8)

    public static func scan(_ data: Data) -> ContainerScan {
        let b = [UInt8](data)
        var r = ContainerScan()
        if b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 {
            scanJPEG(b, into: &r)
        } else if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 {
            scanPNG(b, into: &r)
        } else if b.count >= 12, b[8] == 0x66, b[9] == 0x74, b[10] == 0x79, b[11] == 0x70 {
            // ISO-BMFF (HEIC / AVIF): list top-level boxes.
            for box in BoxWalker.boxes(in: b, from: 0, to: b.count) {
                r.structure.append("\(box.type) box (\(byteString(box.size)))")
            }
        } else if b.count >= 12, String(bytes: b[0..<4], encoding: .ascii) == "RIFF" {
            var i = 12
            while i + 8 <= b.count {
                let type = String(bytes: b[i..<i + 4], encoding: .ascii) ?? "????"
                let len = Int(b[i + 4]) | Int(b[i + 5]) << 8 | Int(b[i + 6]) << 16 | Int(b[i + 7]) << 24
                r.structure.append("\(type.trimmingCharacters(in: .whitespaces)) chunk (\(byteString(len)))")
                if type == "EXIF" { r.hasExifBlock = true }
                if type == "XMP ", i + 8 + len <= b.count {
                    r.xmpPacket = String(decoding: b[(i + 8)..<(i + 8 + len)], as: UTF8.self)
                }
                if type.uppercased() == "C2PA" { r.hasC2PA = true }
                i += 8 + len + (len & 1)
            }
        }
        // Generic search catches XMP / C2PA in any container (HEIC, AVIF, WebP, TIFF…).
        if r.xmpPacket == nil, let packet = findXMPPacket(data) { r.xmpPacket = packet }
        if !r.hasC2PA, contains(data, "jumb"), contains(data, "c2pa") { r.hasC2PA = true }
        return r
    }

    // MARK: JPEG

    static func scanJPEG(_ b: [UInt8], into r: inout ContainerScan) {
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { break }
            let marker = b[i + 1]
            if marker == 0xFF { i += 1; continue }
            if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) { i += 2; continue }
            if marker == 0xD9 { break }
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            let start = i + 4
            let end = min(b.count, i + 2 + len)
            guard len >= 2, start <= end else { break }
            let payload = Array(b[start..<end])
            let name = jpegName(marker, payload)
            r.structure.append("\(name) (\(byteString(len)))")
            switch marker {
            case 0xE1:
                if payload.starts(with: Array("Exif".utf8)) { r.hasExifBlock = true }
                if payload.starts(with: xmpNamespace) {
                    let text = String(decoding: payload[xmpNamespace.count...], as: UTF8.self)
                    r.xmpPacket = (r.xmpPacket ?? "") + text
                }
                if payload.starts(with: xmpExtNamespace) && r.xmpPacket == nil { r.xmpPacket = "(extended XMP)" }
            case 0xED:
                if payload.starts(with: Array("Photoshop 3.0".utf8)), photoshopHasIPTC(payload) { r.hasIPTCBlock = true }
            case 0xEB:
                if payload.starts(with: Array("JP".utf8)) || containsBytes(payload, Array("jumb".utf8)) { r.hasC2PA = true }
            case 0xFE:
                let c = String(decoding: payload, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
                if !c.isEmpty { r.comments.append(c) }
            default: break
            }
            if marker == 0xDA { break } // image data follows
            i = i + 2 + len
        }
    }

    /// True when a Photoshop APP13 block holds an IPTC-NAA record (8BIM resource 0x0404).
    /// Encoders often write APP13 with only resolution info, which is not IPTC.
    static func photoshopHasIPTC(_ p: [UInt8]) -> Bool {
        var i = 14 // "Photoshop 3.0\0"
        while i + 12 <= p.count {
            guard p[i] == 0x38, p[i + 1] == 0x42, p[i + 2] == 0x49, p[i + 3] == 0x4D else { return false } // "8BIM"
            let id = Int(p[i + 4]) << 8 | Int(p[i + 5])
            var j = i + 6
            let nameLen = Int(p[j])
            j += 1 + nameLen
            if (1 + nameLen) % 2 == 1 { j += 1 }
            guard j + 4 <= p.count else { return false }
            let size = Int(p[j]) << 24 | Int(p[j + 1]) << 16 | Int(p[j + 2]) << 8 | Int(p[j + 3])
            j += 4
            if id == 0x0404 && size > 0 { return true }
            i = j + size + (size % 2)
        }
        return false
    }

    static func jpegName(_ m: UInt8, _ p: [UInt8]) -> String {
        switch m {
        case 0xE0: return p.starts(with: Array("JFIF".utf8)) ? "APP0 JFIF" : "APP0"
        case 0xE1:
            if p.starts(with: Array("Exif".utf8)) { return "APP1 EXIF" }
            if p.starts(with: xmpNamespace) || p.starts(with: xmpExtNamespace) { return "APP1 XMP" }
            return "APP1"
        case 0xE2:
            if p.starts(with: Array("ICC_PROFILE".utf8)) { return "APP2 ICC color profile" }
            if p.starts(with: Array("MPF".utf8)) { return "APP2 MPF (extra images)" }
            return "APP2"
        case 0xEB: return "APP11 JUMBF (Content Credentials)"
        case 0xED: return "APP13 Photoshop / IPTC"
        case 0xEE: return "APP14 Adobe"
        case 0xFE: return "COM comment"
        case 0xDB: return "Quantization table"
        case 0xC4: return "Huffman table"
        case 0xC0, 0xC1, 0xC2: return "Frame header"
        case 0xDA: return "Image data"
        case 0xDD: return "Restart interval"
        default:
            if (0xE0...0xEF).contains(m) { return "APP\(m - 0xE0)" }
            return String(format: "Marker 0x%02X", m)
        }
    }

    // MARK: PNG

    static func scanPNG(_ b: [UInt8], into r: inout ContainerScan) {
        var i = 8
        while i + 8 <= b.count {
            let len = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let type = String(bytes: b[(i + 4)..<(i + 8)], encoding: .ascii) ?? "????"
            let start = i + 8
            let end = start + len
            guard len >= 0, end + 4 <= b.count else { break }
            let payload = Array(b[start..<end])
            r.structure.append("\(type) chunk (\(byteString(len)))")
            switch type {
            case "tEXt":
                let parts = payload.split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(decoding: parts.first ?? [], as: UTF8.self)
                let value = parts.count > 1 ? String(bytes: parts[1], encoding: .isoLatin1) ?? "" : ""
                r.textChunks.append((key, value))
            case "iTXt":
                if let (key, value) = parseITXt(payload) {
                    if key == "XML:com.adobe.xmp" { r.xmpPacket = value } else { r.textChunks.append((key, value)) }
                }
            case "zTXt":
                let parts = payload.split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(decoding: parts.first ?? [], as: UTF8.self)
                r.textChunks.append((key, "(compressed text, \(byteString(len)))"))
            case "eXIf": r.hasExifBlock = true
            case "caBX": r.hasC2PA = true
            case "IEND": return
            default: break
            }
            i = end + 4
        }
    }

    static func parseITXt(_ p: [UInt8]) -> (String, String)? {
        guard let k = p.firstIndex(of: 0), k + 2 < p.count else { return nil }
        let key = String(decoding: p[0..<k], as: UTF8.self)
        let compressed = p[k + 1] == 1
        var j = k + 3
        guard let langEnd = p[j...].firstIndex(of: 0) else { return nil }
        j = langEnd + 1
        guard j <= p.count, let tkEnd = p[j...].firstIndex(of: 0) else { return nil }
        j = tkEnd + 1
        if compressed { return (key, "(compressed text, \(byteString(p.count - j)))") }
        return (key, String(decoding: p[min(j, p.count)...], as: UTF8.self))
    }

    // MARK: Helpers

    public static func contains(_ data: Data, _ ascii: String) -> Bool {
        data.range(of: Data(ascii.utf8)) != nil
    }

    static func containsBytes(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        guard needle.count <= hay.count else { return false }
        for s in 0...(hay.count - needle.count) where hay[s] == needle[0] {
            if Array(hay[s..<(s + needle.count)]) == needle { return true }
        }
        return false
    }

    static func findXMPPacket(_ data: Data) -> String? {
        guard let s = data.range(of: Data("<x:xmpmeta".utf8)) else { return nil }
        let endTag = Data("</x:xmpmeta>".utf8)
        let limit = min(data.endIndex, s.lowerBound + 2_000_000)
        guard let e = data.range(of: endTag, in: s.lowerBound..<limit) else { return "(XMP packet)" }
        return String(decoding: data[s.lowerBound..<e.upperBound], as: UTF8.self)
    }

    /// Simple tag/attribute pairs from an XMP packet for display.
    public static func xmpFields(_ packet: String) -> [(String, String)] {
        var out: [(String, String)] = []
        let patterns = [
            #"<([A-Za-z][\w-]*:[\w-]+)>([^<]{1,2000})</"#,
            #"\s([A-Za-z][\w-]*:[\w-]+)="([^"]{1,2000})""#,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            let ns = packet as NSString
            for m in re.matches(in: packet, range: NSRange(location: 0, length: ns.length)) {
                let k = ns.substring(with: m.range(at: 1))
                let v = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if k.hasPrefix("xmlns:") || k == "rdf:about" || k.hasPrefix("x:") || v.isEmpty { continue }
                out.append((k, v))
            }
        }
        return out
    }

    public static func byteString(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1024 * 1024 { return String(format: "%.1f KB", Double(n) / 1024) }
        return String(format: "%.1f MB", Double(n) / 1_048_576)
    }
}

/// ISO-BMFF / QuickTime box (atom) walker.
public enum BoxWalker {
    public struct Box {
        public let type: String
        public let offset: Int
        public let size: Int
        public let headerSize: Int
    }

    static let containers: Set<String> = ["moov", "trak", "mdia", "minf", "udta", "meta", "ilst", "edts", "dinf", "iprp", "ipco"]

    public static func boxes(in b: [UInt8], from: Int, to: Int) -> [Box] {
        var out: [Box] = []
        var i = from
        while i + 8 <= to {
            var size = Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            let type = fourCC(b[(i + 4)..<(i + 8)])
            var header = 8
            if size == 1, i + 16 <= to {
                size = 0
                for k in 0..<8 { size = size << 8 | Int(b[i + 8 + k]) }
                header = 16
            } else if size == 0 {
                size = to - i
            }
            guard size >= header, i + size <= to else { break }
            out.append(Box(type: type, offset: i, size: size, headerSize: header))
            i += size
        }
        return out
    }

    static func fourCC(_ s: ArraySlice<UInt8>) -> String {
        String(s.map { c -> Character in
            if c == 0xA9 { return "©" }
            return (32...126).contains(c) ? Character(UnicodeScalar(c)) : "?"
        })
    }

    /// Lists boxes of a video file. Reads only box headers at the top level, then loads `moov`
    /// (small) to list the metadata atoms (udta / meta / ilst / keys) inside it.
    public static func describeMovie(at url: URL) -> (paths: [String], c2pa: Bool, udtaTags: [String]) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return ([], false, []) }
        defer { try? h.close() }
        let fileSize = (try? h.seekToEnd()).map { Int($0) } ?? 0
        var paths: [String] = []
        var udta: [String] = []
        var c2pa = false
        var offset = 0
        var guardCount = 0
        while offset + 8 <= fileSize, guardCount < 10_000 {
            guardCount += 1
            try? h.seek(toOffset: UInt64(offset))
            guard let head = try? h.read(upToCount: 16), head.count >= 8 else { break }
            let hb = [UInt8](head)
            var size = Int(hb[0]) << 24 | Int(hb[1]) << 16 | Int(hb[2]) << 8 | Int(hb[3])
            let type = fourCC(hb[4..<8])
            var header = 8
            if size == 1, hb.count >= 16 {
                size = 0
                for k in 0..<8 { size = size << 8 | Int(hb[8 + k]) }
                header = 16
            } else if size == 0 { size = fileSize - offset }
            guard size >= header else { break }
            paths.append("\(type) (\(ContainerScanner.byteString(size)))")
            if type == "uuid" || type == "C2PA" || type == "jumb" {
                try? h.seek(toOffset: UInt64(offset))
                if let d = try? h.read(upToCount: min(size, 4096)) {
                    if ContainerScanner.contains(d, "c2pa") || ContainerScanner.contains(d, "jumb") { c2pa = true }
                    // C2PA UUID d8fec3d6-1b0e-483c-9297-5828877ec481
                    if d.count >= header + 16, [UInt8](d[header..<(header + 4)]) == [0xD8, 0xFE, 0xC3, 0xD6] { c2pa = true }
                }
            }
            if (type == "moov" || type == "meta" || type == "udta"), size <= 64 * 1024 * 1024 {
                try? h.seek(toOffset: UInt64(offset))
                if let d = try? h.read(upToCount: size) {
                    let b = [UInt8](d)
                    walk(b, from: header, to: b.count, path: type, depth: 1, paths: &paths, udta: &udta)
                }
            }
            offset += size
        }
        return (paths, c2pa, udta)
    }

    static func walk(_ b: [UInt8], from: Int, to: Int, path: String, depth: Int, paths: inout [String], udta: inout [String]) {
        guard depth < 8 else { return }
        for box in boxes(in: b, from: from, to: to) {
            let p = path + "/" + box.type
            let inMeta = path.contains("udta") || path.contains("meta") || path.contains("ilst")
            if inMeta || box.type == "udta" || box.type == "meta" {
                paths.append("\(p) (\(ContainerScanner.byteString(box.size)))")
                if path.hasSuffix("udta") || path.hasSuffix("ilst") { udta.append(box.type) }
            }
            if containers.contains(box.type) {
                var start = box.offset + box.headerSize
                // `meta` is a full box in MP4 (4 bytes version/flags) but not in QuickTime.
                if box.type == "meta", start + 4 <= to, b[start] == 0, b[start + 1] == 0, b[start + 2] == 0, b[start + 3] == 0 { start += 4 }
                walk(b, from: start, to: box.offset + box.size, path: p, depth: depth + 1, paths: &paths, udta: &udta)
            }
        }
    }
}
