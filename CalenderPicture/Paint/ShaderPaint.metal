//
//  ShaderPaint.metal
//  CalenderPicture
//
//  アニメ調・切り絵・ドット絵・版画・ポップアート・水彩・オイルスリック・ステンドグラスの塗り方。どれも 1 ピクセルずつ独立に描く。
//  入力はすべて同じ: 0 写真 / 1 少しぼかした写真 / 2 主役のマスク / 3 ぼかした主役のマスク、出力は 4 番。
//
//  線の太さや模様の細かさは、長辺 676px の絵を基準にした「基準ピクセル」で決めている（res = 基準ピクセルでの大きさ）。
//  テクスチャは 0 行目が上なので、uv.y は下に向かって増える。
//

#include <metal_stdlib>
using namespace metal;

/// ShaderPaintFilter.Params と同じ並び
struct ShaderPaintParams {
    /// 出力の大きさ（px）
    float2 size;
    /// 基準ピクセル 1 つが何 px か
    float scale;
};

constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);

// MARK: - 共通の道具

static float lum(float3 c) { return dot(c, float3(0.299, 0.587, 0.114)); }

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}

static float fbm(float2 p) {
    float s = 0, a = 0.5;
    for (int i = 0; i < 4; i++) { s += a * noise(p); p *= 2.03; a *= 0.5; }
    return s;
}

/// 彩度を s 倍にする
static float3 saturated(float3 c, float s) { return saturate(mix(float3(lum(c)), c, s)); }

static float3 rgb(texture2d<float> t, float2 uv) { return t.sample(linearSampler, uv).rgb; }
static float gray(texture2d<float> t, float2 uv) { return t.sample(linearSampler, uv).r; }

/// r 基準ピクセルおきに 5×5 点を平均する
static float3 blur(texture2d<float> t, float2 uv, float r, float2 px) {
    float3 s = 0;
    for (int x = -2; x <= 2; x++)
        for (int y = -2; y <= 2; y++) s += rgb(t, uv + float2(x, y) * r * px);
    return s / 25.0;
}

/// ソーベルで測った明るさ（color = true）またはマスクの勾配の大きさ
static float sobel(texture2d<float> t, float2 uv, float r, float2 px, bool color) {
    float v[9];
    for (int i = 0; i < 9; i++) {
        float2 o = float2(i % 3 - 1, i / 3 - 1) * r * px;
        v[i] = color ? lum(rgb(t, uv + o)) : gray(t, uv + o);
    }
    float gx = -v[0] - 2 * v[3] - v[6] + v[2] + 2 * v[5] + v[8];
    float gy = -v[0] - 2 * v[1] - v[2] + v[6] + 2 * v[7] + v[8];
    return length(float2(gx, gy));
}

/// 主役の外に敷く紙の色。どの塗り方でも同じ色にする（CrayonFilter.paperColor と同じ）
constant float3 paperColor = float3(0.98, 0.975, 0.965);


static float bayer2(float2 a) { a = floor(a); return fract(a.x / 2.0 + a.y * a.y * 0.75); }
static float bayer4(float2 a) { return bayer2(0.5 * a) * 0.25 + bayer2(a); }

/// 斜めに走る光の筋（Kuttuke の RareEffect と同じ計算。こちらは静止画なので傾きは固定で渡す）
static float sweep(float2 uv, float2 tilt, float sharpness) {
    float s = (uv.x + uv.y) * 0.5 - (0.5 + tilt.x * 0.7 + tilt.y * 0.5);
    return exp(-s * s * sharpness);
}

/// 絵に差しこむ光の向き（Kuttuke では端末の傾き）
constant float2 fixedTilt = float2(-0.12, 0.05);

/// ボロノイ。x: いちばん近い点までの距離、y: 2番目に近い点までの距離、zw: いちばん近い点（セルの中心）
static float4 voronoi(float2 p) {
    float2 n = floor(p), f = fract(p);
    float d1 = 8, d2 = 8;
    float2 center = 0;
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 g = float2(i, j);
            float2 o = float2(hash(n + g), hash(n + g + 19.7));
            float2 r = g + o - f;
            float d = dot(r, r);
            if (d < d1) { d2 = d1; d1 = d; center = n + g + o; }
            else if (d < d2) { d2 = d; }
        }
    }
    return float4(sqrt(d1), sqrt(d2), center);
}

