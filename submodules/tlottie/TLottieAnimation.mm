#import <TLottieBinding/TLottieAnimation.h>

#include <cmath>
#include <cstring>
#include <limits>
#include <vector>

extern "C" {
#include "tlottie.h"
}

@implementation TLottieAnimation {
    TLottieInstance *_instance;
    std::vector<uint32_t> _scratch;
}

- (instancetype _Nullable)initWithData:(NSData * _Nonnull)data
                          fitzModifier:(TLottieFitzModifier)fitzModifier
                     colorReplacements:(NSDictionary * _Nullable)colorReplacements {
    self = [super init];
    if (self != nil) {
        try {
            uint32_t modifier = TLOTTIE_FITZ_NONE;
            switch (fitzModifier) {
                case TLottieFitzModifierNone: modifier = TLOTTIE_FITZ_NONE; break;
                case TLottieFitzModifierType12: modifier = TLOTTIE_FITZ_TYPE_12; break;
                case TLottieFitzModifierType3: modifier = TLOTTIE_FITZ_TYPE_3; break;
                case TLottieFitzModifierType4: modifier = TLOTTIE_FITZ_TYPE_4; break;
                case TLottieFitzModifierType5: modifier = TLOTTIE_FITZ_TYPE_5; break;
                case TLottieFitzModifierType6: modifier = TLOTTIE_FITZ_TYPE_6; break;
            }

            std::vector<TLottieColorReplacement> replacements;
            if (colorReplacements != nil) {
                for (NSNumber *color in colorReplacements.allKeys) {
                    NSNumber *replacement = colorReplacements[color];
                    TLottieColorReplacement item;
                    item.source_color = color.unsignedIntValue;
                    item.target_color = replacement.unsignedIntValue;
                    replacements.push_back(item);
                }
            }

            // TLOTTIE_CHANNEL_BGRA gives 0xAARRGGBB words, which is what
            // DrawingContext's premultiplied-first little-endian bitmap info
            // describes. The default, TLOTTIE_CHANNEL_RGBA, would swap red and blue
            // everywhere and fail in no other way.
            _instance = tlottie_new_with_options(
                (const uint8_t *)data.bytes,
                (size_t)data.length,
                modifier,
                nullptr,
                0,
                replacements.empty() ? nullptr : replacements.data(),
                replacements.size(),
                TLOTTIE_CHANNEL_BGRA);
            if (_instance == nullptr) {
                return nil;
            }

            const uint32_t rawFrameCount = tlottie_frame_count(_instance);
            const float rawFrameRate = tlottie_frame_rate(_instance);
            const uint32_t width = tlottie_width(_instance);
            const uint32_t height = tlottie_height(_instance);
            // Validate the source values before narrowing or clamping. Otherwise a
            // large unsigned dimension can wrap to 1 and evade the caller's policy.
            const auto maximumInt32 = std::numeric_limits<int32_t>::max();
            if (rawFrameCount > static_cast<uint32_t>(maximumInt32)
                || width > static_cast<uint32_t>(maximumInt32)
                || height > static_cast<uint32_t>(maximumInt32)
                || !std::isfinite(rawFrameRate) || rawFrameRate < 0.0f
                || static_cast<double>(rawFrameRate) > static_cast<double>(maximumInt32)) {
                return nil;
            }

            _frameCount = MAX(1, static_cast<int32_t>(rawFrameCount));
            _frameRate = MAX(1, static_cast<int32_t>(rawFrameRate));
            _duration = rawFrameRate > 0.0f ? static_cast<double>(rawFrameCount) / static_cast<double>(rawFrameRate) : 0.0;
            _dimensions = CGSizeMake(MAX(1u, width), MAX(1u, height));
        } catch (...) {
            // C++ allocation failures must not propagate into Swift. Returning
            // nil also releases any handle already assigned to this instance.
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    if (_instance != nullptr) {
        tlottie_drop(_instance);
        _instance = nullptr;
    }
}

- (BOOL)renderFrameWithIndex:(int32_t)index
                        into:(uint8_t * _Nonnull)buffer
                       width:(int32_t)width
                      height:(int32_t)height
                 bytesPerRow:(int32_t)bytesPerRow {
    // Match the RLottie boundary checks before any signed-to-size_t conversion.
    if (buffer == nullptr || width <= 0 || height <= 0 || bytesPerRow <= 0
        || static_cast<size_t>(width) > static_cast<size_t>(bytesPerRow) / sizeof(uint32_t)
        || static_cast<size_t>(height) > std::numeric_limits<size_t>::max() / static_cast<size_t>(bytesPerRow)) {
        return NO;
    }

    const size_t bufferSize = static_cast<size_t>(height) * static_cast<size_t>(bytesPerRow);
    if (_instance == nullptr || index < 0) {
        std::memset(buffer, 0, bufferSize);
        return NO;
    }

    try {
        const size_t pixelCount = static_cast<size_t>(width) * static_cast<size_t>(height);
        const size_t packedBytesPerRow = static_cast<size_t>(width) * sizeof(uint32_t);
        const bool canRenderIntoBuffer = static_cast<size_t>(bytesPerRow) == packedBytesPerRow
            && reinterpret_cast<uintptr_t>(buffer) % alignof(uint32_t) == 0;
        int32_t status;
        if (canRenderIntoBuffer) {
            status = tlottie_render(_instance, static_cast<float>(index), width, height,
                                    reinterpret_cast<uint32_t *>(buffer), pixelCount, 1);
        } else {
            // The Rust renderer checks its budget after this wrapper's scratch
            // allocation. Keep the fork's fixed 36 MiB ceiling here as well,
            // including unaligned packed destinations.
            constexpr size_t maximumScratchBytes = 36 * 1024 * 1024;
            if (pixelCount > maximumScratchBytes / sizeof(uint32_t)) {
                std::memset(buffer, 0, bufferSize);
                return NO;
            }
            if (_scratch.size() < pixelCount) {
                // Release the old buffer first so vector growth cannot exceed
                // the budget or retain both old and replacement allocations.
                std::vector<uint32_t>().swap(_scratch);
                _scratch.resize(pixelCount);
            }
            status = tlottie_render(_instance, static_cast<float>(index), width, height,
                                    _scratch.data(), pixelCount, 1);
            if (status == TLOTTIE_OK) {
                for (int32_t y = 0; y < height; y++) {
                    std::memcpy(buffer + static_cast<size_t>(y) * static_cast<size_t>(bytesPerRow),
                                _scratch.data() + static_cast<size_t>(y) * static_cast<size_t>(width),
                                packedBytesPerRow);
                }
            }
        }
        if (status == TLOTTIE_OK) {
            return YES;
        }
    } catch (...) {
        // Includes scratch allocation failures. Rust panics abort at the C ABI
        // boundary and cannot be caught here; parser/render limits remain
        // enforced inside Rust.
    }

    // A failed render may have left partial pixels or mutated renderer state.
    tlottie_drop(_instance);
    _instance = nullptr;
    std::memset(buffer, 0, bufferSize);
    return NO;
}

@end
