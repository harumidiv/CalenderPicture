//
//  StickerHaptics.swift
//  CalenderPicture
//
//  カレンダーのシールがペタッと貼られた瞬間の、小さな振動。
//  シールは 0.1 秒ずつずれて貼られるので「ペタ、ペタ、ペタ…」と続く。何か月分も同時に貼られて重なったときは、
//  近すぎる振動を間引く。UIKit の触覚フィードバックなので、設定でシステムの触覚をオフにしていれば振動しない。
//

import Foundation
import UIKit

@MainActor
final class StickerHaptics {
    static let shared = StickerHaptics()

    /// これより短い間隔では鳴らさない（秒）
    static let minimumInterval = 0.07
    /// 振動の強さ（0〜1）。シールは小さいので控えめにする
    static let intensity: CGFloat = 0.4

    private let generator = UIImpactFeedbackGenerator(style: .soft)
    private var lastFired = Date.distantPast

    private init() {}

    /// もうすぐ貼られるときに呼ぶ（振動までの遅れを減らす）
    func prepare() {
        generator.prepare()
    }

    /// シールが貼られた
    func stick() {
        let now = Date()
        guard now.timeIntervalSince(lastFired) >= Self.minimumInterval else { return }
        lastFired = now
        generator.impactOccurred(intensity: Self.intensity)
        generator.prepare()
    }
}
