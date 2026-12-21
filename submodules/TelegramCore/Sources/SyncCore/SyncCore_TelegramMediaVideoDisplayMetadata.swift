import Foundation

/// How a round video recorded with both cameras is shown (`videoMessageDisplayMetadata`, layer 240).
///
/// Every frame of such a video carries both cameras, each in its own rectangle of the frame (`trackMap`); the
/// events, ordered by `pts`, say how the receiver lays them out over time: which camera is the large one
/// (`layout.swapped`), whether the second one is shown as a picture-in-picture (`layout.pip`), the clip shape,
/// and where the picture-in-picture sits (`pipCorner`, or a free position while it was dragged, `pipMove`).
/// The receiver animates between the states itself.
public struct TelegramMediaVideoDisplayMetadata: Codable, Equatable {
    public struct Rect: Codable, Equatable {
        public var x: Int32
        public var y: Int32
        public var w: Int32
        public var h: Int32

        public init(x: Int32, y: Int32, w: Int32, h: Int32) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
    }

    public enum Shape: Int32, Codable, Equatable {
        case circle = 0
        case heart = 1
        case hexagon = 2
        case squircle = 3
    }

    public enum Data: Codable, Equatable {
        case trackMap(primary: Rect, secondary: Rect?)
        case layout(swapped: Bool, pip: Bool)
        case shape(Shape)
        case pipMove(x: Int32, y: Int32)
        case pipCorner(left: Bool, bottom: Bool)
    }

    public struct Event: Codable, Equatable {
        /// Presentation time of the frame the event applies from.
        public var pts: Int64
        /// The change is applied at once rather than animated.
        public var isInstant: Bool
        public var data: Data

        public init(pts: Int64, isInstant: Bool, data: Data) {
            self.pts = pts
            self.isInstant = isInstant
            self.data = data
        }
    }

    public var events: [Event]

    public init(events: [Event]) {
        self.events = events
    }

    public func serializedData() -> Foundation.Data? {
        return try? JSONEncoder().encode(self)
    }

    public init?(serializedData: Foundation.Data) {
        guard let value = try? JSONDecoder().decode(TelegramMediaVideoDisplayMetadata.self, from: serializedData) else {
            return nil
        }
        self = value
    }
}

public extension TelegramMediaFile {
    var videoDisplayMetadata: TelegramMediaVideoDisplayMetadata? {
        for attribute in self.attributes {
            if case let .VideoDisplayMetadata(metadata) = attribute {
                return metadata
            }
        }
        return nil
    }
}
