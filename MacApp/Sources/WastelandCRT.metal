#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

/// Authentic Fallout Pip-Boy 3000 CRT phosphor shader:
/// - Slight barrel curvature & corner bezel vignette
/// - Horizontal scanlines with subtle motion phase
/// - Optional monochrome phosphor mapping (Green / Amber / White)
/// - Analog micro-noise & phosphor bloom
[[ stitchable ]] half4 wastelandCRTEffect(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float time,
    float3 phosphorColor,
    float monochromeMix,
    float powerAmount,
    float noiseIntensity
) {
    float2 uv = position / max(size, float2(1.0));
    float2 centered = uv * 2.0 - 1.0;

    // Gentle CRT convex barrel warp
    float r2 = dot(centered, centered);
    float2 warped = centered * (1.0 + 0.055 * r2);
    float2 sampleUV = warped * 0.5 + 0.5;

    // Outside warped CRT tube bounds -> deep tube black
    if (sampleUV.x < 0.0 || sampleUV.x > 1.0 || sampleUV.y < 0.0 || sampleUV.y > 1.0) {
        return half4(0.01, 0.02, 0.01, 1.0);
    }

    // Power-on / power-off vertical beam collapse
    float p = clamp(powerAmount, 0.001, 1.0);
    if (p < 0.999) {
        float beamHalfH = max(0.008, p);
        if (abs(centered.y) > beamHalfH) {
            return half4(0.01, 0.02, 0.01, 1.0);
        }
        sampleUV.y = ((sampleUV.y - 0.5) / beamHalfH) + 0.5;
    }

    float2 samplePos = sampleUV * size;
    half4 base = layer.sample(samplePos);

    // Soft phosphor bloom from horizontal neighbors
    half4 leftS = layer.sample(samplePos - float2(1.6, 0.0));
    half4 rightS = layer.sample(samplePos + float2(1.6, 0.0));
    half4 bloom = (leftS + rightS) * 0.5h;

    half3 combinedRGB = mix(base.rgb, max(base.rgb, bloom.rgb * 0.85h), 0.35h);

    // Perceived luminance for monochrome CRT phosphor
    float luma = dot(float3(combinedRGB), float3(0.299, 0.587, 0.114));
    float boostedLuma = pow(clamp(luma * 1.18, 0.0, 1.0), 0.88);
    float3 mono = phosphorColor * boostedLuma + phosphorColor * 0.035;

    float3 rgb = mix(float3(combinedRGB), mono, monochromeMix);

    // Horizontal CRT scanlines
    float scan = 0.87 + 0.13 * sin((samplePos.y + time * 12.0) * 1.65);
    rgb *= scan;

    // Subtle analog grain
    float n = fract(sin(dot(samplePos + float2(time * 37.0, time * 17.0), float2(12.9898, 78.233))) * 43758.5453);
    rgb += (n - 0.5) * noiseIntensity * phosphorColor;

    // Convex CRT corner vignette
    float vig = clamp(1.0 - 0.28 * r2, 0.25, 1.0);
    rgb *= vig;

    // Horizontal beam flash during power transition
    if (p < 0.35) {
        rgb += phosphorColor * (0.45 * (1.0 - p / 0.35));
    }

    return half4(half3(clamp(rgb, 0.0, 1.0)), base.a);
}
