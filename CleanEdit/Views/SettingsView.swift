import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) var dismiss
    @AppStorage(CleanSettings.Key.format) var format = ImageCleanOptions.Format.sameAsSource.rawValue
    @AppStorage(CleanSettings.Key.quality) var quality = 0.92
    @AppStorage(CleanSettings.Key.keepOrientation) var keepOrientation = true
    @AppStorage(CleanSettings.Key.setDateNow) var setDateNow = false
    @AppStorage(CleanSettings.Key.videoQuality) var videoQuality = VideoCleanOptions.Quality.highest.rawValue
    @AppStorage(CleanSettings.Key.saveToPhotos) var saveToPhotos = true
    @AppStorage(CleanSettings.Key.keepInFiles) var keepInFiles = false
    @AppStorage(CleanSettings.Key.deleteOriginals) var deleteOriginals = false
    @State private var filesSize = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Save to Photos automatically", isOn: $saveToPhotos)
                    Toggle("Keep a copy in Files", isOn: $keepInFiles)
                    Toggle("Delete originals after cleaning", isOn: $deleteOriginals)
                        .disabled(!saveToPhotos)
                } header: { Text("After cleaning") } footer: {
                    Text("Cleaned items are saved to Photos as new items. Delete originals is off by default; when on, iOS asks you to confirm before anything is deleted, and deleted items stay in Recently Deleted for 30 days. Copies in Files appear under On My iPhone › CleanEdit › Cleaned.")
                }

                Section("Photos") {
                    Picker("Format", selection: $format) {
                        ForEach(ImageCleanOptions.Format.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    VStack(alignment: .leading) {
                        Text("Quality: \(Int(quality * 100))%")
                        Slider(value: $quality, in: 0.5...1, step: 0.01)
                    }
                    Toggle("Keep orientation", isOn: $keepOrientation)
                }

                Section("Videos") {
                    Picker("Quality", selection: $videoQuality) {
                        ForEach(VideoCleanOptions.Quality.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                }

                Section {
                    Toggle("Set the date to now", isOn: $setDateNow)
                } header: { Text("Date") } footer: {
                    Text("Off: the cleaned file has no date at all. On: only a fresh date (now) is written. The Photos app always records when an item was added.")
                }

                Section("Storage") {
                    HStack {
                        Text("Copies in Files")
                        Spacer()
                        Text(ContainerScanner.byteString(filesSize)).foregroundColor(.secondary)
                    }
                    Button("Delete copies in Files", role: .destructive) {
                        Storage.clearFilesCopies()
                        filesSize = Storage.sizeOfFilesCopies()
                    }
                    .disabled(filesSize == 0)
                }

                Section("About") {
                    Text("CleanEdit removes metadata: EXIF, GPS location, TIFF, IPTC, XMP, Content Credentials (C2PA), PNG text such as AI prompts, and QuickTime / MP4 metadata. It works offline and nothing is uploaded.")
                        .font(.footnote)
                    Text("Platforms like TikTok may still detect AI content and require you to label realistic AI media.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "").foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { filesSize = Storage.sizeOfFilesCopies() }
        }
    }
}
