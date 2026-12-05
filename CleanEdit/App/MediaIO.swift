import Foundation
import UIKit
import Photos
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

enum Storage {
    static var importsDir: URL { dir(FileManager.default.temporaryDirectory.appendingPathComponent("Imports", isDirectory: true)) }
    static var tempCleanedDir: URL { dir(FileManager.default.temporaryDirectory.appendingPathComponent("Cleaned", isDirectory: true)) }
    static var filesCleanedDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir(docs.appendingPathComponent("Cleaned", isDirectory: true))
    }

    static func dir(_ u: URL) -> URL {
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Neutral file name so nothing about the original (like an AI tool's name) travels in the name.
    static func outputURL(ext: String, index: Int, keepInFiles: Bool) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd_HHmmss"
        let name = String(format: "CleanEdit_%@_%03d.%@", f.string(from: Date()), index, ext)
        let base = keepInFiles ? filesCleanedDir : tempCleanedDir
        var url = base.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = base.appendingPathComponent(String(format: "CleanEdit_%@_%03d_%d.%@", f.string(from: Date()), index, n, ext))
            n += 1
        }
        return url
    }

    /// Copies a file into the app's import folder (keeps the extension).
    static func importCopy(of src: URL) throws -> URL {
        let folder = dir(importsDir.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let dest = folder.appendingPathComponent(src.lastPathComponent.isEmpty ? "file" : src.lastPathComponent)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    static func clearTemp() {
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Imports"))
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Cleaned"))
    }

    static func sizeOfFilesCopies() -> Int {
        let urls = (try? FileManager.default.contentsOfDirectory(at: filesCleanedDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return urls.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func clearFilesCopies() {
        try? FileManager.default.removeItem(at: filesCleanedDir)
    }
}

enum Thumbnails {
    static func photo(_ url: URL, maxPixel: Int = 400) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func video(_ url: URL, maxPixel: CGFloat = 400) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        guard let cg = try? await gen.image(at: CMTime(seconds: 0.1, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: cg)
    }
}

enum PhotoLibrary {
    enum LibError: LocalizedError {
        case noAccess, noFullAccess
        var errorDescription: String? {
            switch self {
            case .noAccess: return "CleanEdit needs permission to add to your Photos. Allow it in Settings › CleanEdit › Photos."
            case .noFullAccess: return "To delete originals, CleanEdit needs full access to your Photos (Settings › CleanEdit › Photos › Full Access)."
            }
        }
    }

    static func requestAddAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    /// Saves a cleaned file as a NEW asset. Photos itself stamps the date it was added.
    static func save(_ url: URL, isVideo: Bool) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let o = PHAssetResourceCreationOptions()
            o.originalFilename = url.lastPathComponent
            o.shouldMoveFile = false
            req.addResource(with: isVideo ? .video : .photo, fileURL: url, options: o)
        }
    }

    /// Deletes originals. iOS always shows its own "Allow CleanEdit to delete…" prompt.
    static func deleteOriginals(_ ids: [String]) async throws -> Int {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        guard status == .authorized || status == .limited else { throw LibError.noFullAccess }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard assets.count > 0 else { return 0 }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
        return assets.count
    }
}