// どのカーネルにも共通の引数と前置き
#define PAINT_KERNEL(name) \
kernel void name(texture2d<float, access::sample> photo [[texture(0)]], \
                 texture2d<float, access::sample> soft [[texture(1)]], \
                 texture2d<float, access::sample> mask [[texture(2)]], \
                 texture2d<float, access::sample> softMask [[texture(3)]], \
                 texture2d<float, access::write> output [[texture(4)]], \
                 constant ShaderPaintParams &params [[buffer(0)]], \
                 uint2 gid [[thread_position_in_grid]])

#define PAINT_BEGIN \
    if (gid.x >= output.get_width() || gid.y >= output.get_height()) return; \
    float2 uv = (float2(gid) + 0.5) / params.size; \
    float2 res = params.size / params.scale; \
    float2 px = 1.0 / res; \
    float2 fp = uv * res; \
    (void)fp; /* 使わないカーネルもあるので未使用の警告を抑える */

#define PAINT_END(color) output.write(float4(saturate(color), 1.0), gid);

// MARK: - アニメ調

/// 色は少しぼかした写真、明暗は大きくぼかした写真から決め、影をつながった少数の硬い塊にする。
/// 内側の線は強い境目だけにして、主役の外側の線を太くする
PAINT_KERNEL(paintCel) {
    PAINT_BEGIN
    float3 c = rgb(soft, uv);
    float l = lum(blur(soft, uv, 3, px));
    float3 chroma = c / max(lum(c), 0.05);
    // 影・地の色・ハイライトの 3 段。ハイライトはいちばん明るい所だけ
    float level = mix(0.4, 0.68, smoothstep(0.33, 0.36, l));
    level = mix(level, 0.92, smoothstep(0.76, 0.79, l));
    float3 color = saturated(saturate(chroma * level), 1.35);
    // 影は少し青みに寄せる
    color *= mix(float3(0.88, 0.9, 1.06), float3(1), smoothstep(0.33, 0.36, l));

    float m = smoothstep(0.4, 0.6, gray(mask, uv));
    float edge = smoothstep(0.3, 0.5, sobel(soft, uv, 2, px, true)) * m;
    float outline = smoothstep(0.15, 0.4, sobel(mask, uv, 3, px, false));
    color = mix(paperColor, color, m);
    color = mix(color, float3(0.14, 0.11, 0.16), max(edge * 0.85, outline));
    PAINT_END(color)
}

// MARK: - 切り絵

/// 色紙の色。写真の色にいちばん近い紙を選ぶ（灰色に濁らないよう、はっきりした色だけ）
constant float3 craftPapers[12] = {
    float3(0.86, 0.33, 0.24),  // 朱
    float3(0.95, 0.56, 0.25),  // 橙
    float3(0.92, 0.75, 0.3),   // 山吹
    float3(0.45, 0.63, 0.34),  // 若草
    float3(0.18, 0.4, 0.33),   // 深緑
    float3(0.52, 0.74, 0.86),  // 空色
    float3(0.18, 0.27, 0.46),  // 紺
    float3(0.94, 0.64, 0.67),  // 桃
    float3(0.66, 0.58, 0.8),   // 藤
    float3(0.64, 0.47, 0.32),  // 茶
    float3(0.97, 0.92, 0.79),  // 生成り
    float3(0.25, 0.23, 0.27),  // 消炭
};

static float3 nearestPaper(float3 c) {
    float3 best = craftPapers[0];
    float bestDistance = INFINITY;
    for (int i = 0; i < 12; i++) {
        float3 d = c - craftPapers[i];
        if (dot(d, d) < bestDistance) { bestDistance = dot(d, d); best = craftPapers[i]; }
    }
    return best;
}

/// 何枚目の色紙か（0 = 台紙、1〜3 = 主役を明るさで分けた層）
static float paperLayer(texture2d<float> soft, texture2d<float> softMask, float2 q, float2 px) {
    if (gray(softMask, q) < 0.5) return 0;
    return 1 + floor(clamp(lum(blur(soft, q, 5, px)), 0.0, 0.999) * 3);
}

