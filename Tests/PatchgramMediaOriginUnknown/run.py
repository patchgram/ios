#!/usr/bin/env python3
"""Exercise the production encoder's origin helpers on macOS, without UIKit."""
import pathlib
import re
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / 'submodules/MozjpegBinding/Sources/MozjpegBinding.mm').read_text()
helpers = source[source.index('static uint8_t patchgramDensityUnit'):source.index('\n#if USE_JPEGLI', source.index('static uint8_t patchgramDensityUnit'))]
signature_source = (root / 'submodules/PatchgramMediaOrigin/Sources/PatchgramMediaOrigin.swift').read_text()
signatures = [bytes.fromhex(value) for value in re.findall(r'signature\("([A-F0-9]+)"', signature_source)]
harness = r'''
#import <Foundation/Foundation.h>
#include <mutex>
#include <cassert>
#include <cstdio>
#include <cstdint>
struct jpeg_compress_struct {
    uint8_t density_unit = 0;
    uint16_t X_density = 1;
    uint16_t Y_density = 1;
};
using j_compress_ptr = jpeg_compress_struct *;
using JOCTET = unsigned char;
#define JPEG_APP0 0xe0
static int markerCount = 0;
static NSData *writtenProfile = nil;
static void jpeg_write_marker(j_compress_ptr, int marker, const JOCTET *data, unsigned int size) {
    assert(marker == JPEG_APP0 + 2);
    ++markerCount;
    writtenProfile = [NSData dataWithBytes:data length:size];
}
''' + helpers + r'''
int main() {
    @autoreleasepool {
        patchgramSetJPEGOrigin(0, 0, 0, nil, YES);
        for (int i = 0; i < 20000; ++i) {
            jpeg_compress_struct cinfo;
            NSData *icc = patchgramApplyJPEGOriginBeforeStart(&cinfo);
            patchgramApplyJPEGOriginAfterStart(&cinfo, icc);
            assert(icc == nil && markerCount == 0);
            assert(cinfo.X_density > 0 && cinfo.X_density == cinfo.Y_density);
            assert(cinfo.density_unit == 1 || cinfo.density_unit == 2);
            printf("%u %u\n", cinfo.density_unit, cinfo.X_density);
        }
        // Off restores the encoder's defaults instead of retaining the last random header.
        patchgramSetJPEGOrigin(0, 0, 0, nil, NO);
        jpeg_compress_struct off;
        assert(patchgramApplyJPEGOriginBeforeStart(&off) == nil);
        assert(off.density_unit == 0 && off.X_density == 1 && off.Y_density == 1);
        // A settings change between before/after must not change this encode's ICC snapshot.
        NSData *profile = [@"test-profile" dataUsingEncoding:NSUTF8StringEncoding];
        patchgramSetJPEGOrigin(1, 72, 72, profile, NO);
        jpeg_compress_struct android;
        NSData *snapshot = patchgramApplyJPEGOriginBeforeStart(&android);
        assert(android.density_unit == 1 && android.X_density == 72 && android.Y_density == 72);
        patchgramSetJPEGOrigin(0, 0, 0, nil, YES);
        patchgramApplyJPEGOriginAfterStart(&android, snapshot);
        assert(markerCount == 1 && [writtenProfile isEqual:profile]);
        patchgramSetJPEGOrigin(1, 120, 120, nil, NO);
        jpeg_compress_struct desktop;
        assert(patchgramApplyJPEGOriginBeforeStart(&desktop) == nil);
        assert(desktop.density_unit == 1 && desktop.X_density == 120 && desktop.Y_density == 120);
    }
}
'''
with tempfile.TemporaryDirectory(prefix='pg-origin-test-') as temporary:
    directory = pathlib.Path(temporary)
    (directory / 'test.mm').write_text(harness)
    subprocess.run(['xcrun', 'clang++', '-std=c++17', '-fobjc-arc', '-framework', 'Foundation', str(directory / 'test.mm'), '-o', str(directory / 'test')], check=True)
    output = subprocess.check_output([str(directory / 'test')], text=True)
headers = set()
for line in output.splitlines():
    unit, density = map(int, line.split())
    prefix = bytes.fromhex('FFD8FFE000104A464946000101') + bytes([unit]) + density.to_bytes(2, 'big') * 2 + bytes.fromhex('0000FFDB004300090607') + bytes(64)
    assert not any(prefix.startswith(signature) for signature in signatures), (unit, density)
    headers.add((unit, density))
assert len(headers) > 15000, len(headers)
assert len({unit for unit, _ in headers}) == 2
print(f'PASS: 20000 per-image random headers, {len(headers)} distinct, no known signature; no custom metadata; Off/Desktop/Android and ICC snapshot verified')
