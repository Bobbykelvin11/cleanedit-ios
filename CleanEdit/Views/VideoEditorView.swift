import SwiftUI
import AVKit

struct VideoEditorView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: MediaItem
    @Environment(\.dismiss) var dismiss
    @State private var edits = VideoCleanOptions()
    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    @State private var start: Double = 0
    @State private var end: Double = 0

    let speeds: [Double] = [0.5, 1, 1.5, 2]

    var body: some View {
        Form {
            Section {
                if let p = player {
                    VideoPlayer(player: p).frame(height: 260)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            if duration > 0 {
                Section("Trim") {
                    VStack(alignment: .leading) {
                        Text("Start: \(fmt(start))").font(.caption)
                        Slider(value: $start, in: 0...duration) { editing in if !editing { seek(start) } }
                            .onChange(of: start) { v in if v > end - 0.2 { start = max(0, end - 0.2) } }
                        Text("End: \(fmt(end))").font(.caption)
                        Slider(value: $end, in: 0...duration) { editing in if !editing { seek(end) } }
                            .onChange(of: end) { v in if v < start + 0.2 { end = min(duration, start + 0.2) } }
                        Text("Length: \(fmt(max(0, end - start) / edits.speed))").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            Section("Crop") {
                Picker("Shape", selection: $edits.aspect) {
                    ForEach(VideoCleanOptions.Aspect.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
            }
            Section("Sound and speed") {
                Toggle("Mute", isOn: $edits.mute)
                Picker("Speed", selection: $edits.speed) {
                    ForEach(speeds, id: \.self) { s in Text(s == 1 ? "1×" : String(format: "%g×", s)).tag(s) }
                }.pickerStyle(.segmented)
            }
            Section {
                Text("Edits are applied when you clean. The cleaned video is a new file with no location, device, date or AI tags.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }
        .navigationTitle("Edit video")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Reset") { edits = VideoCleanOptions(); start = 0; end = duration }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { save(); dismiss() }.bold()
            }
        }
        .task {
            edits = item.videoEdits
            let asset = AVURLAsset(url: item.sourceURL)
            let d = (try? await asset.load(.duration).seconds) ?? 0
            duration = d.isFinite ? d : 0
            start = min(edits.trimStart, duration)
            end = edits.trimEnd.map { min($0, duration) } ?? duration
            player = AVPlayer(url: item.sourceURL)
        }
        .onDisappear { player?.pause() }
    }

    func save() {
        var e = edits
        e.trimStart = start > 0.05 ? start : 0
        e.trimEnd = (duration - end) > 0.05 ? end : nil
        if e != item.videoEdits {
            item.videoEdits = e
            model.invalidate(item)
        }
    }

    func seek(_ t: Double) {
        player?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func fmt(_ s: Double) -> String { String(format: "%.1f s", s) }
}