/// 明るさで切り分けた 3 層を、それぞれ写真の色に近い色紙で切って重ね、上の層が下の層に影を落とす
PAINT_KERNEL(paintPaperCut) {
    PAINT_BEGIN
    // 紙をはさみで切ったような、少しガタつく切り口
    float2 q = uv + (float2(noise(uv * 30), noise(uv * 30 + 5)) - 0.5) * 4 * px;
    float layer = paperLayer(soft, softMask, q, px);
    // 光は左上から。左上の層のほうが高ければ、ここはその影
    float above = paperLayer(soft, softMask, q + float2(-5, -6) * px, px);

    float3 color;
    if (layer < 0.5) {
        color = paperColor;
    } else {
        // 大きくぼかした色で紙を選ぶので、細かな色の違いで紙が細切れにならない
        color = nearestPaper(saturated(blur(soft, q, 8, px), 1.5));
        // 上の層ほど少し明るい紙
        color *= 0.9 + 0.05 * layer;
        // 色紙の繊維
        color *= 0.95 + 0.05 * fbm(fp / 3);
    }
    if (above > layer) color *= layer < 0.5 ? 0.8 : 0.66;
    PAINT_END(color)
}

// MARK: - ドット絵

/// マス目に区切って色数を 5 段に減らし、主役の外側にドット 1 つぶんの黒い縁をつける（Kuttuke の RareEffect と同じ描き方）。
/// ドットの左上を明るく、右下を暗くして粒を立たせる
PAINT_KERNEL(paintPixelArt) {
    PAINT_BEGIN
    // 長辺を 50 ドットに分ける
    const float cell = max(res.x, res.y) / 50;
    float2 p = floor(fp / cell);
    float2 center = (p + 0.5) * cell * px;
    float2 spacing = cell * px;
    bool inside = gray(mask, center) > 0.5;
    bool neighbor = false;
    const float2 sides[4] = { float2(1, 0), float2(-1, 0), float2(0, 1), float2(0, -1) };
    for (int i = 0; i < 4; i++) neighbor = neighbor || gray(mask, center + sides[i] * spacing) > 0.5;

    float3 color = paperColor;
    if (inside) {
        float3 c = floor(saturated(rgb(soft, center), 1.2) * 5 + 0.5) / 5;
        float2 f = fract(fp / cell);
        c *= (f.x < 0.12 || f.y < 0.12) ? 1.08 : ((f.x > 0.88 || f.y > 0.88) ? 0.88 : 1.0);
        color = c;
    } else if (neighbor) {
        color = float3(0.1, 0.1, 0.12);
    }
    PAINT_END(color)
}

// MARK: - 版画

constant float3 woodblockInks[8] = {
    float3(0.13, 0.2, 0.36),   // 藍
    float3(0.82, 0.3, 0.2),    // 朱
    float3(0.85, 0.65, 0.3),   // 黄土
    float3(0.5, 0.6, 0.45),    // 若竹
    float3(0.95, 0.9, 0.78),   // 生成り
    float3(0.9, 0.66, 0.6),    // 薄紅
    float3(0.16, 0.14, 0.13),  // 墨
    float3(0.55, 0.72, 0.82),  // 水色
};

/// 主役を決まった色のインクだけで刷る。濃いインクの面には、明るさの等高線に沿った彫り跡（紙の色の溝）を入れ、
/// 形に沿って曲がる彫りで明暗を表す。真っ暗な所は彫らずに墨の塊として残す
PAINT_KERNEL(paintWoodblock) {
    PAINT_BEGIN
    float3 c = saturated(rgb(soft, uv), 1.3);
    float3 ink = woodblockInks[0];
    float best = INFINITY;
    for (int i = 0; i < 8; i++) {
        float3 d = c - woodblockInks[i];
        if (dot(d, d) < best) { best = dot(d, d); ink = woodblockInks[i]; }
    }
    float m = smoothstep(0.4, 0.6, gray(mask, uv));

    // 彫り: 明るさの等高線に沿った溝。明るい所ほど太く、彫り始めと終わりは木目のノイズで揺らす
    float l = lum(blur(soft, uv, 2, px));
    float band = fract(l * 11 + (fbm(fp / 25) - 0.5) * 0.6);
    // 彫るのは藍・墨などの濃いインクの面だけ（明るいインクの面は平らなまま残す）
    float width = smoothstep(0.12, 0.55, l) * 0.4 * step(lum(ink), 0.4);
    float cut = 1 - smoothstep(width - 0.06, width + 0.06, abs(band - 0.5) * 2);
    cut *= step(0.05, width);

    float grain = noise(float2(uv.x * 14, uv.y * 260) + noise(uv * 8) * 3);
    ink *= (0.93 + 0.07 * grain) * (0.96 + 0.04 * fbm(fp / 4));
    ink = mix(ink, paperColor, cut * 0.9);
    float3 color = mix(paperColor, ink, m);
    float edge = smoothstep(0.2, 0.4, sobel(soft, uv, 1.6, px, true)) * m;
    float outline = smoothstep(0.12, 0.35, sobel(mask, uv, 2.5, px, false));
    color = mix(color, float3(0.12, 0.12, 0.16), max(edge, outline) * 0.9);
    PAINT_END(color)
}

