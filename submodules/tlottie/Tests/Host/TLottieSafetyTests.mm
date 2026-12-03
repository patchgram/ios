// Exercise the production ObjC++ wrapper with controlled C ABI responses. This
// isolates metadata conversion, buffer ownership, and failure handling from Rust.
#import <TLottieBinding/TLottieAnimation.h>
#include "tlottie.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

struct TLottieInstance {};
static uint32_t sourceWidth = 32, sourceHeight = 32, sourceFrames = 60;
static float sourceRate = 60;
static int liveInstances = 0, renderCalls = 0;
static bool throwOnCreate = false, throwOnRender = false;
static int32_t renderStatus = TLOTTIE_OK;

extern "C" TLottieInstance *tlottie_new_with_options(const uint8_t *, size_t, uint32_t,
    const TLottieLayerColorReplacement *, size_t, const TLottieColorReplacement *, size_t, uint32_t) {
    if (throwOnCreate) { throw std::bad_alloc(); }
    ++liveInstances;
    return new TLottieInstance;
}
extern "C" void tlottie_drop(TLottieInstance *instance) { if (instance) { --liveInstances; delete instance; } }
extern "C" uint32_t tlottie_width(const TLottieInstance *) { return sourceWidth; }
extern "C" uint32_t tlottie_height(const TLottieInstance *) { return sourceHeight; }
extern "C" uint32_t tlottie_frame_count(const TLottieInstance *) { return sourceFrames; }
extern "C" float tlottie_frame_rate(const TLottieInstance *) { return sourceRate; }
extern "C" int32_t tlottie_render(TLottieInstance *, float, uint32_t, uint32_t, uint32_t *out, size_t count, uint32_t) {
    ++renderCalls;
    if (count) { out[0] = 0xDEADBEEF; }
    if (throwOnRender) { throw std::runtime_error("render failure"); }
    if (renderStatus != TLOTTIE_OK) { return renderStatus; }
    std::fill(out, out + count, 0xFF123456);
    return TLOTTIE_OK;
}

