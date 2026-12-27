#include <metal_stdlib>
using namespace metal;

struct FilmShaderParams {
    float grainAmount;
    float highlightRolloff;
    float shadowDepth;
    float seed;
};

static inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static inline float3 applyFilmicShoulder(float3 color, float highlightRolloff, float shadowDepth) {
    // Gentle shadow toe anchoring so blacks stay calm and dense instead of muddy gray.
    float toeStrength = clamp(shadowDepth, 0.0, 1.0) * 0.28;
    color = mix(color, pow(max(color, 0.0), float3(1.0 + toeStrength)), smoothstep(0.45, 0.0, color));

    // AgX-inspired creamy highlight shoulder compression.
    float shoulderStrength = clamp(highlightRolloff, 0.0, 1.0) * 0.42;
    float3 excess = max(color - 0.65, 0.0);
    float3 compressed = 0.65 + excess / (1.0 + excess * (1.2 + shoulderStrength * 2.4));
    return clamp(mix(color, compressed, shoulderStrength * smoothstep(0.55, 0.95, color)), 0.0, 1.0);
}

kernel void filmicGrainAndRolloff(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant FilmShaderParams &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) {
        return;
    }

    float4 src = inTex.read(gid);
    float3 color = clamp(src.rgb, 0.0, 1.0);
    color = applyFilmicShoulder(color, params.highlightRolloff, params.shadowDepth);

    if (params.grainAmount > 0.005) {
        float luma = dot(color, float3(0.2126, 0.7152, 0.0722));
        // Concentrate organic grain in shadows and midtones; keep specular highlights clean.
        float grainMask = smoothstep(0.02, 0.24, luma) * (1.0 - smoothstep(0.68, 0.98, luma));
        float2 uv = float2(gid);
        float n1 = hash12(uv + float2(params.seed * 17.3, params.seed * 9.7));
        float n2 = hash12(uv * 0.5 + float2(params.seed * 41.1, params.seed * 13.9));
        float grain = ((n1 * 0.65 + n2 * 0.35) - 0.5) * params.grainAmount * 0.14 * grainMask;
        color = clamp(color + grain, 0.0, 1.0);
    }

    outTex.write(float4(color, src.a), gid);
}