// MARK: - ポップアート

/// 角度 angle・間隔 pitch の網点で、量 amount のインクが乗っているか（0〜1）。
/// 半分を超えると点がつながり、白い穴が小さくなっていく
static float halftoneDot(float2 fp, float angle, float amount, float pitch) {
    float2x2 rotation = float2x2(float2(cos(angle), -sin(angle)), float2(sin(angle), cos(angle)));
    float2 f = fract(rotation * fp / pitch) - 0.5;
    float radius = sqrt(saturate(amount)) * 0.72;
    return 1 - smoothstep(radius - 0.06, radius + 0.06, length(f));
}

constant float3 popInks[5] = {
    float3(0.9, 0.12, 0.16),   // 赤
    float3(1.0, 0.84, 0.1),    // 黄
    float3(0.12, 0.6, 0.38),   // 緑
    float3(0.1, 0.36, 0.8),    // 青
    float3(0.95, 0.45, 0.6),   // 桃
};
/// popInks の色相（0〜1）
constant float popInkHues[5] = { 0.0, 0.14, 0.4, 0.6, 0.94 };

/// 色相（0〜1）
static float hueOf(float3 c) {
    float maxC = max(c.r, max(c.g, c.b)), minC = min(c.r, min(c.g, c.b));
    float d = max(maxC - minC, 1e-4);
    float h = maxC == c.r ? (c.g - c.b) / d : (maxC == c.g ? 2 + (c.b - c.r) / d : 4 + (c.r - c.g) / d);
    return fract(h / 6);
}

/// アメコミ風。鮮やかな所は原色のベタ、くすんだ所は 1 色の網点（明るいほど小さい点）、暗い所は黒。太い輪郭
PAINT_KERNEL(paintPopArt) {
    PAINT_BEGIN
    float3 c = rgb(soft, uv);
    float l = lum(c);
    float sat = (max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b))) / max(max(c.r, max(c.g, c.b)), 0.01);
    // 色相がいちばん近いインク
    float hue = hueOf(c);
    float3 ink = popInks[0];
    float best = INFINITY;
    for (int i = 0; i < 5; i++) {
        float d = abs(hue - popInkHues[i]);
        d = min(d, 1 - d);
        if (d < best) { best = d; ink = popInks[i]; }
    }
    // 暗い黄色は草や葉のオリーブ色なので緑で刷る
    if (all(ink == popInks[1]) && l < 0.5) ink = popInks[2];
    float darkness = 1 - l;
    float3 color;
    if (darkness > 0.82) {
        color = float3(0.07, 0.06, 0.1);
    } else if (sat > 0.6 && darkness > 0.25) {
        color = ink;
    } else {
        // くすんだ色・肌は網点。色味のない所は黒の網点
        float3 dotInk = sat < 0.15 ? float3(0.07, 0.06, 0.1) : ink;
        color = mix(float3(1), dotInk, halftoneDot(fp, 0.785, smoothstep(0.12, 0.8, darkness), 8));
    }

    float m = smoothstep(0.4, 0.6, gray(mask, uv));
    float edge = smoothstep(0.28, 0.48, sobel(soft, uv, 1.5, px, true)) * m;
    float outline = smoothstep(0.12, 0.35, sobel(mask, uv, 3.5, px, false));
    color = mix(paperColor, color, m);
    color = mix(color, float3(0.07, 0.06, 0.1), max(edge, outline));
    PAINT_END(color)
}

// MARK: - 水彩

