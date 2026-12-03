#import "GZip.h"

#import <zlib.h>
#include <limits.h>

bool TGIsGzippedData(NSData *data) {
    const UInt8 *bytes = (const UInt8 *)data.bytes;
    return data.length >= 2 && ((bytes[0] == 0x1f && bytes[1] == 0x8b) || (bytes[0] == 0x78 && bytes[1] == 0x9c));
}

NSData *TGGZipData(NSData *data, float level) {
    if (data.length == 0 || TGIsGzippedData(data)) {
        return data;
    }
    
    z_stream stream;
    stream.zalloc = Z_NULL;
    stream.zfree = Z_NULL;
    stream.opaque = Z_NULL;
    stream.avail_in = (uint)data.length;
    stream.next_in = (Bytef *)(void *)data.bytes;
    stream.total_out = 0;
    stream.avail_out = 0;
    
    static const NSUInteger ChunkSize = 16384;
    
    NSMutableData *output = nil;
    int compression = (level < 0.0f) ? Z_DEFAULT_COMPRESSION : (int)(roundf(level * 9));
    if (deflateInit2(&stream, compression, Z_DEFLATED, 31, 8, Z_DEFAULT_STRATEGY) == Z_OK) {
        output = [NSMutableData dataWithLength:ChunkSize];
        while (stream.avail_out == 0) {
            if (stream.total_out >= output.length) {
                output.length += ChunkSize;
            }
            stream.next_out = (uint8_t *)output.mutableBytes + stream.total_out;
            stream.avail_out = (uInt)(output.length - stream.total_out);
            deflate(&stream, Z_FINISH);
        }
        deflateEnd(&stream);
        output.length = stream.total_out;
    }
    
    return output;
}

NSData * _Nullable TGGUnzipData(NSData *data, uint sizeLimit)
{
    if (data.length == 0 || data.length > UINT_MAX || !TGIsGzippedData(data)) {
        return nil;
    }

    z_stream stream = {0};
    stream.avail_in = (uInt)data.length;
    stream.next_in = (Bytef *)data.bytes;
    if (inflateInit2(&stream, 47) != Z_OK) {
        return nil;
    }

    // Never size an allocation from the compressed size or an untrusted gzip
    // trailer. Check every output chunk, including the final Z_STREAM_END one.
    NSMutableData *output = [NSMutableData data];
    uint8_t chunk[16384];
    int status;
    BOOL valid = NO;
    do {
        stream.next_out = chunk;
        stream.avail_out = sizeof(chunk);
        status = inflate(&stream, Z_NO_FLUSH);
        const NSUInteger produced = sizeof(chunk) - stream.avail_out;
        if ((status != Z_OK && status != Z_STREAM_END) ||
            (sizeLimit > 0 && produced > (NSUInteger)sizeLimit - output.length)) {
            break;
        }
        [output appendBytes:chunk length:produced];
        if (status == Z_STREAM_END) {
            valid = YES;
            break;
        }
        if (produced == 0 && stream.avail_in == 0) {
            break;
        }
    } while (status == Z_OK);
    // Also release zlib state on limit violations and corrupt/truncated input.
    inflateEnd(&stream);
    return valid ? output : nil;
}
