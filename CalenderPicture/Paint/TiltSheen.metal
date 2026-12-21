//
//  TiltSheen.metal
//  CalenderPicture
//
//  保存した絵に、端末の傾きに合わせた色や光を重ねる SwiftUI のシェーダー（TiltSheen.swift から使う）。
//  絵は ShaderPaint.metal で fixedTilt の向きの光を当てて描いてあるので、傾きとの差の分だけ色や光を動かす。
//

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

namespace sheen {
    /// ShaderPaint.metal の fixedTilt と同じ（保存した絵に当ててある光の向き）
    constant float2 fixedTilt = float2(-0.12, 0.05);
    /// ShaderPaint.metal の paperColor と同じ（紙の部分は光らせない）
    constant float3 paperColor = float3(0.98, 0.975, 0.965);

    float hash(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    float noise(float2 p) {
        float2 i = floor(p), f = fract(p);
        f = f * f * (3.0 - 2.0 * f);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
    }

    /// 斜めに走る光の筋（ShaderPaint.metal と同じ）
    float sweep(float2 uv, float2 tilt, float sharpness) {
        float s = (uv.x + uv.y) * 0.5 - (0.5 + tilt.x * 0.7 + tilt.y * 0.5);
        return exp(-s * s * sharpness);
    }

    /// 明るさを変えずに色相を angle（ラジアン）回す
    float3 hueRotate(float3 c, float angle) {
        float y = dot(c, float3(0.299, 0.587, 0.114));
        float i = dot(c, float3(0.596, -0.274, -0.322));
        float q = dot(c, float3(0.211, -0.523, 0.312));
        float cs = cos(angle), sn = sin(angle);
        float i2 = i * cs - q * sn, q2 = i * sn + q * cs;
        return float3(y + 0.956 * i2 + 0.621 * q2, y - 0.272 * i2 - 0.647 * q2, y - 1.106 * i2 + 1.703 * q2);
    }
}

/// kind: 1 オイルスリック（虹色が流れる） / 2 ステンドグラス（差しこむ光が動く）
[[ stitchable ]] half4 tiltSheen(float2 position, half4 color, float2 size, float2 tilt, float kind) {
    if (color.a < 0.004h) return color;
    float alpha = float(color.a);
    float3 c = float3(color.rgb) / alpha;
    // 紙の部分はそのまま
    if (distance(c, sheen::paperColor) < 0.02) return color;
    float2 uv = position / max(size, float2(1.0));
    float2 delta = tilt - sheen::fixedTilt;

    float3 rgb;
    if (kind < 1.5) {
        // 傾けた向きに沿って色相のずれ方を変え、油膜の虹色が流れて見えるようにする
        float angle = 6.28318 * (dot(uv - 0.5, delta) * 1.2 + (delta.x - delta.y) * 0.35);
        rgb = sheen::hueRotate(c, angle)
            + (sheen::sweep(uv, tilt, 40) - sheen::sweep(uv, sheen::fixedTilt, 40)) * 0.25;
    } else {
        // 光の差しこむ位置を動かす。鉛の枠は暗いので、掛け算なら暗いまま
        float glow = 1.0
            + 0.5 * (sheen::sweep(uv, tilt, 25) - sheen::sweep(uv, sheen::fixedTilt, 25))
            + 0.35 * (sheen::noise(uv * 6 + tilt * 3) - sheen::noise(uv * 6 + sheen::fixedTilt * 3));
        rgb = c * glow;
    }
    return half4(half3(saturate(rgb) * alpha), color.a);
}