/// 透明な絵の具を重ねた水彩。薄い 1 回目の塗りを全体に、暗い所にだけ 2 回目を重ね、いちばん明るい所は紙を残す。
/// 塗りの縁は揺らいでにじみ、所々で絵の具が縁にたまって濃くなる。細い鉛筆の線で形を拾う
PAINT_KERNEL(paintWatercolor) {
    PAINT_BEGIN
    // にじみ: 場所ごとに少しずらして、塗りの境目をさまよわせる
    float2 wander = (float2(fbm(uv * 7), fbm(uv * 7 + 3.1)) - 0.5) * 14 * px;
    float2 q = uv + wander;
    float l = lum(blur(soft, q, 3, px));
    // 色味は大きくぼかした写真から取り、明るさをそろえておく（濃さは塗り重ねる回数で決める）
    float3 hueColor = saturated(blur(soft, q, 5, px), 1.3);
    float3 pigment = saturate(hueColor / max(lum(hueColor), 0.05) * 0.6);

    // 塗り重ね: 1 回目は全体、2 回目は中間より暗い所、3 回目は影だけ。いちばん明るい所は紙を残す
    float wash = 0.45 + 0.4 * smoothstep(0.62, 0.58, l) + 0.4 * smoothstep(0.38, 0.34, l);
    wash *= smoothstep(0.9, 0.84, l);
    // 顔料の粒（ざらつき）と、大きなむら
    wash *= (0.85 + 0.25 * fbm(fp / 2.2)) * (0.85 + 0.3 * fbm(uv * 3));
    // 所々、塗り重ねの縁に絵の具がたまって濃くなる
    float rim = (1 - smoothstep(0.0, 0.025, abs(l - 0.6))) + (1 - smoothstep(0.0, 0.025, abs(l - 0.36)));
    wash *= 1 + 0.6 * saturate(rim) * smoothstep(0.4, 0.6, fbm(uv * 5 + 9));
    float3 paint = paperColor * exp(log(max(pigment, 0.04)) * wash * 1.3);

    // 鉛筆の線: 強い境目だけを細く薄く
    float pencil = smoothstep(0.3, 0.55, sobel(soft, uv, 1, px, true)) * 0.45;
    paint = mix(paint, float3(0.3, 0.29, 0.32), pencil);
    // 紙の凹凸
    paint *= 0.975 + 0.025 * fbm(fp * 0.7);

    // 主役の縁も、にじんだように揺らぐ
    float m = smoothstep(0.42, 0.58, gray(softMask, uv + wander * 1.5));
    float3 color = mix(paperColor, paint, m);
    PAINT_END(color)
}

// MARK: - オイルスリック

/// 水たまりに浮いた油膜のような、うねる虹色（Kuttuke の RareEffect と同じ計算）。
/// ノイズでノイズをゆがめて渦を巻いた油膜の厚みにし、厚みで干渉色を決める
PAINT_KERNEL(paintOilSlick) {
    PAINT_BEGIN
    float3 c = rgb(photo, uv);
    float l = lum(c);
    // 縦横比で模様が伸びないよう、長辺を 1 にした座標で模様を作る
    float2 a = fp / max(res.x, res.y);
    float2 p = a * 2.5;
    float2 w = float2(fbm(p), fbm(p + 5.2));
    float thickness = fbm(p + w * 2) * 2 + dot(a - 0.5, fixedTilt) * 2 + l * 0.6;
    float3 film = 0.5 + 0.5 * cos(6.28318 * (thickness * 1.6 + float3(0, 0.33, 0.67)));
    float3 slick = mix(c, c * 0.35 + film * 0.8, 0.56) + sweep(uv, fixedTilt, 40) * 0.25;

    float m = smoothstep(0.4, 0.6, gray(mask, uv));
    float3 color = mix(paperColor, saturate(slick), m);
    PAINT_END(color)
}

// MARK: - ステンドグラス

/// ボロノイで区切ったステンドグラス（Kuttuke の RareEffect と同じ描き方）。
/// セルの中心の色でガラスを塗り、鉛の枠で区切る。主役の縁にも鉛の枠をつける
PAINT_KERNEL(paintStainedGlass) {
    PAINT_BEGIN
    // 長辺を 1 にした座標で、長辺に 13 枚ほどのガラスを並べる
    float longSide = max(res.x, res.y);
    float scale = 13.4;
    float4 v = voronoi(fp / longSide * scale);
    float2 cellUV = v.zw / scale * longSide * px;
    float3 glass = gray(mask, cellUV) > 0.1 ? rgb(soft, cellUV) : rgb(soft, uv);
    glass = saturated(glass, 1.5) * 1.1;
    glass *= 0.75 + 0.5 * noise(uv * 6 + fixedTilt * 3) + sweep(uv, fixedTilt, 25) * 0.5;
    float outline = smoothstep(0.12, 0.35, sobel(mask, uv, 2.5, px, false));
    float lead = max(1 - smoothstep(0.03, 0.07, v.y - v.x), outline);
    float3 stained = saturate(mix(glass, float3(0.12, 0.11, 0.1), lead));

    // 主役の外は紙。縁の鉛の枠だけは主役の外側にも少しはみ出す
    float m = smoothstep(0.4, 0.6, gray(mask, uv));
    float3 color = mix(paperColor, stained, max(m, outline));
    PAINT_END(color)
}
