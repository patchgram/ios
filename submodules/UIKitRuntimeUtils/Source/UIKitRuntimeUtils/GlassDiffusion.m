#import "GlassDiffusion.h"
#import <dlfcn.h>
#import <math.h>
#import <stdint.h>

// The public UIGlassEffect API has no material-diffusion control. iOS Settings uses
// SwiftUI's glassDiffusion environment instead. Resolve its private entry points using the Swift ABI
// conventions at runtime; unavailable or incompatible runtimes retain system rendering.
typedef struct {
    const void *metadata;
    uintptr_t state;
} PGMetadataResponse;
typedef PGMetadataResponse (__attribute__((swiftcall)) *PGMetadataAccessor)(uintptr_t);
typedef void (*PGDiffusionFactory)(void * __attribute__((swift_indirect_result)), float) __attribute__((swiftcall));
typedef void (*PGDiffusionSetter)(const void *, void * __attribute__((swift_context))) __attribute__((swiftcall));

static PGDiffusionFactory diffusionFactory;
static PGDiffusionSetter diffusionSetter;
static BOOL diffusionSupported;

BOOL PatchgramGlassDiffusionSupported(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/Frameworks/SwiftUI.framework/SwiftUI", RTLD_LAZY | RTLD_LOCAL);
        if (handle == NULL) {
            return;
        }
        PGMetadataAccessor metadataAccessor = (PGMetadataAccessor)dlsym(handle, "$s7SwiftUI6_GlassV9DiffusionVMa");
        PGDiffusionFactory factory = (PGDiffusionFactory)dlsym(handle, "$s7SwiftUI6_GlassV9DiffusionV6amountyAESfFZ");
        PGDiffusionSetter setter = (PGDiffusionSetter)dlsym(handle, "$s7SwiftUI17EnvironmentValuesVAAE14glassDiffusionAA6_GlassV0F0Vvs");
        if (metadataAccessor == NULL || factory == NULL || setter == NULL) {
            return;
        }
        // Swift ABI: complete metadata request, value-witness table immediately before
        // metadata; eight function witnesses followed by size, stride and flags.
        PGMetadataResponse response = metadataAccessor(0);
        if (response.metadata == NULL || response.state != 0) {
            return;
        }
        const uintptr_t *witnesses = ((const uintptr_t * const *)response.metadata)[-1];
        if (witnesses == NULL) {
            return;
        }
        size_t size = witnesses[8];
        size_t stride = witnesses[9];
        uint32_t flags = *((const uint32_t *)&witnesses[10]);
        size_t alignment = (flags & 0xff) + 1;
        // Do not assume the private enum's layout or ownership. Only accept a small POD
        // value, which its setter can consume without any additional destruction.
        if (size == 0 || size > 128 || stride < size || stride > 128 ||
            alignment > 64 || (alignment & (alignment - 1)) != 0 || (flags & 0x10000) != 0) {
            return;
        }
        diffusionFactory = factory;
        diffusionSetter = setter;
        diffusionSupported = YES;
        // Keep the image loaded for the cached function pointers' lifetime.
    });
    return diffusionSupported;
}

BOOL PatchgramSetGlassDiffusion(void *environmentValues, float amount) {
    if (environmentValues == NULL || !PatchgramGlassDiffusionSupported()) {
        return NO;
    }
    unsigned char storage[128] __attribute__((aligned(64))) = { 0 };
    amount = isfinite(amount) ? fminf(1.0f, fmaxf(0.0f, amount)) : 0.5f;
    diffusionFactory(storage, amount);
    // The setter mutates borrowed EnvironmentValues in place and consumes the fresh
    // POD diffusion value. No environment wrapper or owned EnvironmentValues is passed.
    diffusionSetter(storage, environmentValues);
    return YES;
}
