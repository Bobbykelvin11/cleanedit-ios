import Foundation

/// Kinds of hidden data CleanEdit looks for. Used for the "found" chips and the before/after report.
public enum MetadataFlag: String, CaseIterable, Codable, Hashable, Comparable {
    case gps, device, captureDate, exif, tiff, makerNotes, iptc, xmp, contentCredentials, pngText, aiTags, comment, quickTime, metadataTrack

    public var title: String {
        switch self {
        case .gps: return "Location (GPS)"
        case .device: return "Camera, device and software"
        case .captureDate: return "Capture date"
        case .exif: return "EXIF camera data"
        case .tiff: return "TIFF tags"
        case .makerNotes: return "Maker notes"
        case .iptc: return "IPTC captions and credits"
        case .xmp: return "XMP data"
        case .contentCredentials: return "Content Credentials (C2PA)"
        case .pngText: return "PNG text chunks"
        case .aiTags: return "AI generator tags or prompt"
        case .comment: return "Comments"
        case .quickTime: return "QuickTime / MP4 metadata"
        case .metadataTrack: return "Timed metadata track"
        }
    }

    public var symbol: String {
        switch self {
        case .gps: return "location.fill"
        case .device: return "camera.fill"
        case .captureDate: return "calendar"
        case .exif, .tiff, .makerNotes: return "doc.text.magnifyingglass"
        case .iptc: return "text.quote"
        case .xmp: return "chevron.left.forwardslash.chevron.right"
        case .contentCredentials: return "checkmark.seal.fill"
        case .pngText: return "text.alignleft"
        case .aiTags: return "sparkles"
        case .comment: return "text.bubble"
        case .quickTime, .metadataTrack: return "film"
        }
    }

    public static func < (a: MetadataFlag, b: MetadataFlag) -> Bool {
        (allCases.firstIndex(of: a) ?? 0) < (allCases.firstIndex(of: b) ?? 0)
    }
}

public struct MetadataField: Codable, Hashable, Identifiable {
    public var id: String { group + "|" + key + "|" + value }
    public let group: String
    public let key: String
    public let value: String

    public init(group: String, key: String, value: String) {
        self.group = group
        self.key = key
        self.value = value.count > 4000 ? String(value.prefix(4000)) + "…" : value
    }
}

public struct MetadataReport: Codable, Hashable {
    public var kind: String
    public var format: String
    public var fields: [MetadataField]
    public var flags: Set<MetadataFlag>
    public var notes: [String]

    public init(kind: String, format: String, fields: [MetadataField] = [], flags: Set<MetadataFlag> = [], notes: [String] = []) {
        self.kind = kind
        self.format = format
        self.fields = fields
        self.flags = flags
        self.notes = notes
    }

    /// Group names in first-seen order.
    public var groups: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for f in fields where !seen.contains(f.group) {
            seen.insert(f.group)
            out.append(f.group)
        }
        return out
    }

    public func fields(in group: String) -> [MetadataField] { fields.filter { $0.group == group } }

    public var sortedFlags: [MetadataFlag] { flags.sorted() }

    /// Fields that describe hidden data (everything except basic file facts like size and format).
    public var hiddenFieldCount: Int { fields.filter { $0.group != MetadataReport.fileGroup }.count }

    public static let fileGroup = "File"
}

/// Before/after comparison shown after a Clean Export.
public struct CleanComparison: Codable, Hashable {
    public let removed: [MetadataFlag]
    public let remaining: [MetadataFlag]
    public let beforeFieldCount: Int
    public let afterFieldCount: Int
    public let dateSetToNow: Bool

    public init(before: MetadataReport, after: MetadataReport, dateSetToNow: Bool = false) {
        var afterFlags = after.flags
        if dateSetToNow { afterFlags.remove(.captureDate); afterFlags.remove(.exif); afterFlags.remove(.tiff) }
        removed = before.flags.subtracting(afterFlags).sorted()
        remaining = afterFlags.sorted()
        beforeFieldCount = before.hiddenFieldCount
        afterFieldCount = after.hiddenFieldCount
        self.dateSetToNow = dateSetToNow
    }

    public var isClean: Bool { remaining.isEmpty }
}

/// Spots AI-generator traces in metadata text (prompts, generator names, IPTC digital source type).
public enum AIHints {
    static let needles = [
        "stable diffusion", "stablediffusion", "comfyui", "automatic1111", "negative prompt", "sampler:", "cfg scale",
        "midjourney", "dall-e", "dall·e", "dalle", "openai", "chatgpt", "firefly", "trainedalgorithmicmedia",
        "algorithmicmedia", "novelai", "leonardo.ai", "invokeai", "fooocus", "sdxl", "flux.1", "flux-dev", "flux-schnell",
        "imagen", "google gemini", "grok imagine", "ideogram", "runwayml", "openai sora", "made with ai",
        "ai generated", "ai-generated", "generative ai", "c2pa",
    ]
    static let promptKeys: Set<String> = ["parameters", "prompt", "workflow", "negative_prompt", "sd-metadata", "invokeai_metadata", "dream", "generation_data", "comment"]

    public static func matches(_ text: String) -> Bool {
        let t = text.lowercased()
        return needles.contains { t.contains($0) }
    }

    public static func isPromptKey(_ key: String) -> Bool {
        promptKeys.contains(key.lowercased())
    }
}
