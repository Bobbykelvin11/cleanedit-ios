import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO

enum CropAspect: String, CaseIterable, Identifiable {
    case original, square, portrait4x5, portrait9x16, landscape16x9, landscape4x3
    var id: String { rawValue }
    var title: String {
        switch self {
        case .original: return "Original"
        case .square: return "1:1"
        case .portrait4x5: return "4:5"
        case .portrait9x16: return "9:16"
        case .landscape16x9: return "16:9"
        case .landscape4x3: return "4:3"
        }
    }
    var ratio: CGFloat? {
        switch self {
        case .original: return nil
        case .square: return 1
        case .portrait4x5: return 4.0 / 5.0
        case .portrait9x16: return 9.0 / 16.0
        case .landscape16x9: return 16.0 / 9.0
        case .landscape4x3: return 4.0 / 3.0
        }
    }
}

enum PhotoFilter: String, CaseIterable, Identifiable {
    case none, vivid, mono, noir, chrome, fade, instant, process, transfer, tonal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "None"
        case .vivid: return "Vivid"
        case .mono: return "Mono"
        case .noir: return "Noir"
        case .chrome: return "Chrome"
        case .fade: return "Fade"
        case .instant: return "Instant"
        case .process: return "Process"
        case .transfer: return "Transfer"
        case .tonal: return "Tonal"
        }
    }
    var ciName: String? {
        switch self {
        case .none, .vivid: return nil
        case .mono: return "CIPhotoEffectMono"
        case .noir: return "CIPhotoEffectNoir"
        case .chrome: return "CIPhotoEffectChrome"
        case .fade: return "CIPhotoEffectFade"
        case .instant: return "CIPhotoEffectInstant"
        case .process: return "CIPhotoEffectProcess"
        case .transfer: return "CIPhotoEffectTransfer"
        case .tonal: return "CIPhotoEffectTonal"
        }
    }
}

enum TextPosition: String, CaseIterable, Identifiable {
    case top, center, bottom
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum TextColorChoice: String, CaseIterable, Identifiable {
    case white, black, yellow
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var color: UIColor {
        switch self {
        case .white: return .white
        case .black: return .black
        case .yellow: return .systemYellow
        }
    }
}

struct PhotoEdits: Equatable {
    var quarterTurns = 0
    var flipH = false
    var flipV = false
    var crop: CropAspect = .original
    var exposure: Double = 0      // -2 ... 2 EV
    var contrast: Double = 1      // 0.5 ... 1.5
    var saturation: Double = 1    // 0 ... 2
    var warmth: Double = 0        // -1 ... 1
    var sharpness: Double = 0     // 0 ... 1
    var filter: PhotoFilter = .none
    var text = ""
    var textPosition: TextPosition = .bottom
    var textSize: Double = 0.07   // fraction of image width
    var textColor: TextColorChoice = .white

    var isIdentity: Bool { self == PhotoEdits() }
}

enum PhotoRenderer {
    static let context = CIContext(options: [.cacheIntermediates: false])

    /// Full-size render of the original file with the edits (orientation applied).
    static func render(url: URL, edits: PhotoEdits) -> CGImage? {
        guard let img = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        let out = apply(edits, to: img)
        return context.createCGImage(out, from: out.extent)
    }

    /// Small downsampled base for fast previews.
    static func previewBase(url: URL, maxPixel: Int = 1400) -> CIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return CIImage(cgImage: cg)
    }

    static func preview(base: CIImage, edits: PhotoEdits) -> UIImage? {
        let out = apply(edits, to: base)
        guard let cg = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func zeroOrigin(_ i: CIImage) -> CIImage {
        i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
    }

    static func apply(_ e: PhotoEdits, to input: CIImage) -> CIImage {
        var img = input
        for _ in 0..<((e.quarterTurns % 4 + 4) % 4) { img = img.oriented(.right) }
        if e.flipH { img = img.oriented(.upMirrored) }
        if e.flipV { img = img.oriented(.downMirrored) }
        img = zeroOrigin(img)

        if let r = e.crop.ratio {
            let w = img.extent.width, h = img.extent.height
            var cw = w, ch = h
            if w / h > r { cw = (h * r).rounded() } else { ch = (w / r).rounded() }
            let rect = CGRect(x: ((w - cw) / 2).rounded(), y: ((h - ch) / 2).rounded(), width: cw, height: ch)
            img = zeroOrigin(img.cropped(to: rect))
        }
        let extent = img.extent

        if e.exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = img
            f.ev = Float(e.exposure)
            img = f.outputImage ?? img
        }
        if e.contrast != 1 || e.saturation != 1 {
            let f = CIFilter.colorControls()
            f.inputImage = img
            f.contrast = Float(e.contrast)
            f.saturation = Float(e.saturation)
            f.brightness = 0
            img = f.outputImage ?? img
        }
        if e.warmth != 0 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = img
            f.neutral = CIVector(x: 6500 + CGFloat(e.warmth) * 3000, y: 0)
            f.targetNeutral = CIVector(x: 6500, y: 0)
            img = f.outputImage ?? img
        }
        if e.sharpness > 0 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = img
            f.sharpness = Float(e.sharpness * 2)
            img = f.outputImage ?? img
        }
        if e.filter == .vivid {
            let f = CIFilter.vibrance()
            f.inputImage = img
            f.amount = 0.8
            img = f.outputImage ?? img
        } else if let name = e.filter.ciName, let f = CIFilter(name: name) {
            f.setValue(img, forKey: kCIInputImageKey)
            img = f.outputImage ?? img
        }
        img = img.cropped(to: extent)

        let text = e.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, let overlay = textOverlay(text, size: extent.size, edits: e) {
            img = overlay.composited(over: img).cropped(to: extent)
        }
        return img
    }

    static func textOverlay(_ text: String, size: CGSize, edits e: PhotoEdits) -> CIImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let font = UIFont.systemFont(ofSize: max(10, size.width * e.textSize), weight: .heavy)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let shadow = NSShadow()
        shadow.shadowColor = (e.textColor == .black ? UIColor.white : UIColor.black).withAlphaComponent(0.6)
        shadow.shadowBlurRadius = font.pointSize * 0.15
        shadow.shadowOffset = .zero
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: e.textColor.color, .paragraphStyle: para, .shadow: shadow]
        let margin = size.width * 0.06
        let box = CGSize(width: size.width - margin * 2, height: size.height - margin * 2)
        let bounds = (text as NSString).boundingRect(with: box, options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
        let y: CGFloat
        switch e.textPosition {
        case .top: y = margin
        case .center: y = (size.height - bounds.height) / 2
        case .bottom: y = size.height - margin - bounds.height
        }
        let image = renderer.image { _ in
            (text as NSString).draw(with: CGRect(x: margin, y: y, width: box.width, height: bounds.height), options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
        }
        guard let cg = image.cgImage else { return nil }
        return CIImage(cgImage: cg)
    }
}
