#import <WebPBinding/WebPAnimatedEncoder.h>

#import "webp/encode.h"
#import "webp/mux.h"

@interface WebPAnimatedEncoder () {
    WebPAnimEncoder *_encoder;
    WebPConfig _config;
    int _width;
    int _height;
}

@end

@implementation WebPAnimatedEncoder

- (instancetype _Nullable)initWithWidth:(int)width height:(int)height quality:(float)quality {
    self = [super init];
    if (self != nil) {
        if (width <= 0 || height <= 0) {
            return nil;
        }
        _width = width;
        _height = height;

        WebPAnimEncoderOptions options;
        if (!WebPAnimEncoderOptionsInit(&options)) {
            return nil;
        }
        options.anim_params.loop_count = 0;
        options.anim_params.bgcolor = 0x00000000;
        options.allow_mixed = 0;

        _encoder = WebPAnimEncoderNew(width, height, &options);
        if (_encoder == NULL) {
            return nil;
        }

        if (!WebPConfigInit(&_config)) {
            WebPAnimEncoderDelete(_encoder);
            _encoder = NULL;
            return nil;
        }
        _config.lossless = 0;
        _config.quality = quality;
        _config.alpha_quality = 100;
        _config.method = 4;
        if (!WebPValidateConfig(&_config)) {
            WebPAnimEncoderDelete(_encoder);
            _encoder = NULL;
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    if (_encoder != NULL) {
        WebPAnimEncoderDelete(_encoder);
        _encoder = NULL;
    }
}

- (bool)addFrameWithBytes:(const uint8_t *)bytes bytesPerRow:(int)bytesPerRow timestampMs:(int)timestampMs {
    if (_encoder == NULL || bytes == NULL) {
        return false;
    }
    WebPPicture picture;
    if (!WebPPictureInit(&picture)) {
        return false;
    }
    picture.use_argb = 1;
    picture.width = _width;
    picture.height = _height;
    if (!WebPPictureAlloc(&picture)) {
        return false;
    }
    // Premultiplied little-endian BGRA in, straight ARGB words out: WebP stores unpremultiplied colour.
    for (int y = 0; y < _height; y++) {
        const uint8_t *row = bytes + (size_t)y * (size_t)bytesPerRow;
        uint32_t *out = picture.argb + (size_t)y * (size_t)picture.argb_stride;
        for (int x = 0; x < _width; x++) {
            uint32_t b = row[x * 4 + 0];
            uint32_t g = row[x * 4 + 1];
            uint32_t r = row[x * 4 + 2];
            uint32_t a = row[x * 4 + 3];
            if (a == 0) {
                out[x] = 0;
            } else {
                if (a < 255) {
                    r = MIN(255u, (r * 255u + a / 2u) / a);
                    g = MIN(255u, (g * 255u + a / 2u) / a);
                    b = MIN(255u, (b * 255u + a / 2u) / a);
                }
                out[x] = (a << 24) | (r << 16) | (g << 8) | b;
            }
        }
    }
    int result = WebPAnimEncoderAdd(_encoder, &picture, timestampMs, &_config);
    WebPPictureFree(&picture);
    return result != 0;
}

- (NSData * _Nullable)finishWithTimestampMs:(int)timestampMs {
    if (_encoder == NULL) {
        return nil;
    }
    if (!WebPAnimEncoderAdd(_encoder, NULL, timestampMs, NULL)) {
        return nil;
    }
    WebPData data;
    WebPDataInit(&data);
    if (!WebPAnimEncoderAssemble(_encoder, &data)) {
        WebPDataClear(&data);
        return nil;
    }
    NSData *result = [NSData dataWithBytes:data.bytes length:data.size];
    WebPDataClear(&data);
    WebPAnimEncoderDelete(_encoder);
    _encoder = NULL;
    return result;
}

@end
