#import <Foundation/Foundation.h>
#import "GZip.h"
#include <assert.h>

int main(void) {
    @autoreleasepool {
        NSData *plain = [@"animation" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *compressed = TGGZipData(plain, 1);
        assert([TGGUnzipData(compressed, (uint)plain.length) isEqual:plain]);
        assert(TGGUnzipData(compressed, (uint)plain.length - 1) == nil);
        NSMutableData *large = [NSMutableData dataWithLength:1024 * 1024];
        NSData *bomb = TGGZipData(large, 1);
        for (int i = 0; i < 100; ++i) assert(TGGUnzipData(bomb, 1024) == nil);
        for (NSUInteger length = 1; length < compressed.length; ++length) {
            assert(TGGUnzipData([compressed subdataWithRange:NSMakeRange(0, length)], 100) == nil);
        }
        assert([TGGUnzipData(compressed, 0) isEqual:plain]);
        puts("PASS: gzip exact limit, oversized final chunk, repeated bomb rejection, truncation, unlimited valid input");
    }
}
