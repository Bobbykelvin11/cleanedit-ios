import SwiftUI
import CoreImage

struct PhotoEditorView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var item: MediaItem
    @Environment(\.dismiss) var dismiss
    @State private var edits = PhotoEdits()
    @State private var base: CIImage?
    @State private var preview: UIImage?
    @State private var tab = 0
    @State private var renderTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let p = preview {
                    Image(uiImage: p).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .frame(maxHeight: .infinity)

            Picker("", selection: $tab) {
                Text("Crop").tag(0)
                Text("Adjust").tag(1)
                Text("Filters").tag(2)
                Text("Text").tag(3)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            ScrollView {
                Group {
                    switch tab {
                    case 0: cropPanel
                    case 1: adjustPanel
                    case 2: filterPanel
                    default: textPanel
                    }
                }
                .padding()
            }
            .frame(height: 230)
        }
        .navigationTitle("Edit photo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Reset") { edits = PhotoEdits() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    if item.photoEdits != edits {
                        item.photoEdits = edits
                        model.invalidate(item)
                    }
                    dismiss()
                }.bold()
            }
        }
        .onAppear {
            edits = item.photoEdits
            let url = item.sourceURL
            Task.detached(priority: .userInitiated) {
                let b = PhotoRenderer.previewBase(url: url)
                await MainActor.run { base = b; rerender() }
            }
        }
        .onChange(of: edits) { _ in rerender() }
    }

    func rerender() {
        guard let b = base else { return }
        let e = edits
        renderTask?.cancel()
        renderTask = Task.detached(priority: .userInitiated) {
            let img = PhotoRenderer.preview(base: b, edits: e)
            if Task.isCancelled { return }
            await MainActor.run { preview = img }
        }
    }

    var cropPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button { edits.quarterTurns = (edits.quarterTurns + 3) % 4 } label: { Label("Left", systemImage: "rotate.left") }
                Button { edits.quarterTurns = (edits.quarterTurns + 1) % 4 } label: { Label("Right", systemImage: "rotate.right") }
                Button { edits.flipH.toggle() } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                Button { edits.flipV.toggle() } label: { Label("Flip V", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down") }
            }
            .buttonStyle(.bordered)
            .labelStyle(.iconOnly)
            .font(.title3)
            Text("Crop (centered)").font(.caption).foregroundColor(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(CropAspect.allCases) { a in
                        Button(a.title) { edits.crop = a }
                            .buttonStyle(.bordered)
                            .tint(edits.crop == a ? .accentColor : .gray)
                    }
                }
            }
        }
    }

    var adjustPanel: some View {
        VStack(spacing: 6) {
            slider("Exposure", value: $edits.exposure, range: -2...2, neutral: 0)
            slider("Contrast", value: $edits.contrast, range: 0.5...1.5, neutral: 1)
            slider("Saturation", value: $edits.saturation, range: 0...2, neutral: 1)
            slider("Warmth", value: $edits.warmth, range: -1...1, neutral: 0)
            slider("Sharpness", value: $edits.sharpness, range: 0...1, neutral: 0)
        }
    }

    func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, neutral: Double) -> some View {
        HStack {
            Text(title).font(.caption).frame(width: 78, alignment: .leading)
            Slider(value: value, in: range)
            Button { value.wrappedValue = neutral } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .disabled(value.wrappedValue == neutral)
        }
    }

    var filterPanel: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 8) {
            ForEach(PhotoFilter.allCases) { f in
                Button(f.title) { edits.filter = f }
                    .buttonStyle(.bordered)
                    .tint(edits.filter == f ? .accentColor : .gray)
            }
        }
    }

    var textPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Add text", text: $edits.text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            Picker("Position", selection: $edits.textPosition) {
                ForEach(TextPosition.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Color", selection: $edits.textColor) {
                ForEach(TextColorChoice.allCases) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            HStack {
                Text("Size").font(.caption)
                Slider(value: $edits.textSize, in: 0.03...0.15)
            }
        }
    }
}
