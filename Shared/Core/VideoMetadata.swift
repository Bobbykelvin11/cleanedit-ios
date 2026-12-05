import Foundation
import AVFoundation
import CoreGraphics

/// Reads QuickTime / MP4 metadata (asset and track level), timed metadata tracks, the creation date,
/// and lists the metadata atoms in the file.
public enum VideoMetadataReader {
    public static func read(url: URL) async -> MetadataReport {
        var report = MetadataReport(kind: "Video", format: url.pathExtension.uppercased())
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "File size", value: ContainerScanner.byteString(size)))
        report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "Format", value: report.format))
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "Duration", value: String(format: "%.2f s", duration.seconds)))
            let items = try await asset.load(.metadata)
            await add(items, group: "QuickTime / MP4 metadata", to: &report)
            if let date = try await asset.load(.creationDate) {
                let v = describe(date)
                report.fields.append(MetadataField(group: "Dates", key: "Creation date", value: v))
                report.flags.insert(.captureDate)
            }
            let tracks = try await asset.load(.tracks)
            for (n, t) in tracks.enumerated() {
                let type = t.mediaType
                if type == .video {
                    let s = try await t.load(.naturalSize)
                    let fps = try await t.load(.nominalFrameRate)
                    report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "Video", value: "\(Int(abs(s.width))) × \(Int(abs(s.height))), \(String(format: "%.0f", fps)) fps"))
                } else if type == .audio {
                    report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "Audio", value: "Track \(n + 1)"))
                } else if type == .metadata {
                    report.flags.insert(.metadataTrack)
                    report.fields.append(MetadataField(group: "Timed metadata", key: "Track \(n + 1)", value: "Metadata track (for example location over time or camera data)"))
                } else {
                    report.fields.append(MetadataField(group: MetadataReport.fileGroup, key: "Track \(n + 1)", value: type.rawValue))
                }
                let trackItems = try await t.load(.metadata)
                await add(trackItems, group: "Track \(n + 1) metadata", to: &report)
            }
        } catch {
            report.notes.append("Some details could not be read: \(error.localizedDescription)")
        }
        let atoms = BoxWalker.describeMovie(at: url)
        for p in atoms.paths.prefix(80) {
            report.fields.append(MetadataField(group: "Atoms (file structure)", key: "Atom", value: p))
        }
        if atoms.c2pa {
            report.flags.insert(.contentCredentials)
            report.fields.append(MetadataField(group: "Content Credentials", key: "C2PA manifest", value: "Found (signed provenance data)"))
        }
        if atoms.udtaTags.contains("©xyz") { report.flags.insert(.gps) }
        if !atoms.udtaTags.isEmpty { report.flags.insert(.quickTime) }
        return report
    }

    static func add(_ items: [AVMetadataItem], group: String, to report: inout MetadataReport) async {
        for item in items {
            let key = name(of: item)
            var value = ""
            if let v = try? await item.load(.value) { value = describe(v) }
            report.fields.append(MetadataField(group: group, key: key, value: value))
            report.flags.insert(.quickTime)
            let k = key.lowercased()
            if k.contains("location") || k.contains("iso6709") || k.contains("xyz") { report.flags.insert(.gps) }
            if k.contains("make") || k.contains("model") || k.contains("software") || k.contains("©mak") || k.contains("©mod") || k.contains("©swr") || k.contains("encoder") || k.contains("©too") { report.flags.insert(.device) }
            if k.contains("date") || k.contains("©day") { report.flags.insert(.captureDate) }
            if k.contains("comment") || k.contains("description") { report.flags.insert(.comment) }
            if AIHints.matches(value) || AIHints.matches(key) { report.flags.insert(.aiTags) }
        }
    }

    static func name(of item: AVMetadataItem) -> String {
        if let id = item.identifier?.rawValue {
            return (id.removingPercentEncoding ?? id)
        }
        if let k = item.key { return String(describing: k) }
        return "Item"
    }

    static func describe(_ v: Any) -> String {
        switch v {
        case let s as String: return s
        case let d as Date: return ISO8601DateFormatter().string(from: d)
        case let n as NSNumber: return n.stringValue
        case let d as Data: return "\(d.count) bytes of data"
        case let i as AVMetadataItem: return i.stringValue ?? (i.dateValue.map { ISO8601DateFormatter().string(from: $0) } ?? "")
        default: return String(describing: v)
        }
    }
}

public struct VideoCleanOptions: Codable, Hashable {
    public enum Aspect: String, Codable, CaseIterable, Identifiable {
        case original, portrait9x16, square, landscape16x9
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .original: return "Original"
            case .portrait9x16: return "9:16"
            case .square: return "1:1"
            case .landscape16x9: return "16:9"
            }
        }
        public var ratio: CGFloat? {
            switch self {
            case .original: return nil
            case .portrait9x16: return 9.0 / 16.0
            case .square: return 1
            case .landscape16x9: return 16.0 / 9.0
            }
        }
    }

    public enum Quality: String, Codable, CaseIterable, Identifiable {
        case highest, hd1080, hd720
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .highest: return "Highest"
            case .hd1080: return "1080p"
            case .hd720: return "720p"
            }
        }
        var preset: String {
            switch self {
            case .highest: return AVAssetExportPresetHighestQuality
            case .hd1080: return AVAssetExportPreset1920x1080
            case .hd720: return AVAssetExportPreset1280x720
            }
        }
    }

    public var trimStart: Double = 0
    /// nil = to the end.
    public var trimEnd: Double?
    public var mute = false
    public var aspect: Aspect = .original
    public var speed: Double = 1
    public var quality: Quality = .highest
    public var setDateToNow = false

    public init() {}

    public var hasEdits: Bool { trimStart > 0 || trimEnd != nil || mute || aspect != .original || abs(speed - 1) > 0.01 }
}

