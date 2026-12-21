//
//  CollageLayoutTests.swift
//  CalenderPictureTests
//

import CoreGraphics
import Foundation
import Testing
@testable import CalenderPicture

struct CollageLayoutTests {
    let bounds = CGRect(x: 12, y: 14, width: 336, height: 422)
    let title = CGRect(x: 0, y: 0, width: 170, height: 150)
    var reserved: [CGRect] { [title] }

    /// いろいろな形のシール（四角・円・横長の楕円）を混ぜる
    func shapes(_ count: Int) -> [CollageLayout.Shape] {
        let n = CollageLayout.Shape.resolution
        let wide = CollageLayout.Shape(mask: (0..<(n * n)).map { index in
            let x = (CGFloat(index % n) + 0.5) / CGFloat(n) - 0.5, y = (CGFloat(index / n) + 0.5) / CGFloat(n) - 0.5
            return x * x / 0.25 + y * y / 0.09 <= 1
        })
        return (0..<count).map { [CollageLayout.Shape.square, .disk, wide][$0 % 3] }
    }

    /// 細かいマス目（1pt）で、シールの絵の部分（ふちを含めない）が重なっていないか数える
    func overlappingCells(_ packing: CollageLayout.Packing, _ shapes: [CollageLayout.Shape]) -> Int {
        let columns = Int(bounds.maxX) + 1, rows = Int(bounds.maxY) + 1
        var covered = [Int](repeating: 0, count: columns * rows)
        let n = CollageLayout.Shape.resolution
        for (placement, shape) in zip(packing.placements, shapes) {
            let radians = placement.rotation * .pi / 180
            let reach = Int(placement.size * 0.75) + 1
            for dy in -reach...reach {
                for dx in -reach...reach {
                    let px = CGFloat(dx), py = CGFloat(dy)
                    let u = px * cos(radians) + py * sin(radians), v = -px * sin(radians) + py * cos(radians)
                    let mx = Int((u / placement.size + 0.5) * CGFloat(n)), my = Int((v / placement.size + 0.5) * CGFloat(n))
                    guard mx >= 0, mx < n, my >= 0, my < n, shape.mask[my * n + mx] else { continue }
                    let x = Int(placement.center.x) + dx, y = Int(placement.center.y) + dy
                    guard x >= 0, x < columns, y >= 0, y < rows else { continue }
                    covered[y * columns + x] += 1
                }
            }
        }
        return covered.filter { $0 > 1 }.count
    }

    @Test func placesEveryStickerWithoutOverlap() {
        for count in [1, 3, 6, 12, 20, 31] {
            let shapes = shapes(count)
            let packing = CollageLayout.pack(shapes, in: bounds, avoiding: reserved, seed: UInt64(count))
            #expect(packing.placements.count == count)
            #expect(overlappingCells(packing, shapes) == 0, "\(count)枚: 重なっている")
            for placement in packing.placements {
                #expect(abs(placement.rotation) <= CollageLayout.maxRotation)
                // 中心は紙の中で、見出しの上ではない
                #expect(bounds.contains(placement.center))
                #expect(!title.insetBy(dx: 2, dy: 2).contains(placement.center))
            }
        }
    }

    /// 大きさに強弱がある: 主役は小さいシールの 1.8 倍以上
    @Test func mixesLargeAndSmallStickers() {
        for count in [4, 12, 31] {
            let sizes = CollageLayout.pack(shapes(count), in: bounds, avoiding: reserved, seed: 9).placements.map(\.size)
            #expect(sizes.max()! > sizes.min()! * 1.8, "\(count)枚: 大きさの差が小さい")
        }
    }

    /// すき間なく敷き詰まる: シールと飾りで紙の大部分が埋まる（ふちとすき間のぶんは数えない）
    @Test func coversMostOfThePaper() {
        for count in [6, 20] {
            let packing = CollageLayout.pack(shapes(count), in: bounds, avoiding: reserved, seed: 2)
            #expect(!packing.fillers.isEmpty, "\(count)枚: すき間の飾りがない")
            let area = packing.placements.map { $0.size * $0.size * 0.75 }.reduce(0, +)
                + packing.fillers.map { $0.size * $0.size * 0.7 }.reduce(0, +)
            let free = bounds.width * bounds.height - 158 * 136
            #expect(area / free > 0.4, "\(count)枚: すき間が多い")
        }
    }

    /// 画像から読んだ形の上下が、絵と同じ向きになっている（上半分だけ塗った絵なら、形も上半分）
    @Test func shapeIsReadUpright() throws {
        let width = 40, height = 40
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<(height / 2) {
            for x in 0..<width { pixels[(y * width + x) * 4 + 3] = 255 }
        }
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let shape = CollageLayout.Shape.of(image)
        let n = CollageLayout.Shape.resolution
        #expect(shape.mask[(n / 8) * n + n / 2], "上のほうに形がない")
        #expect(!shape.mask[(n - 1 - n / 8) * n + n / 2], "下のほうに形がある")
    }

    @Test func sameSeedGivesSameLayout() {
        let a = CollageLayout.pack(shapes(10), in: bounds, avoiding: reserved, seed: 7)
        #expect(a == CollageLayout.pack(shapes(10), in: bounds, avoiding: reserved, seed: 7))
        #expect(a != CollageLayout.pack(shapes(10), in: bounds, avoiding: reserved, seed: 8))
    }

    @Test func noStickersForEmptyMonth() {
        #expect(CollageLayout.pack([], in: bounds, avoiding: reserved, seed: 1) == .empty)
    }
}
