#include <metal_stdlib>
using namespace metal;

// MARK: - Vertex I/O

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

// Fullscreen triangle strip quad (4 vertices, no vertex buffer needed)
vertex VertexOut fullscreenQuadVertex(uint vertexID [[vertex_id]]) {
    const float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    const float2 uvs[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };
    VertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.uv = uvs[vertexID];
    return out;
}

// MARK: - Uniform Structures (16-byte aligned to match Swift SIMD structs)

struct LayerUniforms {
    float4 panZoomRot;          // x: panX, y: panY, z: zoom, w: rotationRadians
    float4 crop;                // x: left, y: right, z: top, w: bottom
    float4 visualFlags;         // x: opacity, y: cornerRadius, z: mirrorX (0/1), w: chromaEnabled (0/1)
    float4 chromaKeyColor;      // rgb: keyColor, w: similarity
    float4 chromaParams;        // x: smoothness, y: spillSuppression, z: exposure, w: contrast
    float4 colorGrade;          // x: saturation, y: temperature, z: gamma, w: aspectRatio
};

struct TransitionUniforms {
    int transitionType;         // 0=Cut, 1=Fade, 2=WipeLeft, 3=WipeRight, 4=Slide, 5=Zoom, 6=DipBlack
    float progress;             // 0.0 ... 1.0
    float ftbProgress;          // 0.0 ... 1.0 Fade to Black
    float feather;              // Soft edge width for wipes
};

struct MatteUniforms {
    float4 color;
    float time;
    float mode;                 // 0 = solid matte, 1 = SMPTE HD color bars
    float2 padding;
};

// MARK: - Helpers

inline float3 rgbToYCbCr(float3 rgb) {
    float y  =  0.2126 * rgb.r + 0.7152 * rgb.g + 0.0722 * rgb.b;
    float cb = -0.1146 * rgb.r - 0.3854 * rgb.g + 0.5000 * rgb.b;
    float cr =  0.5000 * rgb.r - 0.4542 * rgb.g - 0.0458 * rgb.b;
    return float3(y, cb, cr);
}

inline float4 applyChromaKey(float4 color, float3 keyRGB, float similarity, float smoothness, float spill) {
    float3 ycc = rgbToYCbCr(color.rgb);
    float3 keyYcc = rgbToYCbCr(keyRGB);
    float chromaDist = distance(ycc.yz, keyYcc.yz);

    float baseMask = chromaDist - similarity;
    float alpha = pow(clamp(baseMask / max(0.001, smoothness), 0.0, 1.0), 1.35);

    // Spill suppression pulls keyed color saturation toward luma near edges
    float spillVal = pow(clamp(baseMask / max(0.001, smoothness * 2.2), 0.0, 1.0), 1.5);
    float luma = dot(color.rgb, float3(0.2126, 0.7152, 0.0722));
    float3 despill = mix(float3(luma), color.rgb, mix(1.0, spillVal, spill));

    return float4(despill, color.a * alpha);
}

inline float3 applyColorGrade(float3 rgb, float exposure, float contrast, float saturation, float temperature, float gammaVal) {
    // Exposure in stops
    float3 c = rgb * exp2(exposure);

    // Temperature shift (warm/cool)
    c.r *= (1.0 + temperature * 0.14);
    c.b *= (1.0 - temperature * 0.14);

    // Contrast around mid-gray
    c = (c - 0.5) * contrast + 0.5;

    // Saturation
    float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = mix(float3(luma), c, saturation);

    // Gamma
    c = pow(max(c, float3(0.0)), float3(1.0 / max(0.1, gammaVal)));
    return clamp(c, 0.0, 1.0);
}

// MARK: - 1. Bi-Planar NV12 (Camera / VideoToolbox) -> BGRA Zero-Copy Shader