public enum VideoGeometry {
    /// Render size and layer transform that apply the track's rotation and center-crop to `aspect`.
    public static func compute(naturalSize: CGSize, transform: CGAffineTransform, aspect: VideoCleanOptions.Aspect) -> (renderSize: CGSize, transform: CGAffineTransform) {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(transform)
        var t = transform.concatenating(CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let w = abs(rect.width), h = abs(rect.height)
        guard let ratio = aspect.ratio, w > 0, h > 0 else { return (CGSize(width: even(w), height: even(h)), t) }
        var cw = w, ch = h
        if w / h > ratio { cw = h * ratio } else { ch = w / ratio }
        cw = min(even(cw), even(w)); ch = min(even(ch), even(h))
        t = t.concatenating(CGAffineTransform(translationX: -((w - cw) / 2).rounded(), y: -((h - ch) / 2).rounded()))
        return (CGSize(width: cw, height: ch), t)
    }

    static func even(_ v: CGFloat) -> CGFloat { max(2, (v / 2).rounded() * 2) }
}

/// Re-encodes a video into a new file with AVAssetExportSession. Only the video track (and the first
/// audio track unless muted) is copied into a fresh composition, so asset metadata, track metadata,
/// timed metadata tracks, chapters and C2PA boxes are left behind. `metadata` is set to [] explicitly.
public enum VideoCleaner {
    public enum CleanError: LocalizedError {
        case noVideoTrack, cannotExport, emptyRange, failed(String)
        public var errorDescription: String? {
            switch self {
            case .noVideoTrack: return "This file has no video track."
            case .cannotExport: return "This video cannot be exported on this device."
            case .emptyRange: return "The trim range is empty."
            case .failed(let m): return m
            }
        }
    }

    public static func clean(input: URL, output: URL, options: VideoCleanOptions, progress: ((Double) -> Void)? = nil) async throws {
        let asset = AVURLAsset(url: input)
        guard let src = try await asset.loadTracks(withMediaType: .video).first else { throw CleanError.noVideoTrack }
        var audio: [AVAssetTrack] = []
        if !options.mute { audio = try await asset.loadTracks(withMediaType: .audio) }
        let duration = try await asset.load(.duration)
        let start = CMTime(seconds: max(0, options.trimStart), preferredTimescale: 600)
        var end = duration
        if let e = options.trimEnd, e > 0 { end = CMTimeMinimum(duration, CMTime(seconds: e, preferredTimescale: 600)) }
        guard CMTimeCompare(end, start) > 0 else { throw CleanError.emptyRange }
        let range = CMTimeRange(start: start, end: end)

        let comp = AVMutableComposition()
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw CleanError.cannotExport }
        try cv.insertTimeRange(range, of: src, at: .zero)
        if let a = audio.first, let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            try? ca.insertTimeRange(range, of: a, at: .zero)
        }
        let speed = min(4, max(0.25, options.speed))
        if abs(speed - 1) > 0.01 {
            let whole = CMTimeRange(start: .zero, duration: range.duration)
            comp.scaleTimeRange(whole, toDuration: CMTimeMultiplyByFloat64(range.duration, multiplier: 1 / speed))
        }

        let natural = try await src.load(.naturalSize)
        let transform = try await src.load(.preferredTransform)
        let fps = try await src.load(.nominalFrameRate)
        let geo = VideoGeometry.compute(naturalSize: natural, transform: transform, aspect: options.aspect)
        let vc = AVMutableVideoComposition()
        vc.renderSize = geo.renderSize
        let rate = fps > 1 && fps <= 120 ? Int32(fps.rounded()) : 30
        vc.frameDuration = CMTime(value: 1, timescale: rate)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: comp.duration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: cv)
        layer.setTransform(geo.transform, at: .zero)
        instruction.layerInstructions = [layer]
        vc.instructions = [instruction]

        guard let export = AVAssetExportSession(asset: comp, presetName: options.quality.preset) else { throw CleanError.cannotExport }
        let type: AVFileType = export.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        try? FileManager.default.removeItem(at: output)
        export.outputURL = output
        export.outputFileType = type
        export.videoComposition = vc
        export.shouldOptimizeForNetworkUse = true
        export.audioTimePitchAlgorithm = .spectral
        export.metadataItemFilter = nil
        if options.setDateToNow {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierCreationDate
            item.value = ISO8601DateFormatter().string(from: Date()) as NSString
            export.metadata = [item]
        } else {
            export.metadata = []
        }

        let box = ExportBox(export)
        let ticker = Task {
            while !Task.isCancelled {
                progress?(Double(box.session.progress))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            box.session.exportAsynchronously { c.resume() }
        }
        ticker.cancel()
        progress?(1)
        if box.session.status != .completed {
            throw CleanError.failed(box.session.error?.localizedDescription ?? "The video export failed.")
        }
    }

    /// File extension the cleaner writes (mp4 when supported).
    public static let outputExtension = "mp4"
}

final class ExportBox: @unchecked Sendable {
    let session: AVAssetExportSession
    init(_ s: AVAssetExportSession) { session = s }
}
