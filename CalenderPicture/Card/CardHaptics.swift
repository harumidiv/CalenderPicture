//
//  CardHaptics.swift
//  CalenderPicture
//
//  カードの山をめくるときの振動。実物のカードをめくる感じに合わせて2段にする。
//  指を離してカードが横へ抜けるときに軽い「スッ」、山に差し込まれたときに少し重い「トン」。
//  引っぱっている途中で、めくれる距離を超えた・戻ったときは小さな「カチッ」で知らせる。
//  UIKit の触覚フィードバックを使うので、設定でシステムの触覚をオフにしていれば振動しない。
//

import UIKit

@MainActor
final class CardHaptics {
    private let slide = UIImpactFeedbackGenerator(style: .soft)
    private let land = UIImpactFeedbackGenerator(style: .rigid)
    private let tick = UISelectionFeedbackGenerator()

    /// スワイプを始めたときに呼ぶ（振動までの遅れを減らす）
    func prepare() {
        slide.prepare()
        land.prepare()
        tick.prepare()
    }

    /// めくれる距離を超えた・戻った
    func crossedThreshold() {
        tick.selectionChanged()
        tick.prepare()
    }

    /// 指を離して、カードが山から横へ抜けていく
    func pullOut() {
        slide.impactOccurred(intensity: 0.55)
        land.prepare()
    }

    /// カードが山に差し込まれた（次へなら一番後ろ、前へなら一番上）
    func tuckIn() {
        land.impactOccurred(intensity: 0.7)
    }
}
