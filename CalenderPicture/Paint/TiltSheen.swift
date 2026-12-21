//
//  TiltSheen.swift
//  CalenderPicture
//
//  カードを表示している間、端末の傾きに合わせて絵の色や光を動かす（Kuttuke の RareEffect と同じ仕組み）。
//  保存した絵はそのままで、上から TiltSheen.metal のシェーダーをかける。
//

import CoreMotion
import SwiftUI

extension PaintStyle {
    /// 傾けたときの光り方（TiltSheen.metal の tiltSheen の kind と合わせる）。光らない塗り方は nil
    var sheenKind: Float? {
        switch self {
        case .oilSlick: 1
        case .stainedGlass: 2
        case .popArt: 3
        case .pixelArt: 4
        default: nil
        }
    }
}

extension View {
    /// 傾けると光る塗り方なら、端末の傾きに合わせて色や光を動かす。
    /// `.resizable().scaledToFit()` の直後に付け、ビューの大きさが絵と同じになるようにする
    func tiltSheen(_ style: PaintStyle?) -> some View {
        modifier(TiltSheenModifier(kind: style?.sheenKind))
    }
}

private struct TiltSheenModifier: ViewModifier {
    let kind: Float?

    func body(content: Content) -> some View {
        if let kind {
            TimelineView(.animation) { context in
                let tilt = TiltMotion.shared.tilt(at: context.date.timeIntervalSinceReferenceDate)
                content.visualEffect { content, proxy in
                    content.colorEffect(ShaderLibrary.tiltSheen(
                        .float2(proxy.size),
                        .float2(tilt.x, tilt.y),
                        .float(kind)
                    ))
                }
            }
            .onAppear { TiltMotion.shared.start() }
            .onDisappear { TiltMotion.shared.stop() }
        } else {
            content
        }
    }
}

/// 端末の傾き。今の持ち方をゆっくり基準に取り込み、どんな姿勢でも「傾けた分だけ」光が動くようにする
final class TiltMotion {
    static let shared = TiltMotion()

    private let manager = CMMotionManager()
    /// 傾きを使っている画面の数。0 になったら止める
    private var clientCount = 0
    private var baseline: CMAcceleration?
    private var currentTilt: SIMD2<Float> = .zero

    private init() {}

    func start() {
        clientCount += 1
        guard clientCount == 1, manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            MainActor.assumeIsolated { self?.update(gravity) }
        }
    }

    func stop() {
        clientCount = max(0, clientCount - 1)
        guard clientCount == 0 else { return }
        manager.stopDeviceMotionUpdates()
        baseline = nil
        currentTilt = .zero
    }

    /// 現在の傾き（おおむね -1...1）。ジャイロのない環境（シミュレータ）では、見た目を確認できるようゆっくり揺らす
    func tilt(at time: TimeInterval) -> SIMD2<Float> {
        guard manager.isDeviceMotionAvailable else {
            return SIMD2(Float(sin(time * 0.9) * 0.6), Float(cos(time * 0.7) * 0.4))
        }
        return currentTilt
    }

    private func update(_ gravity: CMAcceleration) {
        var base = baseline ?? gravity
        // 約3秒かけて今の持ち方に馴染ませる
        let follow = 0.006
        base.x += (gravity.x - base.x) * follow
        base.y += (gravity.y - base.y) * follow
        baseline = base

        let gain = 2.4
        let target = SIMD2(
            Float(min(max((gravity.x - base.x) * gain, -1), 1)),
            Float(min(max((gravity.y - base.y) * gain, -1), 1))
        )
        // センサーの細かい揺れで光がちらつかないよう、少しなめらかにする
        currentTilt += (target - currentTilt) * 0.3
    }
}
