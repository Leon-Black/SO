#include <metal_stdlib>
using namespace metal;

static inline half3 mixRow3(half3 a, half3 b, half3 c, float u) {
    half t1 = half(smoothstep(0.0, 0.5, u));
    half t2 = half(smoothstep(0.5, 1.0, u));
    return mix(mix(a, b, t1), c, t2);
}

/// 九色金属着色器：将资源目录全部 9 个颜色按扭曲后的 3×3 坐标平滑混合。
[[ stitchable ]] half4 flowingGradient9(
    float2 position,
    half4 currentColor,
    float2 size,
    float time,
    half4 c1, half4 c2, half4 c3,
    half4 c4, half4 c5, half4 c6,
    half4 c7, half4 c8, half4 c9
) {
    float2 safeSize = max(size, float2(1.0));
    float2 p = (position / safeSize) * 2.0 - 1.0;
    float t = time * 0.4;

    float2 warp1 = float2(
        sin(p.y * 1.2 + t * 0.95) + cos(p.x * 1.0 - t * 0.70),
        cos(p.x * 1.4 - t * 0.85) + sin(p.y * 1.1 + t * 0.65)
    ) * 0.28;

    float2 q = p + warp1;
    float2 warp2 = float2(
        sin(q.y * 1.6 - t * 0.75 + 1.2),
        cos(q.x * 1.4 + t * 0.80 + 0.5)
    ) * 0.22;

    float2 f = clamp((q + warp2) * 0.5 + 0.5, 0.0, 1.0);

    half3 topRow = mixRow3(c1.rgb, c2.rgb, c3.rgb, f.x);
    half3 midRow = mixRow3(c4.rgb, c5.rgb, c6.rgb, f.x);
    half3 botRow = mixRow3(c7.rgb, c8.rgb, c9.rgb, f.x);
    half3 finalRGB = mixRow3(topRow, midRow, botRow, f.y);

    float grain = fract(sin(dot(position, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    finalRGB = clamp(finalRGB + half3(grain * 0.008), half3(0.0h), half3(1.0h));

    return half4(finalRGB, 1.0h);
}

static inline float orbExponent(float2 p, float2 center, float sharpness) {
    float2 d = p - center;
    return -dot(d, d) * sharpness;
}

/// 九色柔光团着色器：按等比坐标将 9 个颜色交错分布为大半径柔和光团，
/// 配合轻微液态扭曲与独立轨道缓慢漂移，消除横竖条状边界感。
[[ stitchable ]] half4 flowingOrbs9(
    float2 position,
    half4 currentColor,
    float2 size,
    float time,
    half4 c1, half4 c2, half4 c3,
    half4 c4, half4 c5, half4 c6,
    half4 c7, half4 c8, half4 c9
) {
    float2 safeSize = max(size, float2(1.0));
    float aspect = safeSize.x / safeSize.y;
    float2 uv = (position / safeSize) * 2.0 - 1.0;
    float2 p = float2(uv.x * aspect, uv.y);

    float t = time * 0.45;

    // 轻微液态坐标扰动，让光团边缘呈现自然云雾轮廓而非几何正圆
    float2 q = p + float2(
        sin(p.y * 1.35 + t * 0.62) + cos(p.x * 0.95 - t * 0.48),
        cos(p.x * 1.25 - t * 0.56) + sin(p.y * 1.05 + t * 0.44)
    ) * 0.3;

    float sx = max(aspect, 1.0);

    // 将原图上/中/下三排颜色交错分布到画布各区域，并赋予各自独立的缓慢轨道
    float2 o1 = float2(-0.62 * sx, -0.46) + float2(sin(t * 0.43 + 0.3), cos(t * 0.37 + 1.1)) * 0.36;
    float2 o4 = float2( 0.22 * sx, -0.54) + float2(cos(t * 0.39 + 2.0), sin(t * 0.47 + 0.4)) * 0.38;
    float2 o7 = float2( 0.72 * sx, -0.22) + float2(sin(t * 0.51 + 3.4), cos(t * 0.33 + 2.2)) * 0.34;

    float2 o8 = float2(-0.70 * sx,  0.16) + float2(cos(t * 0.35 + 1.5), sin(t * 0.45 + 3.8)) * 0.36;
    float2 o5 = float2( 0.02 * sx,  0.04) + float2(sin(t * 0.41 + 4.7), cos(t * 0.49 + 0.8)) * 0.42;
    float2 o2 = float2( 0.64 * sx,  0.30) + float2(cos(t * 0.44 + 5.2), sin(t * 0.36 + 1.9)) * 0.35;

    float2 o6 = float2(-0.42 * sx,  0.60) + float2(sin(t * 0.38 + 2.6), cos(t * 0.42 + 4.1)) * 0.37;
    float2 o3 = float2( 0.12 * sx,  0.66) + float2(cos(t * 0.46 + 0.9), sin(t * 0.34 + 5.0)) * 0.36;
    float2 o9 = float2( 0.60 * sx,  0.58) + float2(sin(t * 0.32 + 5.5), cos(t * 0.40 + 2.7)) * 0.34;

    float e1 = orbExponent(q, o1, 1.25);
    float e2 = orbExponent(q, o2, 4.35);
    float e3 = orbExponent(q, o3, 2.30);
    float e4 = orbExponent(q, o4, 3.20);
    float e5 = orbExponent(q, o5, 5.15);
    float e6 = orbExponent(q, o6, 3.30);
    float e7 = orbExponent(q, o7, 2.25);
    float e8 = orbExponent(q, o8, 1.35);
    float e9 = orbExponent(q, o9, 4.25);

    // 稳定归一化：先减去最大指数再求指数，确保最大权重恒为 1.0，彻底避免高衰减系数下角落归零发黑
    float maxE = max(max(max(e1, e2), max(e3, e4)), max(max(e5, e6), max(max(e7, e8), e9)));
    float w1 = exp(e1 - maxE);
    float w2 = exp(e2 - maxE);
    float w3 = exp(e3 - maxE);
    float w4 = exp(e4 - maxE);
    float w5 = exp(e5 - maxE);
    float w6 = exp(e6 - maxE);
    float w7 = exp(e7 - maxE);
    float w8 = exp(e8 - maxE);
    float w9 = exp(e9 - maxE);

    float totalWeight = w1 + w2 + w3 + w4 + w5 + w6 + w7 + w8 + w9;

    half3 finalRGB = (
        c1.rgb * half(w1) +
        c2.rgb * half(w2) +
        c3.rgb * half(w3) +
        c4.rgb * half(w4) +
        c5.rgb * half(w5) +
        c6.rgb * half(w6) +
        c7.rgb * half(w7) +
        c8.rgb * half(w8) +
        c9.rgb * half(w9)
    ) / half(totalWeight);

    float grain = fract(sin(dot(position, float2(12.9898, 78.233))) * 43758.5453) - 0.5;
    finalRGB = clamp(finalRGB + half3(grain * 0.008), half3(0.0h), half3(1.0h));

    return half4(finalRGB, 1.0h);
}
