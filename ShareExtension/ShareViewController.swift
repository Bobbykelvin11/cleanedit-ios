import UIKit
import SwiftUI
import Photos
import UniformTypeIdentifiers

/// "Clean with CleanEdit" share-sheet action. Free Apple IDs strip App Groups, so instead of handing
/// files to the app, the extension cleans them itself (same engine) and saves new copies to Photos.
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareCard(state: state, close: { [weak self] in self?.done() }))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        Task { @MainActor in await run() }
    }

    private func done() { extensionContext?.completeRequest(returningItems: nil) }

    @MainActor private func run() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        let media = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) || $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
        }
        guard !media.isEmpty else { state.message = "Nothing to clean. Share photos or videos."; state.finished = true; return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            state.message = "Allow CleanEdit to add to Photos in Settings › CleanEdit › Photos, then try again."
            state.finished = true
            return
        }
        state.total = media.count
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ShareClean", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        var saved = 0, failed = 0
        for (i, p) in media.enumerated() {
            state.done = i
            let isVideo = p.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
            do {
                let type = isVideo ? (p.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .movie) == true } ?? UTType.movie.identifier)
                                   : (p.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .image) == true } ?? UTType.image.identifier)
                let input = try await Self.load(p, type: type, into: tmp)
                let stamp = Int(Date().timeIntervalSince1970)
                let output: URL
                if isVideo {
                    output = tmp.appendingPathComponent("CleanEdit_\(stamp)_\(i + 1).mp4")
                    try await VideoCleaner.clean(input: input, output: output, options: VideoCleanOptions())
                } else {
                    let cleaned = try autoreleasepool { try ImageCleaner.clean(data: try Data(contentsOf: input), options: ImageCleanOptions()) }
                    output = tmp.appendingPathComponent("CleanEdit_\(stamp)_\(i + 1).\(cleaned.fileExtension)")
                    try cleaned.data.write(to: output)
                }
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    let o = PHAssetResourceCreationOptions()
                    o.originalFilename = output.lastPathComponent
                    req.addResource(with: isVideo ? .video : .photo, fileURL: output, options: o)
                }
                saved += 1
                try? FileManager.default.removeItem(at: input)
                try? FileManager.default.removeItem(at: output)
            } catch {
                failed += 1
            }
        }
        state.done = media.count
        state.message = "Saved \(saved) item\(saved == 1 ? "" : "s"), metadata removed" + (failed > 0 ? ". \(failed) failed." : "")
        state.finished = true
    }

    nonisolated static func load(_ p: NSItemProvider, type: String, into dir: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                guard let url else { c.resume(throwing: error ?? CocoaError(.fileReadUnknown)); return }
                let dest = dir.appendingPathComponent(UUID().uuidString + "." + (url.pathExtension.isEmpty ? "dat" : url.pathExtension))
                do { try FileManager.default.copyItem(at: url, to: dest); c.resume(returning: dest) } catch { c.resume(throwing: error) }
            }
        }
    }
}

@MainActor final class ShareState: ObservableObject {
    @Published var total = 0
    @Published var done = 0
    @Published var message = "Cleaning…"
    @Published var finished = false
}

struct ShareCard: View {
    @ObservedObject var state: ShareState
    let close: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: state.finished ? "checkmark.seal.fill" : "wand.and.stars")
                    .font(.system(size: 54))
                    .foregroundColor(state.finished ? .green : .accentColor)
                if state.total > 0 {
                    ProgressView(value: Double(state.done), total: Double(state.total))
                        .padding(.horizontal, 40)
                    Text("\(min(state.done + (state.finished ? 0 : 1), state.total)) of \(state.total)").font(.headline.monospacedDigit())
                }
                Text(state.message).multilineTextAlignment(.center).padding(.horizontal)
                Text("Uses default settings. Open CleanEdit to edit, see full reports or change settings.")
                    .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                Spacer()
            }
            .navigationTitle("Clean with CleanEdit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(state.finished ? "Done" : "Close", action: close) }
            }
        }
    }
}
