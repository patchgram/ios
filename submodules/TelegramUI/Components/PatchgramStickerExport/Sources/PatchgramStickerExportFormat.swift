import Foundation
import TelegramCore
import PatchgramDesignCore

// Patchgram: downloading stickers and custom emoji as files.
//
// A sticker is stored by Telegram in one of three encodings, and every export format is defined
// against them: the original file as Telegram serves it, its first frame as a PNG, or an animated
// GIF. SVG is deliberately absent. tlottie, the renderer this app ships, rasterizes only — it has
// no API that hands back the evaluated vector paths of a frame — so an "SVG" could only be a PNG
// wrapped in an <image> tag, which is not what anyone choosing SVG asks for.

/// The encoding of a sticker or custom emoji as Telegram stores it.
public enum PatchgramStickerSourceKind: String, Codable {
    /// Gzipped Lottie JSON (`application/x-tgsticker`).
    case tgs
    /// VP9 WebM with alpha (`video/webm`).
    case webm
    /// A still WebP image.
    case webp

    public init(file: TelegramMediaFile) {
        if file.mimeType == "application/x-tgsticker" {
            self = .tgs
        } else if file.mimeType == "video/webm" {
            self = .webm
        } else {
            self = .webp
        }
    }

    public var isAnimated: Bool {
        return self != .webp
    }

    public var fileExtension: String {
        return self.rawValue
    }
}

public enum PatchgramStickerExportFormat: String, CaseIterable, Codable {
    /// The file exactly as Telegram serves it: `.tgs`, `.webm` or `.webp`.
    case original
    /// The first frame (or the still image) as a lossless PNG with transparency.
    case png
    /// An animated GIF. GIF has one-bit transparency, so soft edges come out hard.
    case gif

    func fileExtension(for kind: PatchgramStickerSourceKind) -> String {
        switch self {
        case .original:
            return kind.fileExtension
        case .png:
            return "png"
        case .gif:
            return "gif"
        }
    }

    /// The formats worth offering for a selection. A GIF of a still image is just a worse PNG, so it
    /// is offered only when something in the selection actually moves.
    static func available(for kinds: Set<PatchgramStickerSourceKind>) -> [PatchgramStickerExportFormat] {
        if kinds.contains(where: { $0.isAnimated }) {
            return [.original, .png, .gif]
        } else {
            return [.original, .png]
        }
    }

    var shortTitle: String {
        switch self {
        case .original:
            return patchgramLocalized("Original files")
        case .png:
            return "PNG"
        case .gif:
            return "GIF"
        }
    }

    /// The row title in the format menu.
    func title(for kinds: Set<PatchgramStickerSourceKind>) -> String {
        switch self {
        case .original:
            return patchgramLocalized("Original file")
        case .png:
            return kinds.contains(where: { $0.isAnimated }) ? patchgramLocalized("First frame") : patchgramLocalized("Image")
        case .gif:
            return patchgramLocalized("Animation")
        }
    }

    /// The row's second line: the file type that comes out.
    func subtitle(for kinds: Set<PatchgramStickerSourceKind>) -> String {
        switch self {
        case .original:
            return [PatchgramStickerSourceKind.tgs, .webm, .webp].filter { kinds.contains($0) }.map { ".\($0.fileExtension)" }.joined(separator: ", ")
        case .png:
            return ".png"
        case .gif:
            return ".gif"
        }
    }

    /// Whether the result is something the Photos library takes (a still or an animated image).
    var isPhotoLibraryCompatible: Bool {
        switch self {
        case .original:
            return false
        case .png, .gif:
            return true
        }
    }
}

/// The last format the user picked, so the format sheet can put it first. A device preference:
/// it says nothing about the account and does not need to travel with a settings profile.
enum PatchgramStickerExportFormatPreference {
    private static let key = "patchgram.stickerExport.lastFormat"

    static var last: PatchgramStickerExportFormat {
        get {
            return UserDefaults.standard.string(forKey: self.key).flatMap(PatchgramStickerExportFormat.init(rawValue:)) ?? .original
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: self.key)
        }
    }
}

/// Makes a string safe to use as a file name inside the archive or the share sheet.
func patchgramStickerExportSafeFilename(_ value: String, fallback: String) -> String {
    let invalid = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_. ")).inverted
    let candidate = (value as NSString).lastPathComponent
        .components(separatedBy: invalid)
        .joined(separator: "_")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    if candidate.isEmpty || candidate == "." || candidate == ".." {
        return fallback
    }
    return String(candidate.prefix(120))
}
