import SwiftUI

struct ItemDetailView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: MediaItem
    @State private var share: ShareTarget?
    @State private var showAfter = false

    var body: some View {
        List {
            Section {
                if let t = item.thumbnail {
                    Image(uiImage: t).resizable().scaledToFit().frame(maxHeight: 280).frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                statusRow
            }

            Section {
                NavigationLink {
                    if item.isVideo { VideoEditorView(item: item) } else { PhotoEditorView(item: item) }
                } label: {
                    Label(item.isVideo ? "Edit video (trim, mute, crop, speed)" : "Edit photo (crop, adjust, filters, text)", systemImage: "slider.horizontal.3")
                }
                Button { Task { await model.cleanSingle(item) } } label: {
                    Label(item.status == .done ? "Clean again" : "Clean this item", systemImage: "sparkles")
                }
                .disabled(model.running)
                if let out = item.outputURL {
                    Button { share = ShareTarget(urls: [out]) } label: { Label("Share or save to Files", systemImage: "square.and.arrow.up") }
                }
            }

            if let c = item.comparison {
                Section("Before / after") { ComparisonView(comparison: c) }
            }

            if let before = item.before {
                Section {
                    if before.sortedFlags.isEmpty {
                        Text("No hidden data found besides basic file details.").foregroundColor(.secondary)
                    } else {
                        FlowChips(flags: before.sortedFlags)
                    }
                    ForEach(before.notes, id: \.self) { Text($0).font(.caption).foregroundColor(.secondary) }
                } header: { Text("Found in the original") }
                MetadataGroupsView(report: before)
            } else {
                Section { ProgressView("Reading metadata…") }
            }

            if let after = item.after {
                Section {
                    DisclosureGroup("Metadata in the cleaned file (\(after.fields.count) fields)", isExpanded: $showAfter) {
                        ForEach(after.groups, id: \.self) { g in
                            ForEach(after.fields(in: g)) { f in FieldRow(field: f, showGroup: true) }
                        }
                    }
                }
            }

            Section {
                Button("Remove from list", role: .destructive) { model.remove(item) }
                    .disabled(model.running)
            }
        }
        .navigationTitle(item.isVideo ? "Video" : "Photo")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { ShareSheet(items: $0.urls) }
    }

    @ViewBuilder var statusRow: some View {
        switch item.status {
        case .ready:
            Label(item.hasEdits ? "Edited, ready to clean" : "Ready to clean", systemImage: "circle.dashed")
        case .working:
            HStack { ProgressView(); Text("Cleaning…") }
        case .done:
            Label(item.savedToPhotos ? "Cleaned and saved to Photos" : "Cleaned", systemImage: "checkmark.seal.fill").foregroundColor(.green)
        case .failed(let m):
            Label(m, systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
        }
    }
}

struct MetadataGroupsView: View {
    let report: MetadataReport
    var body: some View {
        ForEach(report.groups, id: \.self) { g in
            let fields = report.fields(in: g)
            Section {
                DisclosureGroup {
                    ForEach(fields) { FieldRow(field: $0) }
                } label: {
                    HStack {
                        Text(g).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(fields.count)").foregroundColor(.secondary).font(.caption)
                    }
                }
            }
        }
    }
}

struct FieldRow: View {
    let field: MetadataField
    var showGroup = false
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(showGroup ? "\(field.group) · \(field.key)" : field.key).font(.caption).foregroundColor(.secondary)
            Text(field.value).font(.callout).textSelection(.enabled).lineLimit(12)
        }
        .padding(.vertical, 2)
    }
}

struct ComparisonView: View {
    let comparison: CleanComparison
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if comparison.removed.isEmpty {
                Text("The original had no hidden data to remove.").foregroundColor(.secondary)
            } else {
                Text("Removed").font(.caption.weight(.bold)).foregroundColor(.secondary)
                FlowChips(flags: comparison.removed, removed: true)
            }
            if comparison.remaining.isEmpty {
                Label("Nothing hidden left in the cleaned file", systemImage: "checkmark.shield.fill").foregroundColor(.green).font(.subheadline.weight(.semibold))
            } else {
                Text("Still present").font(.caption.weight(.bold)).foregroundColor(.secondary)
                FlowChips(flags: comparison.remaining)
            }
            Text("Fields before: \(comparison.beforeFieldCount) · after: \(comparison.afterFieldCount)")
                .font(.caption).foregroundColor(.secondary)
            if comparison.dateSetToNow { Text("A fresh date (now) was written, as set in Settings.").font(.caption).foregroundColor(.secondary) }
        }
        .padding(.vertical, 4)
    }
}

struct BatchReportView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let s = model.summary {
                    Section {
                        Label(s.headline, systemImage: "checkmark.seal.fill").foregroundColor(.green).font(.headline)
                        Text("\(s.photos) photo(s), \(s.videos) video(s). \(s.fieldsRemoved) metadata fields removed.")
                        if s.failed > 0 { Text("\(s.failed) item(s) failed.").foregroundColor(.red) }
                        if let m = s.deleteMessage { Text(m).font(.caption) }
                        if s.savedToPhotos {
                            Text("Photos adds its own date (the time each copy was saved). No location or camera details are added.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
                ForEach(model.items) { item in
                    ReportRow(item: item)
                }
            }
            .navigationTitle("Clean report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ReportRow: View {
    @ObservedObject var item: MediaItem
    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                if let t = item.thumbnail {
                    Image(uiImage: t).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.outputURL?.lastPathComponent ?? (item.isVideo ? "Video" : "Photo")).font(.subheadline.weight(.semibold))
                    switch item.status {
                    case .failed(let m): Text(m).font(.caption).foregroundColor(.red)
                    case .done: Text(item.savedToPhotos ? "Saved to Photos" : "Cleaned").font(.caption).foregroundColor(.green)
                    default: Text("Not cleaned").font(.caption).foregroundColor(.secondary)
                    }
                }
            }
            if let c = item.comparison { ComparisonView(comparison: c) }
        }
    }
}
