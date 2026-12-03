#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether the runtime exposes the system's per-environment glass diffusion control.
FOUNDATION_EXPORT BOOL PatchgramGlassDiffusionSupported(void);
/// Updates only the supplied SwiftUI EnvironmentValues. Never writes the system preference.
FOUNDATION_EXPORT BOOL PatchgramSetGlassDiffusion(void *environmentValues, float amount);

NS_ASSUME_NONNULL_END
