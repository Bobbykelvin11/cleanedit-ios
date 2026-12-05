import Foundation

/// App settings (UserDefaults). The Settings screen edits the same keys with @AppStorage.
struct CleanSettings {
    enum Key {
        static let format = "photoFormat"
        static let quality = "photoQuality"
        static let keepOrientation = "keepOrientation"
        static let setDateNow = "setDateNow"
        static let videoQuality = "videoQuality"
        static let saveToPhotos = "saveToPhotos"
        static let keepInFiles = "keepInFiles"
        static let deleteOriginals = "deleteOriginals"
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.format: ImageCleanOptions.Format.sameAsSource.rawValue,
            Key.quality: 0.92,
            Key.keepOrientation: true,
            Key.setDateNow: false,
            Key.videoQuality: VideoCleanOptions.Quality.highest.rawValue,
            Key.saveToPhotos: true,
            Key.keepInFiles: false,
            Key.deleteOriginals: false,
        ])
    }

    var image = ImageCleanOptions()
    var videoQuality: VideoCleanOptions.Quality = .highest
    var setDateNow = false
    var saveToPhotos = true
    var keepInFiles = false
    var deleteOriginals = false

    static func load() -> CleanSettings {
        registerDefaults()
        let d = UserDefaults.standard
        var s = CleanSettings()
        s.image.format = ImageCleanOptions.Format(rawValue: d.string(forKey: Key.format) ?? "") ?? .sameAsSource
        s.image.quality = d.double(forKey: Key.quality)
        s.image.keepOrientation = d.bool(forKey: Key.keepOrientation)
        s.setDateNow = d.bool(forKey: Key.setDateNow)
        s.image.setDateToNow = s.setDateNow
        s.videoQuality = VideoCleanOptions.Quality(rawValue: d.string(forKey: Key.videoQuality) ?? "") ?? .highest
        s.saveToPhotos = d.bool(forKey: Key.saveToPhotos)
        s.keepInFiles = d.bool(forKey: Key.keepInFiles)
        s.deleteOriginals = d.bool(forKey: Key.deleteOriginals)
        return s
    }
}