fragment float4 nv12ToBGRAFragment(
    VertexOut in [[stage_in]],
    texture2d<float, access::sample> lumaTex [[texture(0)]],
    texture2d<float, access::sample> chromaTex [[texture(1)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float y = lumaTex.sample(s, in.uv).r;
    float2 cbcr = chromaTex.sample(s, in.uv).rg - float2(0.5, 0.5);

    // Rec.709 video range conversion
    float yScaled = (y - (16.0 / 255.0)) * 1.16438;
    float r = yScaled + 1.79274 * cbcr.y;
    float g = yScaled - 0.21325 * cbcr.x - 0.53291 * cbcr.y;
    float b = yScaled + 2.11240 * cbcr.x;

    return float4(clamp(float3(r, g, b), 0.0, 1.0), 1.0);
}

// MARK: - 2. Procedural SMPTE HD Color Bars / Solid Matte Generator

fragment float4 testPatternFragment(
    VertexOut in [[stage_in]],
    constant MatteUniforms &u [[buffer(0)]]
) {
    if (u.mode < 0.5) {
        return u.color;
    }

    float2 uv = in.uv;
    float3 col = float3(0.05);

    if (uv.y < 0.67) {
        // Top 75% SMPTE bars: White, Yellow, Cyan, Green, Magenta, Red, Blue
        int idx = clamp(int(uv.x * 7.0), 0, 6);
        const float3 bars[7] = {
            float3(0.75, 0.75, 0.75),
            float3(0.75, 0.75, 0.00),
            float3(0.00, 0.75, 0.75),
            float3(0.00, 0.75, 0.00),
            float3(0.75, 0.00, 0.75),
            float3(0.75, 0.00, 0.00),
            float3(0.00, 0.00, 0.75)
        };
        col = bars[idx];
    } else if (uv.y < 0.76) {
        // Castellation bar
        int idx = clamp(int(uv.x * 7.0), 0, 6);
        const float3 sub[7] = {
            float3(0.00, 0.00, 0.75),
            float3(0.07, 0.07, 0.07),
            float3(0.75, 0.00, 0.75),
            float3(0.07, 0.07, 0.07),
            float3(0.00, 0.75, 0.75),
            float3(0.07, 0.07, 0.07),
            float3(0.75, 0.75, 0.75)
        };
        col = sub[idx];
    } else {
        // PLUGE & White reference + subtle animated scan pulse to prove 60fps live heartbeat
        if (uv.x < 0.18) col = float3(0.0, 0.13, 0.30);
        else if (uv.x < 0.36) col = float3(1.0, 1.0, 1.0);
        else if (uv.x < 0.54) col = float3(0.20, 0.0, 0.42);
        else if (uv.x < 0.75) col = float3(0.07, 0.07, 0.07);
        else if (uv.x < 0.80) col = float3(0.03, 0.03, 0.03);
        else if (uv.x < 0.85) col = float3(0.07, 0.07, 0.07);
        else if (uv.x < 0.90) col = float3(0.11, 0.11, 0.11);
        else col = float3(0.07, 0.07, 0.07);

        // Animated heartbeat bar inside bottom band
        float pulseX = fract(u.time * 0.25);
        if (abs(uv.x - pulseX) < 0.012 && uv.y > 0.94) {
            col = float3(0.15, 0.85, 0.45);
        }
    }

    return float4(col, 1.0);
}

// MARK: - 3. Composite Layer Shader (Transform, Crop, Rounded PiP, Chroma Key, Color Grade)

fragment float4 layerCompositeFragment(
    VertexOut in [[stage_in]],
    texture2d<float, access::sample> srcTex [[texture(0)]],
    constant LayerUniforms &u [[buffer(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);

    float2 centered = in.uv - 0.5;
    // Apply pan
    centered -= float2(u.panZoomRot.x * 0.5, -u.panZoomRot.y * 0.5);

    // Apply rotation with aspect correction
    float aspect = max(0.1, u.colorGrade.w);
    float rot = u.panZoomRot.w;
    if (abs(rot) > 0.0001) {
        float c = cos(-rot);
        float sn = sin(-rot);
        float2 p = float2(centered.x * aspect, centered.y);
        p = float2(p.x * c - p.y * sn, p.x * sn + p.y * c);
        centered = float2(p.x / aspect, p.y);
    }

    // Apply zoom
    float zoom = max(0.05, u.panZoomRot.z);
    float2 sampleUV = (centered / zoom) + 0.5;

    // Optional horizontal mirror
    if (u.visualFlags.z > 0.5) {
        sampleUV.x = 1.0 - sampleUV.x;
    }

    // Bounds & Crop check
    float minX = u.crop.x;
    float maxX = 1.0 - u.crop.y;
    float minY = u.crop.z;
    float maxY = 1.0 - u.crop.w;

    if (sampleUV.x < minX || sampleUV.x > maxX || sampleUV.y < minY || sampleUV.y > maxY) {
        discard_fragment();
    }

    // Rounded corners SDF for clean Picture-in-Picture framing
    float radius = u.visualFlags.y;
    float cornerAlpha = 1.0;
    if (radius > 0.001) {
        float2 boxCenter = float2((minX + maxX) * 0.5, (minY + maxY) * 0.5);
        float2 halfSize = float2((maxX - minX) * 0.5, (maxY - minY) * 0.5);
        float2 q = abs(sampleUV - boxCenter) - (halfSize - float2(radius / aspect, radius));
        float dist = length(max(q, 0.0)) - radius;
        cornerAlpha = 1.0 - smoothstep(-0.003, 0.003, dist);
        if (cornerAlpha <= 0.001) discard_fragment();
    }

    float4 texColor = srcTex.sample(s, sampleUV);

    // Chroma key (Green/Blue screen)
    if (u.visualFlags.w > 0.5) {
        texColor = applyChromaKey(
            texColor,
            u.chromaKeyColor.rgb,
            u.chromaKeyColor.w,
            u.chromaParams.x,
            u.chromaParams.y
        );
    }

    // Color grading
    texColor.rgb = applyColorGrade(
        texColor.rgb,
        u.chromaParams.z,
        u.chromaParams.w,
        u.colorGrade.x,
        u.colorGrade.y,
        u.colorGrade.z
    );

    texColor.a *= u.visualFlags.x * cornerAlpha;
    return texColor;
}

// MARK: - 4. Broadcast Program Transition Shader (PVW <-> PGM + FTB)

fragment float4 transitionFragment(
    VertexOut in [[stage_in]],
    texture2d<float, access::sample> pgmTex [[texture(0)]],
    texture2d<float, access::sample> pvwTex [[texture(1)]],
    constant TransitionUniforms &u [[buffer(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float t = clamp(u.progress, 0.0, 1.0);
    float4 result;

    switch (u.transitionType) {
        case 0: // Cut
            result = (t < 0.5) ? pgmTex.sample(s, uv) : pvwTex.sample(s, uv);
            break;

        case 1: // Mix / Fade (Dissolve)
            result = mix(pgmTex.sample(s, uv), pvwTex.sample(s, uv), t);
            break;

        case 2: { // Wipe Left
            float edge = 1.0 - t;
            float feather = max(0.002, u.feather);
            float mask = smoothstep(edge - feather, edge + feather, uv.x);
            result = mix(pgmTex.sample(s, uv), pvwTex.sample(s, uv), mask);
            break;
        }

        case 3: { // Wipe Right
            float edge = t;
            float feather = max(0.002, u.feather);
            float mask = 1.0 - smoothstep(edge - feather, edge + feather, uv.x);
            result = mix(pgmTex.sample(s, uv), pvwTex.sample(s, uv), mask);
            break;
        }

        case 4: { // Slide Push Left
            if (uv.x < 1.0 - t) {
                result = pgmTex.sample(s, float2(uv.x + t, uv.y));
            } else {
                result = pvwTex.sample(s, float2(uv.x - (1.0 - t), uv.y));
            }
            break;
        }

        case 5: { // Broadcast Zoom Crossfade
            float2 pgmUV = (uv - 0.5) / (1.0 + t * 0.35) + 0.5;
            float2 pvwUV = (uv - 0.5) / (1.35 - t * 0.35) + 0.5;
            result = mix(pgmTex.sample(s, pgmUV), pvwTex.sample(s, pvwUV), t);
            break;
        }

        case 6: { // Dip to Black
            if (t < 0.5) {
                float k = 1.0 - (t * 2.0);
                result = float4(pgmTex.sample(s, uv).rgb * k, 1.0);
            } else {
                float k = (t - 0.5) * 2.0;
                result = float4(pvwTex.sample(s, uv).rgb * k, 1.0);
            }
            break;
        }

        default:
            result = mix(pgmTex.sample(s, uv), pvwTex.sample(s, uv), t);
            break;
    }

    // Apply Master Fade To Black (FTB)
    result.rgb *= (1.0 - clamp(u.ftbProgress, 0.0, 1.0));
    result.a = 1.0;
    return result;
}
