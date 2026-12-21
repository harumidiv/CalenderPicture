//
//  CollageLayoutTests.swift
//  CalenderPictureTests
//

import CoreGraphics
import Testing
@testable import CalenderPicture

struct CollageLayoutTests {
    let bounds = CGRect(x: 12, y: 14, width: 336, height: 422)
    let title = CGRect(x: 0, y: 0, width: 200, height: 150)
    var reserved: [CGRect] { [title] }

    /// 傾けた絵がおさまる四角
    func frame(_ placement: CollageLayout.Placement) -> CGRect {
        let half = CollageLayout.extent(size: placement.size, rotation: placement.rotation)
        return CGRect(x: placement.center.x - half, y: placement.center.y - half, width: half * 2, height: half * 2)
    }

    @Test func placesEveryStickerOnThePaperWithoutOverlap() {
        for count in [1, 3, 5, 9, 12] {
            for seed: UInt64 in [1, 42, 99] {
                let placements = CollageLayout.place(count: count, in: bounds, avoiding: reserved, seed: seed)
                #expect(placements.count == count)
                let frames = placements.map(frame)
                for (i, a) in frames.enumerated() {
                    #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(a), "\(count)枚: 紙からはみ出している")
                    #expect(!a.intersects(title), "\(count)枚: 見出しにかかっている")
                    #expect(abs(placements[i].rotation) <= CollageLayout.maxRotation)
                    for b in frames[(i + 1)...] {
                        #expect(!a.intersects(b), "\(count)枚: 重なっている")
                    }
                }
            }
        }
    }

    /// 重ねなくても、少ない月の絵は小さくなりすぎない
    @Test func fewStickersStayLarge() {
        for (count, minimum) in [(1, 150.0), (4, 90.0), (9, 60.0)] {
            let placements = CollageLayout.place(count: count, in: bounds, avoiding: reserved, seed: 5)
            #expect(placements.map(\.size).min()! > minimum, "\(count)枚で小さすぎる")
        }
    }

    @Test func sameSeedGivesSameLayout() {
        let a = CollageLayout.place(count: 8, in: bounds, avoiding: reserved, seed: 7)
        #expect(a == CollageLayout.place(count: 8, in: bounds, avoiding: reserved, seed: 7))
        #expect(a != CollageLayout.place(count: 8, in: bounds, avoiding: reserved, seed: 8))
    }

    @Test func noStickersForEmptyMonth() {
        #expect(CollageLayout.place(count: 0, in: bounds, avoiding: reserved, seed: 1).isEmpty)
    }

    // MARK: - 敷き詰め

    @Test func mosaicPlacesEveryStickerWithoutOverlap() {
        for count in [10, 17, 24, 31] {
            let mosaic = CollageLayout.mosaic(count: count, in: bounds, avoiding: reserved, seed: 11)
            #expect(mosaic.placements.count == count, "\(count)枚")
            let rects = mosaic.placements.map {
                CGRect(x: $0.center.x - $0.size / 2, y: $0.center.y - $0.size / 2, width: $0.size, height: $0.size)
            }
            for (i, a) in rects.enumerated() {
                #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(a), "紙からはみ出している")
                #expect(a.intersection(title).isNull || a.intersection(title).width * a.intersection(title).height < a.width * a.height * 0.25)
                for b in rects[(i + 1)...] {
                    #expect(a.intersection(b).isNull || a.intersection(b).width < 0.5 || a.intersection(b).height < 0.5, "重なっている")
                }
                #expect(mosaic.placements[i].rotation == 0)
            }
        }
    }

    /// シール帳のように、大きいマスと小さいマスが混ざり、空きマスはほとんど残らない
    @Test func mosaicMixesTileSizesAndLeavesFewGaps() {
        for count in 10...31 {
            let mosaic = CollageLayout.mosaic(count: count, in: bounds, avoiding: reserved, seed: UInt64(count))
            let sizes = Set(mosaic.placements.map { Int($0.size.rounded()) })
            #expect(sizes.count >= 2, "\(count)枚: 大きさが1種類しかない")
            #expect(mosaic.spares.count <= 1, "\(count)枚: 空きマスが\(mosaic.spares.count)個")
        }
    }

    @Test func mosaicSameSeedGivesSameLayout() {
        let a = CollageLayout.mosaic(count: 15, in: bounds, avoiding: reserved, seed: 7)
        #expect(a == CollageLayout.mosaic(count: 15, in: bounds, avoiding: reserved, seed: 7))
        #expect(a != CollageLayout.mosaic(count: 15, in: bounds, avoiding: reserved, seed: 8))
    }
}
