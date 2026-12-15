import Foundation
import CoreGraphics
import XCTest
import AnimationCache
import DCTAnimationCacheImpl
import SwiftSignalKit

/// The decoder reads every frame into the same coefficient buffers and, for RGBA frames, the same YUVA surface. A frame
/// it has returned must never change afterwards, and what a frame decodes to must not depend on what was decoded into
/// the buffers before it.
final class DecodedFrameReuseTests: XCTestCase {
    private var basePath: String!

    override func setUp() {
        super.setUp()
        self.basePath = NSTemporaryDirectory() + "decoded-frame-reuse-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
    }

    override func tearDown() {
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    /// Moving shapes over a gradient with a varying alpha; frame `index` is a keyframe every `keyframeInterval` frames.
    private func makeItem(id: String, width: Int, height: Int, frameCount: Int, keyframeInterval: Int) -> AnimationCacheItem {
        let basePath = self.basePath!
        let cache = DCTAnimationCacheImpl(basePath: basePath, allocateTempFile: { basePath + "/" + UUID().uuidString }, updateStorageStats: { _, _ in })
        let ready = self.expectation(description: "item \(id)")
        var item: AnimationCacheItem?
        let disposable = cache.get(sourceId: id, size: CGSize(width: width, height: height), fetch: { options in
            options.writer.queue.async {
                for index in 0 ..< frameCount {
                    options.writer.add(with: { surface in
                        for y in 0 ..< surface.height {
                            for x in 0 ..< surface.width {
                                let pixel = surface.argb.advanced(by: y * surface.bytesPerRow + x * 4)
                                let inside = (x + index * 5) % surface.width < surface.width / 3 && (y + index * 3) % surface.height < surface.height / 2
                                let alpha = inside ? 255 : (x * 2 + y + index * 9) % 256
                                // Premultiplied BGRA.
                                pixel[0] = UInt8((inside ? (index * 23) % 256 : x % 256) * alpha / 255)
                                pixel[1] = UInt8((inside ? 200 : y % 256) * alpha / 255)
                                pixel[2] = UInt8((inside ? 40 : (x + y) % 256) * alpha / 255)
                                pixel[3] = UInt8(alpha)
                            }
                        }
                        return 1.0 / 30.0
                    }, proposedWidth: width, proposedHeight: height, insertKeyframe: index % keyframeInterval == 0)
                }
                options.writer.finish()
            }
            return EmptyDisposable
        }).start(next: { result in
            if result.isFinal {
                item = result.item
                ready.fulfill()
            }
        })
        self.wait(for: [ready], timeout: 20.0)
        disposable.dispose()
        return item!
    }

    private func planes(_ frame: AnimationCacheItemFrame) -> [Data] {
        switch frame.format {
        case let .rgba(data, _, _, _):
            return [data]
        case let .yuva(y, u, v, a):
            return [y.data, u.data, v.data, a.data]
        }
    }

    private func copy(_ data: [Data]) -> [Data] {
        return data.map { data in
            return data.withUnsafeBytes { Data(bytes: $0.baseAddress!, count: $0.count) }
        }
    }

    private let sizes: [(Int, Int)] = [(16, 16), (48, 48), (112, 64), (100, 100)]

    func testReturnedFramesDoNotChange() {
        for (index, size) in self.sizes.enumerated() {
            for keyframeInterval in [1, 4, 1000] {
                let item = self.makeItem(id: "returned-\(index)-\(keyframeInterval)", width: size.0, height: size.1, frameCount: 9, keyframeInterval: keyframeInterval)
                var returned: [(planes: [Data], copy: [Data])] = []
                for step in 0 ..< 40 {
                    // Formats alternate in runs, so that a surface handed out as planes is followed by both kinds.
                    let format: AnimationCacheItemFrame.RequestedFormat = (step / 3) % 2 == 0 ? .rgba : .yuva(rowAlignment: 1)
                    let frame = item.advance(advance: .frames(1), requestedFormat: format)!.frame
                    let planes = self.planes(frame)
                    returned.append((planes, self.copy(planes)))
                }
                for (step, frame) in returned.enumerated() {
                    XCTAssertEqual(frame.planes, frame.copy, "\(size), keyframes every \(keyframeInterval), step \(step)")
                }
            }
        }
    }

    func testEveryPassDecodesTheSameFrames() {
        for (index, size) in self.sizes.enumerated() {
            for keyframeInterval in [1, 4, 1000] {
                let frameCount = 9
                let item = self.makeItem(id: "passes-\(index)-\(keyframeInterval)", width: size.0, height: size.1, frameCount: frameCount, keyframeInterval: keyframeInterval)
                var passes: [[Data]] = []
                for pass in 0 ..< 3 {
                    var frames: [Data] = []
                    for frame in 0 ..< frameCount {
                        let result = item.advance(advance: .frames(1), requestedFormat: .rgba)!
                        XCTAssertEqual(result.didLoop, pass != 0 && frame == 0)
                        frames.append(self.planes(result.frame)[0])
                    }
                    passes.append(frames)
                }
                XCTAssertEqual(passes[0], passes[1])
                XCTAssertEqual(passes[0], passes[2])
                XCTAssertEqual(Set(passes[0]).count, frameCount, "the fixture's frames differ from each other")
            }
        }
    }

    /// Skipped frames are decoded too: jumping, playing by duration, asking again without moving and starting over all
    /// show the frame that playing one by one shows.
    func testEveryWayOfAdvancingShowsTheSameFrames() {
        let frameCount = 8
        let id = "advance"
        let reference = self.makeItem(id: id, width: 64, height: 64, frameCount: frameCount, keyframeInterval: 3)
        let frames = (0 ..< frameCount).map { _ in self.planes(reference.advance(advance: .frames(1), requestedFormat: .rgba)!.frame)[0] }

        for step in 1 ... 5 {
            let item = self.makeItem(id: id, width: 64, height: 64, frameCount: frameCount, keyframeInterval: 3)
            var position = -1
            for _ in 0 ..< 12 {
                position += step
                XCTAssertEqual(self.planes(item.advance(advance: .frames(step), requestedFormat: .rgba)!.frame)[0], frames[position % frameCount], "step \(step)")
                XCTAssertEqual(self.planes(item.advance(advance: .duration(0.0), requestedFormat: .rgba)!.frame)[0], frames[position % frameCount], "step \(step), same frame again")
            }
            item.reset()
            XCTAssertEqual(self.planes(item.advance(advance: .frames(1), requestedFormat: .rgba)!.frame)[0], frames[0])
            XCTAssertEqual(self.planes(item.advance(advance: .duration(1.5 / 30.0), requestedFormat: .rgba)!.frame)[0], frames[1])
        }
    }
}
