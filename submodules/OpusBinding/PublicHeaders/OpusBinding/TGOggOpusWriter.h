#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class TGDataItem;

@interface TGOggOpusWriter : NSObject

// nil preserves the encoder vendor; an empty string omits vendor identification.
@property (nonatomic, copy, nullable) NSString *vendorString;

- (bool)beginWithDataItem:(TGDataItem *)dataItem;
- (bool)beginAppendWithDataItem:(TGDataItem *)dataItem;

- (bool)writeFrame:(uint8_t * _Nullable)framePcmBytes frameByteCount:(NSUInteger)frameByteCount;
- (NSUInteger)encodedBytes;
- (NSTimeInterval)encodedDuration;

- (NSDictionary *)pause;
- (bool)resumeWithDataItem:(TGDataItem *)dataItem encoderState:(NSDictionary *)state;

@end

NS_ASSUME_NONNULL_END
