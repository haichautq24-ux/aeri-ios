#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// Direct Metal port of Aeri's Kawarp animated album-art shader (`ytm-rs/src/shader.rs`,
// MIT © 2026 Better Lyrics): 2-octave simplex noise domain warp, zoom, vignette,
// saturation, contrast, per-cover dimming, and temporal dither against gradient banding.

static inline float3 mod289_3(float3 x) {
    return x - floor(x * (1.0f / 289.0f)) * 289.0f;
}

static inline float2 mod289_2(float2 x) {
    return x - floor(x * (1.0f / 289.0f)) * 289.0f;
}

static inline float3 permute3(float3 x) {
    return mod289_3(((x * 34.0f) + 1.0f) * x);
}

static inline float snoise(float2 v) {
    const float4 C = float4(0.211324865405187f, 0.366025403784439f, -0.577350269189626f, 0.024390243902439f);
    float2 i = floor(v + dot(v, C.yy));
    float2 x0 = v - i + dot(i, C.xx);
    float2 i1 = (x0.x > x0.y) ? float2(1.0f, 0.0f) : float2(0.0f, 1.0f);
    float4 x12 = x0.xyxy + C.xxzz;
    x12.xy -= i1;
    i = mod289_2(i);
    float3 p = permute3(permute3(i.y + float3(0.0f, i1.y, 1.0f)) + i.x + float3(0.0f, i1.x, 1.0f));
    float3 m = max(0.5f - float3(dot(x0, x0), dot(x12.xy, x12.xy), dot(x12.zw, x12.zw)), 0.0f);
    m = m * m;
    m = m * m;
    float3 x = 2.0f * fract(p * C.www) - 1.0f;
    float3 h = abs(x) - 0.5f;
    float3 ox = floor(x + 0.5f);
    float3 a0 = x - ox;
    m *= 1.79284291400159f - 0.85373472095314f * (a0 * a0 + h * h);
    float3 g;
    g.x = a0.x * x0.x + h.x * x0.y;
    g.yz = a0.yz * x12.xz + h.yz * x12.yw;
    return 130.0f * dot(m, g);
}

static inline float ditherHash(float3 p) {
    p = fract(p * 0.1031f);
    p += dot(p, p.zyx + 31.32f);
    return fract((p.x + p.y) * p.z);
}

[[ stitchable ]] half4 kawarpEffect(
    float2 position,
    SwiftUI::Layer layer,
    float2 size,
    float time,
    float intensity,
    float scale,
    float saturation,
    float dim,
    float contrast,
    float dither
) {
    float2 safeSize = max(size, float2(1.0f, 1.0f));
    float2 v_uv = clamp(position / safeSize, 0.0f, 1.0f);

    // Zoom in so warped edges never expose clamped borders (`shader.rs:58`)
    float safeScale = max(scale, 0.1f);
    float2 uv = (v_uv - 0.5f) / safeScale + 0.5f;

    // Two-octave simplex noise domain warp (`shader.rs:125-131`)
    float2 warp = float2(0.0f);
    if (intensity > 0.0001f) {
        float t = time * 0.05f;
        float centerWeight = 1.0f - smoothstep(0.0f, 0.7f, length(uv - 0.5f));
        float n1 = snoise(uv * 0.35f + float2(t, t * 0.7f));
        float n2 = snoise(uv * 0.35f + float2(-t * 0.8f, t * 0.5f) + float2(50.0f, 50.0f));
        float n3 = snoise(uv * 0.9f + float2(t * 1.2f, -t) + float2(100.0f, 0.0f));
        float n4 = snoise(uv * 0.9f + float2(-t, t * 1.1f) + float2(0.0f, 100.0f));
        warp = float2(n1 * 0.65f + n3 * 0.35f, n2 * 0.65f + n4 * 0.35f) * centerWeight * intensity;
    }

    float2 w = clamp(uv + warp, 0.0f, 1.0f);
    half4 sampled = layer.sample(w * safeSize);
    float3 color = float3(sampled.rgb);

    // Vignette + saturation + contrast + per-cover dim (`shader.rs:49-69`)
    float2 c = v_uv - 0.5f;
    float vignette = 1.0f - dot(c, c) * 0.3f;
    color *= vignette;
    float gray = dot(color, float3(0.299f, 0.587f, 0.114f));
    color = mix(float3(gray), color, saturation);
    color = ((color - 0.5f) * contrast + 0.5f) * dim;

    // Subtle temporal dither to eliminate gradient banding (`shader.rs:71`)
    color += (ditherHash(float3(floor(position), floor(time * 30.0f))) - 0.5f) * dither;
    color = clamp(color, 0.0f, 1.0f);

    return half4(half3(color), sampled.a);
}
