import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showPicker = false
    @State private var showFiles = false
    @State private var showSettings = false
    @State private var showReport = false
    @State private var share: ShareTarget?

    let columns = [GridItem(.adaptive(minimum: 100), spacing: 6)]

    var body: some View {
        NavigationStack {
            Group {
                if model.items.isEmpty && !model.importing {
                    emptyState
                } else {
                    selection
                }
            }
            .navigationTitle("CleanEdit")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                if !model.items.isEmpty && !model.running {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Clear", role: .destructive) { model.clearAll() }
                    }
                }
            }
            .sheet(isPresented: $showPicker) {
                MediaPicker { results in Task { await model.importPicked(results) } }
                    .ignoresSafeArea()
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await model.importFiles(urls) } }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showReport) { BatchReportView() }
            .sheet(item: $share) { ShareSheet(items: $0.urls) }
            .alert("CleanEdit", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.alert ?? "") }
        }
    }

    // MARK: Empty

    var emptyState: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "wand.and.stars")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
            Text("Remove hidden data from photos and videos")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Location, camera details, dates, AI tags, prompts and Content Credentials are removed. Cleaned copies are saved to Photos automatically.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button { showPicker = true } label: {
                Label("Select Photos & Videos", systemImage: "photo.on.rectangle.angled")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            Button { showFiles = true } label: { Label("Import from Files", systemImage: "folder") }
            Spacer()
            Spacer()
        }
        .padding()
    }

    // MARK: Selection + batch

    var selection: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(countText).font(.headline)
                        Spacer()
                        if !model.running {
                            Menu {
                                Button { showPicker = true } label: { Label("From Photos", systemImage: "photo") }
                                Button { showFiles = true } label: { Label("From Files", systemImage: "folder") }
                            } label: { Label("Add more", systemImage: "plus.circle") }
                        }
                    }
                    if model.importing {
                        ProgressView(value: Double(model.importDone), total: Double(max(1, model.importTotal))) {
                            Text("Loading \(model.importDone) of \(model.importTotal)…").font(.caption)
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(model.items) { item in
                            NavigationLink { ItemDetailView(item: item) } label: { ThumbCell(item: item) }
                                .disabled(model.running)
                        }
                    }
                    if !model.running && !model.items.isEmpty && model.summary == nil {
                        Text("Tap an item to see its metadata or edit it. Editing is optional.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
            }
            bottomBar
        }
    }

    var countText: String {
        let p = model.items.filter { !$0.isVideo }.count
        let v = model.items.count - p
        var parts: [String] = []
        if p > 0 { parts.append("\(p) photo\(p == 1 ? "" : "s")") }
        if v > 0 { parts.append("\(v) video\(v == 1 ? "" : "s")") }
        return parts.isEmpty ? "Nothing selected" : parts.joined(separator: ", ")
    }

    @ViewBuilder var bottomBar: some View {
        VStack(spacing: 10) {
            if model.running {
                ProgressView(value: model.progress)
                    .progressViewStyle(.linear)
                HStack {
                    Text("\(min(model.done + 1, model.total)) of \(model.total)")
                        .font(.headline.monospacedDigit())
                    Spacer()
                    Button("Stop", role: .destructive) { model.cancel() }
                }
                Text("Keep CleanEdit open until it finishes.").font(.caption).foregroundColor(.secondary)
            } else if let s = model.summary {
                VStack(spacing: 6) {
                    Label(s.headline, systemImage: s.failed == 0 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundColor(s.failed == 0 ? .green : .orange)
                    if s.failed > 0 { Text("\(s.failed) could not be cleaned. Open them to see why.").font(.caption) }
                    if let m = s.deleteMessage { Text(m).font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center) }
                }
                HStack {
                    Button { showReport = true } label: { Label("View report", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                    Button { share = ShareTarget(urls: model.cleanedURLs) } label: { Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .disabled(model.cleanedURLs.isEmpty)
                }
                if model.pendingCount > 0 {
                    cleanButton
                } else {
                    Button { model.clearAll(); showPicker = true } label: {
                        Label("Select new items", systemImage: "photo.on.rectangle.angled").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                cleanButton
            }
        }
        .padding()
        .background(.bar)
    }

    var cleanButton: some View {
        Button { Task { await model.cleanAll() } } label: {
            Label("Clean All (\(model.pendingCount))", systemImage: "sparkles")
                .font(.title3.bold())
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .disabled(model.importing || model.pendingCount == 0)
    }
}

struct ThumbCell: View {
    @ObservedObject var item: MediaItem

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let t = item.thumbnail {
                Image(uiImage: t).resizable().scaledToFill()
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 110)
        .clipped()
        .overlay(alignment: .bottomLeading) {
            if item.isVideo {
                Image(systemName: "video.fill").font(.caption2).padding(5).foregroundColor(.white).shadow(radius: 2)
            }
        }
        .overlay(alignment: .topLeading) {
            if item.before?.flags.contains(.aiTags) == true {
                Image(systemName: "sparkles").font(.caption2.bold()).padding(4)
                    .background(Color.orange, in: Circle()).foregroundColor(.white).padding(4)
            }
        }
        .overlay(alignment: .topTrailing) { badge.padding(4) }
        .overlay {
            if item.status == .working { ZStack { Color.black.opacity(0.35); ProgressView().tint(.white) } }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder var badge: some View {
        switch item.status {
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green).font(.title3)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.white, .red).font(.title3)
        default:
            if item.hasEdits { Image(systemName: "slider.horizontal.3").font(.caption.bold()).padding(4).background(.ultraThinMaterial, in: Circle()) }
        }
    }
}
