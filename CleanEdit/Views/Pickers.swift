import SwiftUI
import PhotosUI
import UIKit

/// Multi-select Photos picker with no limit; photos and videos mixed, in the order picked.
struct MediaPicker: UIViewControllerRepresentable {
    var onPick: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = 0
        config.filter = .any(of: [.images, .videos])
        config.preferredAssetRepresentationMode = .current
        config.selection = .ordered
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([PHPickerResult]) -> Void
        init(onPick: @escaping ([PHPickerResult]) -> Void) { self.onPick = onPick }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            onPick(results)
        }
    }
}

/// System share sheet (includes Save to Files, AirDrop, TikTok…).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

struct ShareTarget: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct FlagChip: View {
    let flag: MetadataFlag
    var removed = false
    var body: some View {
        Label(flag.title, systemImage: removed ? "checkmark.circle.fill" : flag.symbol)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background((removed ? Color.green : (flag == .aiTags || flag == .gps || flag == .contentCredentials ? Color.orange : Color.blue)).opacity(0.15), in: Capsule())
            .foregroundColor(removed ? .green : (flag == .aiTags || flag == .gps || flag == .contentCredentials ? .orange : .blue))
    }
}

struct FlowChips: View {
    let flags: [MetadataFlag]
    var removed = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(flags, id: \.self) { FlagChip(flag: $0, removed: removed) }
        }
    }
}
