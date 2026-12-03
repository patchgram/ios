#import <UIKit/UIKit.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Patchgram: what outgoing JPEGs claim about the client that produced them.
///
/// Set from Swift whenever the setting changes — this module is a leaf that depends on nothing but
/// mozjpeg, so it cannot read the fork's runtime state itself, and threading the values through
/// every compress call would touch dozens of sites to deliver something that changes once in a blue
/// moon.
///
/// Zero density values mean "leave libjpeg's defaults alone", which is what the Off setting does.
/// `iccProfile` is the whole APP2 segment body — the identifier, the chunk counters and the profile
/// — because the declared segment length is what the reader's table matches on.
/// Unknown uses fresh random density for every JPEG; it is not an anonymity guarantee.
void patchgramSetJPEGOrigin(uint8_t densityUnit, uint16_t xDensity, uint16_t yDensity, NSData * _Nullable iccProfile, BOOL randomizeDensity);

NSData * _Nullable compressJPEGData(UIImage * _Nonnull sourceImage, NSString * _Nonnull tempFilePath);
/// Same encoder, same progressive output, but with the quality and chroma sampling the caller
/// asks for instead of the fixed 72 / 4:2:0 above.
NSData * _Nullable compressProgressiveJPEGData(UIImage * _Nonnull sourceImage, NSString * _Nonnull tempFilePath, int quality, BOOL disableChromaSubsampling);
NSArray<NSNumber *> * _Nonnull extractJPEGDataScans(NSData * _Nonnull data);
NSData * _Nullable compressMiniThumbnail(UIImage * _Nonnull image, CGSize size);
UIImage * _Nullable decompressImage(NSData * _Nonnull sourceData);

NSData * _Nullable compressJPEGXLData(UIImage * _Nonnull sourceImage, int quality);
UIImage * _Nullable decompressJPEGXLData(NSData * _Nonnull data);

#ifdef __cplusplus
}
#endif
