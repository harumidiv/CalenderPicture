//
//  StickerHaptics.swift
//  CalenderPicture
//
//  カレンダーのシールがペタッと貼られた瞬間の、小さな「ポコッ」という振動。
//  シールは 0.1 秒ずつずれて貼られるので「ポコ、ポコポコ…」と続く。1枚ごとに強さと硬さを少しずつ変えて、
//  泡がはじけるような揺らぎを出す。何か月分も同時に貼られて重なったときは、近すぎる振動を間引く。
//  Core Haptics で硬さ（sharpness）まで決める。使えない端末では、軽い触覚フィードバックにする。
//

import CoreHaptics
import Foundation
import UIKit

@MainActor
final class StickerHaptics {
    static let shared = StickerHaptics()

    /// これより短い間隔では鳴らさない（秒）
    static let minimumInterval = 0.07
    /// 「ポコッ」の強さの範囲（0〜1）
    static let intensity: ClosedRange<Float> = 0.5...0.75
    /// 「ポコッ」の硬さの範囲（0〜1）。低いほど丸く柔らかく、高いほどカチッと硬い。中くらいより少し低めで丸いポコッにする
    static let sharpness: ClosedRange<Float> = 0.3...0.5

    private var engine: CHHapticEngine?
    private let fallback = UIImpactFeedbackGenerator(style: .light)
    private var lastFired = Date.distantPast

    private init() {}

    /// もうすぐ貼られるときに呼ぶ（振動までの遅れを減らす）
    func prepare() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {
            fallback.prepare()
            return
        }
        guard engine == nil else { return }
        do {
            let engine = try CHHapticEngine()
            // 音は鳴らさない。使っていないあいだは自動で止め、次に鳴らすときに自動で動き出す
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            // 別のアプリに切り替えたときなどに止められても、次に鳴らすときにまた作り直す
            engine.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.engine = nil }
            }
            engine.resetHandler = { [weak self] in
                Task { @MainActor in self?.engine = nil }
            }
            try engine.start()
            self.engine = engine
        } catch {
            engine = nil
        }
    }

    /// シールが貼られた
    func stick() {
        let now = Date()
        guard now.timeIntervalSince(lastFired) >= Self.minimumInterval else { return }
        lastFired = now

        prepare()
        guard let engine else {
            fallback.impactOccurred(intensity: 0.6)
            fallback.prepare()
            return
        }
        let pop = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: .random(in: Self.intensity)),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: .random(in: Self.sharpness)),
            ],
            relativeTime: 0
        )
        do {
            let player = try engine.makePlayer(with: CHHapticPattern(events: [pop], parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            fallback.impactOccurred(intensity: 0.6)
        }
    }
}
