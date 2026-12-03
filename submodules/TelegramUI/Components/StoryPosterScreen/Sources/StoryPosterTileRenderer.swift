import Foundation
import UIKit
import CoreImage
import TelegramCore
import ImageCompression

// Patchgram "Story Poster": one photo sliced into a 3xN grid of story tiles that the profile
// Posts grid reassembles into a single image. The geometry below mirrors the grid exactly —
// `PeerInfoStoryPaneNode` lays stories out three per row with `fixedItemAspect = 0.81` and 1pt
// gaps, and `DirectMediaImageCache` center-crops each story image to that aspect, so of a
// 1080x1920 tile only the middle 1080x1333 band is visible in the grid. Each tile therefore
// carries its slice of the photo in that band; above and below it the photo simply continues
// (that is the neighbouring rows' content, visible only when the story is opened full screen),
// and where the continuation runs off the photo's edge a blurred extension takes over.

public enum StoryPosterLayout {
    public static let columns: Int = 3
    /// Must match `fixedItemAspect` in PeerInfoStoryPaneNode.
    public static let gridCellAspect: CGFloat = 0.81
    public static let tileSize = CGSize(width: 1080.0, height: 1920.0)

    public static let allowedRows: [Int] = [1, 2, 3, 4]
    public static let minimumZoom: CGFloat = 1.0
    public static let maximumZoom: CGFloat = 4.0

    /// Width-to-height aspect of the whole mosaic for a given row count.
    public static func mosaicAspect(rows: Int) -> CGFloat {
        return CGFloat(columns) * gridCellAspect / CGFloat(rows)
    }

    /// The crop of the source photo that the mosaic shows: the mosaic aspect is aspect-filled
    /// into the source, shrunk by `zoom` (pinch — 1 is the whole fill, larger is closer), and
    /// positioned by `offset` (normalized 0...1 per axis; an axis with no room to pan ignores
    /// its component). The 1pt gaps between grid cells are ignored — at ~130pt cells they are
    /// under one percent of a cell and invisible in the slices.
    public static func cropRect(sourceSize: CGSize, rows: Int, offset: CGPoint, zoom: CGFloat) -> CGRect {
        let aspect = mosaicAspect(rows: rows)
        guard sourceSize.width > 0.0 && sourceSize.height > 0.0 else {
            return CGRect(origin: CGPoint(), size: sourceSize)
        }
        let fillSize: CGSize
        if sourceSize.width / sourceSize.height > aspect {
            fillSize = CGSize(width: sourceSize.height * aspect, height: sourceSize.height)
        } else {
            fillSize = CGSize(width: sourceSize.width, height: sourceSize.width / aspect)
        }
        let clampedZoom = max(minimumZoom, min(maximumZoom, zoom))
        let cropSize = CGSize(width: fillSize.width / clampedZoom, height: fillSize.height / clampedZoom)
        let clampedOffset = CGPoint(x: max(0.0, min(1.0, offset.x)), y: max(0.0, min(1.0, offset.y)))
        return CGRect(
            origin: CGPoint(
                x: (sourceSize.width - cropSize.width) * clampedOffset.x,
                y: (sourceSize.height - cropSize.height) * clampedOffset.y
            ),
            size: cropSize
        )
    }
}

public final class StoryPosterTileRenderer {
    private let source: UIImage
    private let cropRect: CGRect
    private let rows: Int
    /// A blurred, edge-extended copy of the photo, drawn under the sharp photo so that the parts
    /// of a tile that map beyond the photo's top or bottom edge show a blurred continuation
    /// instead of a hard cut. Computed once for the whole run, not per tile.
    private let backdropImage: UIImage?
    /// Where `backdropImage` sits in source-photo coordinates (the source extent, extended
    /// vertically by the widest off-photo margin any tile can need).
    private let backdropRect: CGRect

    public init(source: UIImage, cropRect: CGRect, rows: Int) {
        self.source = source
        self.cropRect = cropRect
        self.rows = rows

        // The vertical overshoot of a tile beyond its cell, in source pixels: a tile canvas is
        // 16:9-tall while the visible cell band is only 1/0.81-tall of the same width.
        let cellWidth = cropRect.width / CGFloat(StoryPosterLayout.columns)
        let overshoot = cellWidth * (StoryPosterLayout.tileSize.height / StoryPosterLayout.tileSize.width - 1.0 / StoryPosterLayout.gridCellAspect) / 2.0
        if let backdrop = StoryPosterTileRenderer.makeBackdrop(source: source, verticalPadding: overshoot) {
            self.backdropImage = backdrop
            self.backdropRect = CGRect(x: 0.0, y: -overshoot, width: source.size.width, height: source.size.height + overshoot * 2.0)
        } else {
            self.backdropImage = nil
            self.backdropRect = CGRect(origin: CGPoint(), size: source.size)
        }
    }

