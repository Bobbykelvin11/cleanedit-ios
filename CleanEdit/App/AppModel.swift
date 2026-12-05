import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import ImageIO

enum MediaKind { case photo, video }

enum ItemStatus: Equatable {
    case ready, working, done, failed(String)
}

final class MediaItem: ObservableObject, Identifiable {
    let id = UUID()
    let kind: MediaKind
    let sourceURL: URL
    let assetIdentifier: String?
    @Published var thumbnail: UIImage?
    @Published var status: ItemStatus = .ready
    @Published var before: MetadataReport?
    @Published var after: MetadataReport?
    @Published var comparison: CleanComparison?
    @Published var outputURL: URL?
    @Published var savedToPhotos = false
    @Published var photoEdits = PhotoEdits()
    @Published var videoEdits = VideoCleanOptions()

    init(kind: MediaKind, sourceURL: URL, assetIdentifier: String?) {
        self.kind = kind
        self.sourceURL = sourceURL
        self.assetIdentifier = assetIdentifier
    }

    var hasEdits: Bool { kind == .photo ? !photoEdits.isIdentity : videoEdits.hasEdits }
    var isVideo: Bool { kind == .video }
}

struct BatchSummary: Identifiable {
    let id = UUID()
    let saved: Int
    let failed: Int
    let photos: Int
    let videos: Int
    let savedToPhotos: Bool
    let fieldsRemoved: Int
    var deletedOriginals: Int = 0
    var deleteMessage: String?

