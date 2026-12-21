import Foundation
internal import TelegramApi

// Bit-only flags of the layer 240 track events (the schema table does not carry their names). Read from the
// official 13.5.2 client's conversion code.
private let eventFlagInstant: Int32 = 1 << 0
private let layoutFlagSwapped: Int32 = 1 << 0
private let layoutFlagPip: Int32 = 1 << 1
private let pipCornerFlagLeft: Int32 = 1 << 0
private let pipCornerFlagBottom: Int32 = 1 << 1

extension TelegramMediaVideoDisplayMetadata.Rect {
    init(apiRect: Api.Rect) {
        switch apiRect {
        case let .rect(data):
            self.init(x: data.x, y: data.y, w: data.w, h: data.h)
        }
    }

    init(apiTrack: Api.VideoMessageMappedTrack) {
        switch apiTrack {
        case let .videoMessageMappedTrack(data):
            self.init(apiRect: data.rect)
        }
    }
}

extension TelegramMediaVideoDisplayMetadata.Shape {
    init(apiShape: Api.VideoMessageShape) {
        switch apiShape {
        case .videoMessageShapeCircle:
            self = .circle
        case .videoMessageShapeHeart:
            self = .heart
        case .videoMessageShapeHexagon:
            self = .hexagon
        case .videoMessageShapeSquircle:
            self = .squircle
        }
    }
}

extension TelegramMediaVideoDisplayMetadata {
    init(apiMetadata: Api.VideoMessageDisplayMetadata) {
        switch apiMetadata {
        case let .videoMessageDisplayMetadata(data):
            var events: [Event] = []
            for apiEvent in data.events {
                switch apiEvent {
                case let .videoMessageTrackEvent(eventData):
                    let mapped: Data
                    switch eventData.data {
                    case let .videoMessageTrackEventDataTrackMap(value):
                        mapped = .trackMap(primary: Rect(apiTrack: value.primary), secondary: value.secondary.flatMap(Rect.init(apiTrack:)))
                    case let .videoMessageTrackEventDataLayout(value):
                        mapped = .layout(swapped: (value.flags & layoutFlagSwapped) != 0, pip: (value.flags & layoutFlagPip) != 0)
                    case let .videoMessageTrackEventDataShape(value):
                        mapped = .shape(Shape(apiShape: value.shape))
                    case let .videoMessageTrackEventDataPipMove(value):
                        mapped = .pipMove(x: value.x, y: value.y)
                    case let .videoMessageTrackEventDataPipCorner(value):
                        mapped = .pipCorner(left: (value.flags & pipCornerFlagLeft) != 0, bottom: (value.flags & pipCornerFlagBottom) != 0)
                    }
                    events.append(Event(pts: eventData.pts, isInstant: (eventData.flags & eventFlagInstant) != 0, data: mapped))
                }
            }
            self.init(events: events)
        }
    }
}