    /// Orientation-normalized, capped copy of a picked photo. All the slice math assumes an
    /// `.up` image whose point and pixel sizes agree; the cap keeps a 48-megapixel original from
    /// being dragged through the blur and per-tile rendering at full size (a 4096 side still
    /// leaves each tile's 1080px slice fully sampled up to very wide crops).
    public static func prepareSource(_ image: UIImage) -> UIImage {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixelSize.width > 0.0 && pixelSize.height > 0.0 else {
            return image
        }
        let maximumSide: CGFloat = 4096.0
        let factor = min(1.0, maximumSide / max(pixelSize.width, pixelSize.height))
        if factor >= 1.0 && image.imageOrientation == .up && image.scale == 1.0 {
            return image
        }
        let targetSize = CGSize(width: floor(pixelSize.width * factor), height: floor(pixelSize.height * factor))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: CGPoint(), size: targetSize))
        }
    }

    public func tileImage(row: Int, column: Int) -> UIImage? {
        let cellWidth = self.cropRect.width / CGFloat(StoryPosterLayout.columns)
        let cellHeight = self.cropRect.height / CGFloat(self.rows)
        guard cellWidth > 0.0 && cellHeight > 0.0 else {
            return nil
        }
        let cellRect = CGRect(
            x: self.cropRect.minX + CGFloat(column) * cellWidth,
            y: self.cropRect.minY + CGFloat(row) * cellHeight,
            width: cellWidth,
            height: cellHeight
        )
        let scale = StoryPosterLayout.tileSize.width / cellWidth
        let margin = (StoryPosterLayout.tileSize.height / scale - cellHeight) / 2.0
        // The full 16:9 canvas in source coordinates; the grid's center crop trims it back to
        // exactly `cellRect`.
        let tileSourceRect = cellRect.insetBy(dx: 0.0, dy: -margin)

        let source = self.source
        let backdropImage = self.backdropImage
        let backdropRect = self.backdropRect
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        return UIGraphicsImageRenderer(size: StoryPosterLayout.tileSize, format: format).image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: CGPoint(), size: StoryPosterLayout.tileSize))

            func mapped(_ rect: CGRect) -> CGRect {
                return CGRect(
                    x: (rect.minX - tileSourceRect.minX) * scale,
                    y: (rect.minY - tileSourceRect.minY) * scale,
                    width: rect.width * scale,
                    height: rect.height * scale
                )
            }
            backdropImage?.draw(in: mapped(backdropRect))
            source.draw(in: mapped(CGRect(origin: CGPoint(), size: source.size)))
        }
    }

    public func tileJPEGData(row: Int, column: Int) -> Data? {
        guard let image = self.tileImage(row: row, column: column) else {
            return nil
        }
        let tempFile = EngineTempBox.shared.tempFile(fileName: "file")
        defer {
            EngineTempBox.shared.dispose(tempFile)
        }
        return compressImageToJPEG(image, quality: 0.7, tempFilePath: tempFile.path)
    }

    private static func makeBackdrop(source: UIImage, verticalPadding: CGFloat) -> UIImage? {
        guard source.size.width > 0.0 && source.size.height > 0.0 else {
            return nil
        }
        // The blur only ever shows heavily defocused, so it is computed on a small copy and
        // stretched back up — orders of magnitude cheaper than blurring the full photo.
        let downsampledSide: CGFloat = 512.0
        let factor = min(1.0, downsampledSide / max(source.size.width, source.size.height))
        let downsampledSize = CGSize(width: max(1.0, floor(source.size.width * factor)), height: max(1.0, floor(source.size.height * factor)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let downsampled = UIGraphicsImageRenderer(size: downsampledSize, format: format).image { _ in
            source.draw(in: CGRect(origin: CGPoint(), size: downsampledSize))
        }
        guard let cgImage = downsampled.cgImage else {
            return nil
        }
        let ciSource = CIImage(cgImage: cgImage)
        let blurred = ciSource.clampedToExtent().applyingGaussianBlur(sigma: 12.0)
        // Padding is symmetric top and bottom, so the flipped Core Image coordinates need no
        // conversion here.
        let paddedExtent = ciSource.extent.insetBy(dx: 0.0, dy: -verticalPadding * factor)
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        guard let blurredCGImage = ciContext.createCGImage(blurred, from: paddedExtent) else {
            return nil
        }
        return UIImage(cgImage: blurredCGImage)
    }
}