    var headline: String {
        let noun = saved == 1 ? "item" : "items"
        return savedToPhotos ? "Saved \(saved) \(noun), metadata removed" : "Cleaned \(saved) \(noun), metadata removed"
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var items: [MediaItem] = []
    @Published var importing = false
    @Published var importDone = 0
    @Published var importTotal = 0
    @Published var running = false
    @Published var done = 0
    @Published var total = 0
    @Published var itemProgress: Double = 0
    @Published var summary: BatchSummary?
    @Published var alert: String?
    private var cancelRequested = false

    var progress: Double { total == 0 ? 0 : min(1, (Double(done) + itemProgress) / Double(total)) }
    var pendingCount: Int { items.filter { $0.status != .done }.count }
    var cleanedURLs: [URL] { items.compactMap { $0.outputURL } }

    // MARK: Import

    func importPicked(_ results: [PHPickerResult]) async {
        guard !results.isEmpty else { return }
        if items.isEmpty { summary = nil }
        importing = true
        importTotal = results.count
        importDone = 0
        var failures = 0
        for r in results {
            let provider = r.itemProvider
            let isVideo = provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
            let type: String
            if isVideo {
                type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .movie) == true } ?? UTType.movie.identifier
            } else {
                type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true && !$0.contains("live-photo") } ?? UTType.image.identifier
            }
            do {
                let url = try await Self.loadFile(provider, type: type)
                await add(url: url, isVideo: isVideo, assetID: r.assetIdentifier)
            } catch {
                failures += 1
            }
            importDone += 1
        }
        importing = false
        if failures > 0 { alert = "\(failures) item(s) could not be loaded. If they are in iCloud, open them in Photos first so they download." }
    }

    func importFiles(_ urls: [URL]) async {
        guard !urls.isEmpty else { return }
        if items.isEmpty { summary = nil }
        importing = true
        importTotal = urls.count
        importDone = 0
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if let copy = try? Storage.importCopy(of: u) {
                let isVideo = UTType(filenameExtension: copy.pathExtension)?.conforms(to: .movie) == true
                    || UTType(filenameExtension: copy.pathExtension)?.conforms(to: .audiovisualContent) == true
                await add(url: copy, isVideo: isVideo, assetID: nil)
            }
            importDone += 1
        }
        importing = false
    }

    private func add(url: URL, isVideo: Bool, assetID: String?) async {
        let item = MediaItem(kind: isVideo ? .video : .photo, sourceURL: url, assetIdentifier: assetID)
        items.append(item)
        if isVideo {
            item.thumbnail = await Thumbnails.video(url)
            item.before = await VideoMetadataReader.read(url: url)
        } else {
            let (thumb, report) = await Task.detached(priority: .userInitiated) { () -> (UIImage?, MetadataReport) in
                (Thumbnails.photo(url), ImageMetadataReader.read(url: url))
            }.value
            item.thumbnail = thumb
            item.before = report
        }
    }

    nonisolated static func loadFile(_ provider: NSItemProvider, type: String) async throws -> URL {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else {
                    c.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                do { c.resume(returning: try Storage.importCopy(of: url)) } catch { c.resume(throwing: error) }
            }
        }
    }

    func remove(_ item: MediaItem) { items.removeAll { $0.id == item.id } }

    func clearAll() {
        guard !running else { return }
        items = []
        summary = nil
        Storage.clearTemp()
    }

    // MARK: Clean

    func cancel() { cancelRequested = true }

    /// One tap: cleans every item in a row and saves each result to Photos.
    func cleanAll() async {
        guard !running else { return }
        let queue = items.filter { $0.status != .done }
        guard !queue.isEmpty else { return }
        let settings = CleanSettings.load()
        var allowed = true
        if settings.saveToPhotos { allowed = await PhotoLibrary.requestAddAccess() }
        if !allowed {
            alert = PhotoLibrary.LibError.noAccess.errorDescription
            return
        }
        running = true
        cancelRequested = false
        total = queue.count
        done = 0
        itemProgress = 0
        summary = nil
        UIApplication.shared.isIdleTimerDisabled = true
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "CleanEdit batch") {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }

        var saved = 0, failed = 0, photos = 0, videos = 0, removedFields = 0
        var originals: [String] = []
        for (i, item) in queue.enumerated() {
            if cancelRequested { break }
            itemProgress = 0
            do {
                try await clean(item, index: i + 1, settings: settings)
                saved += 1
                if item.isVideo { videos += 1 } else { photos += 1 }
                removedFields += item.comparison?.beforeFieldCount ?? 0
                if let id = item.assetIdentifier { originals.append(id) }
            } catch {
                item.status = .failed(error.localizedDescription)
                failed += 1
            }
            done += 1
        }
        itemProgress = 0
        var s = BatchSummary(saved: saved, failed: failed, photos: photos, videos: videos, savedToPhotos: settings.saveToPhotos, fieldsRemoved: removedFields)
        running = false
        UIApplication.shared.isIdleTimerDisabled = false
        if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask) }

        if settings.deleteOriginals, settings.saveToPhotos, !originals.isEmpty {
            do {
                s.deletedOriginals = try await PhotoLibrary.deleteOriginals(originals)
                if s.deletedOriginals > 0 { s.deleteMessage = "Deleted \(s.deletedOriginals) original(s). They stay in Recently Deleted for 30 days." }
            } catch {
                s.deleteMessage = "Originals were kept. \(error.localizedDescription)"
            }
        }
        summary = s
    }

    /// Cleans one item (with its edits) and saves it according to settings.
    func clean(_ item: MediaItem, index: Int, settings: CleanSettings) async throws {
        item.status = .working
        let output: URL
        let afterReport: MetadataReport
        if item.isVideo {
            var o = item.videoEdits
            o.quality = settings.videoQuality
            o.setDateToNow = settings.setDateNow
            output = Storage.outputURL(ext: VideoCleaner.outputExtension, index: index, keepInFiles: settings.keepInFiles)
            try await VideoCleaner.clean(input: item.sourceURL, output: output, options: o) { p in
                Task { @MainActor in self.itemProgress = p }
            }
            afterReport = await VideoMetadataReader.read(url: output)
        } else {
            let src = item.sourceURL
            let edits = item.photoEdits
            let opts = settings.image
            let keep = settings.keepInFiles
            let result = try await Task.detached(priority: .userInitiated) { () throws -> (URL, MetadataReport) in
                let cleaned: CleanedImage = try autoreleasepool {
                    if edits.isIdentity {
                        let data = try Data(contentsOf: src)
                        return try ImageCleaner.clean(data: data, options: opts)
                    }
                    guard let cg = PhotoRenderer.render(url: src, edits: edits) else { throw ImageCleaner.CleanError.unreadable }
                    let srcType = CGImageSourceCreateWithURL(src as CFURL, nil).flatMap { CGImageSourceGetType($0) as String? }
                    var o = opts
                    o.keepOrientation = true
                    return try ImageCleaner.encode(cg, sourceType: srcType, options: o)
                }
                let url = Storage.outputURL(ext: cleaned.fileExtension, index: index, keepInFiles: keep)
                try cleaned.data.write(to: url, options: .atomic)
                return (url, ImageMetadataReader.read(data: cleaned.data))
            }.value
            output = result.0
            afterReport = result.1
        }
        if settings.saveToPhotos {
            try await PhotoLibrary.save(output, isVideo: item.isVideo)
            item.savedToPhotos = true
        }
        item.outputURL = output
        item.after = afterReport
        if item.before == nil {
            if item.isVideo {
                item.before = await VideoMetadataReader.read(url: item.sourceURL)
            } else {
                item.before = ImageMetadataReader.read(url: item.sourceURL)
            }
        }
        if let b = item.before { item.comparison = CleanComparison(before: b, after: afterReport, dateSetToNow: settings.setDateNow) }
        item.status = .done
        itemProgress = 1
    }

    /// Cleans just one item from its detail screen.
    func cleanSingle(_ item: MediaItem) async {
        guard !running else { return }
        let settings = CleanSettings.load()
        var allowed = true
        if settings.saveToPhotos { allowed = await PhotoLibrary.requestAddAccess() }
        if !allowed {
            alert = PhotoLibrary.LibError.noAccess.errorDescription
            return
        }
        running = true
        total = 1
        done = 0
        do {
            try await clean(item, index: 1, settings: settings)
        } catch {
            item.status = .failed(error.localizedDescription)
            alert = error.localizedDescription
        }
        done = 1
        running = false
    }

    /// Marks an item as needing a new clean after edits change.
    func invalidate(_ item: MediaItem) {
        if item.status == .done || item.status != .working {
            item.status = .ready
            item.after = nil
            item.comparison = nil
        }
    }
}
