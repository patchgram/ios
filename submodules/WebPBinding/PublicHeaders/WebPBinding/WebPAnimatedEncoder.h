#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Encodes an endlessly looping animated WebP from premultiplied BGRA frames (the device's
/// transparent bitmap layout, as `DrawingContext` hands them out).
@interface WebPAnimatedEncoder : NSObject

- (instancetype _Nullable)initWithWidth:(int)width height:(int)height quality:(float)quality;

/// Adds a frame shown from `timestampMs` until the next frame's timestamp.
- (bool)addFrameWithBytes:(const uint8_t *)bytes bytesPerRow:(int)bytesPerRow timestampMs:(int)timestampMs;

/// Ends the animation at `timestampMs` (the last frame's display end) and returns the file.
- (NSData * _Nullable)finishWithTimestampMs:(int)timestampMs;

@end

NS_ASSUME_NONNULL_END