static TLottieAnimation *make() {
    return [[TLottieAnimation alloc] initWithData:[NSData dataWithBytes:"{}" length:2]
        fitzModifier:TLottieFitzModifierNone colorReplacements:nil];
}
static void check(bool condition, const char *message) {
    if (!condition) { std::fprintf(stderr, "FAIL: %s\n", message); std::exit(1); }
}
static void metadata() {
    sourceWidth = UINT32_MAX;
    check(make() == nil, "oversized width must not wrap to 1");
    sourceWidth = 32; sourceHeight = UINT32_MAX;
    check(make() == nil, "oversized height must not wrap to 1");
    sourceHeight = 32; sourceFrames = UINT32_MAX;
    check(make() == nil, "frame count must not wrap to 1");
    sourceFrames = 60;
    for (float rate : {std::numeric_limits<float>::infinity(), std::numeric_limits<float>::quiet_NaN(), 2147483648.0f, -1.0f}) {
        sourceRate = rate;
        check(make() == nil, "invalid frame rate must be rejected before integer conversion");
    }
    sourceRate = 60;
    TLottieAnimation *valid = make();
    check(valid != nil && valid.frameCount == 60 && valid.frameRate == 60 && valid.duration == 1.0,
        "valid metadata remains unchanged");
    // Telegram's size policy is still applied by makeLottieInstance, not here.
    sourceWidth = 2000;
    check(make().dimensions.width == 2000, "representable size stays visible to the caller's policy");
}
static void invalidBuffers() {
    TLottieAnimation *instance = make();
    std::vector<uint8_t> bytes(64, 0xAB);
    for (int32_t stride : {0, -1, 3}) {
        check(![instance renderFrameWithIndex:0 into:bytes.data() width:2 height:2 bytesPerRow:stride], "invalid stride reports failure");
        check(renderCalls == 0, "invalid stride must not reach renderer");
        check(std::all_of(bytes.begin(), bytes.end(), [](uint8_t v) { return v == 0xAB; }), "invalid stride must not write memory");
    }
    [instance renderFrameWithIndex:0 into:nullptr width:2 height:2 bytesPerRow:8];
    [instance renderFrameWithIndex:0 into:bytes.data() width:0 height:2 bytesPerRow:8];
    [instance renderFrameWithIndex:0 into:bytes.data() width:2 height:-1 bytesPerRow:8];
    check(renderCalls == 0, "invalid dimensions or null buffer must not reach renderer");
}
static void validBuffers() {
    TLottieAnimation *instance = make();
    std::vector<uint8_t> packed(16), strided(32, 0xAB);
    check([instance renderFrameWithIndex:0 into:packed.data() width:2 height:2 bytesPerRow:8], "packed render reports success");
    check([instance renderFrameWithIndex:0 into:strided.data() width:2 height:2 bytesPerRow:16], "strided render reports success");
    for (size_t y = 0; y < 2; ++y) {
        check(std::memcmp(packed.data() + y * 8, strided.data() + y * 16, 8) == 0, "packed and strided pixels agree");
        for (size_t x = 8; x < 16; ++x) { check(strided[y * 16 + x] == 0xAB, "row padding untouched"); }
    }
    check(packed[0] == 0x56 && packed[3] == 0xFF, "BGRA pixels preserved");
    // A byte-aligned destination must not be passed to Rust as an unaligned u32 slice.
    std::vector<uint8_t> unaligned(17, 0xAB);
    [instance renderFrameWithIndex:0 into:unaligned.data() + 1 width:2 height:2 bytesPerRow:8];
    check(unaligned[0] == 0xAB && std::memcmp(packed.data(), unaligned.data() + 1, 16) == 0, "unaligned packed buffer uses scratch safely");
}
static void negativeFrame() {
    TLottieAnimation *instance = make();
    std::vector<uint8_t> bytes(32, 0xAB);
    check(![instance renderFrameWithIndex:-1 into:bytes.data() width:2 height:2 bytesPerRow:16], "negative frame reports failure");
    check(renderCalls == 0, "negative frame does not render");
    check(std::all_of(bytes.begin(), bytes.end(), [](uint8_t v) { return v == 0; }), "negative frame clears valid output");
}
static void scratchBudget() {
    TLottieAnimation *instance = make();
    // A padded 3073-square canvas exceeds the backend's 36 MiB scratch budget.
    std::vector<uint8_t> bytes(12296 * 3073, 0xAB);
    check(![instance renderFrameWithIndex:0 into:bytes.data() width:3073 height:3073 bytesPerRow:12296], "over-budget scratch reports failure");
    check(renderCalls == 0, "over-budget scratch must be rejected before rendering");
    check(std::all_of(bytes.begin(), bytes.end(), [](uint8_t v) { return v == 0; }), "over-budget output is transparent");
}
static void failure(bool throws, bool packed) {
    TLottieAnimation *instance = make();
    throwOnRender = throws;
    renderStatus = TLOTTIE_ERROR_RENDER;
    const int stride = packed ? 8 : 16;
    std::vector<uint8_t> bytes(stride * 2, 0xAB);
    // A caller caching frames relies on this to keep a cleared frame out of its cache.
    check(![instance renderFrameWithIndex:0 into:bytes.data() width:2 height:2 bytesPerRow:stride], "failed render reports failure");
    check(std::all_of(bytes.begin(), bytes.end(), [](uint8_t v) { return v == 0; }), "failed render clears partial output");
    check(liveInstances == 0, "failed render drops compromised renderer");
    std::fill(bytes.begin(), bytes.end(), 0xAB);
    check(![instance renderFrameWithIndex:1 into:bytes.data() width:2 height:2 bytesPerRow:stride], "frames after a failure report failure");
    check(renderCalls == 1, "failed instance is never reused");
    check(std::all_of(bytes.begin(), bytes.end(), [](uint8_t v) { return v == 0; }), "later renders stay transparent");
}
int main(int argc, char **argv) {
    @autoreleasepool {
        const std::string test = argc > 1 ? argv[1] : "metadata";
        if (test == "metadata") { metadata(); }
        else if (test == "invalid-buffers") { invalidBuffers(); }
        else if (test == "valid-buffers") { validBuffers(); }
        else if (test == "negative-frame") { negativeFrame(); }
        else if (test == "scratch-budget") { scratchBudget(); }
        else if (test == "status-packed") { failure(false, true); }
        else if (test == "status-strided") { failure(false, false); }
        else if (test == "exception-packed") { failure(true, true); }
        else if (test == "exception-strided") { failure(true, false); }
        else if (test == "exception-create") { throwOnCreate = true; check(make() == nil, "constructor exception returns nil"); }
        else { return 2; }
        std::printf("PASS: %s\n", test.c_str());
    }
    check(liveInstances == 0, "all renderer handles released");
}
