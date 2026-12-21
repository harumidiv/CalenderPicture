//
//  CollageLayout.swift
//  CalenderPicture
//
//  ひと月の画像に貼るらくがきの置き場所を決める。シール帳のように、シールの形（切り抜いた輪郭）に沿って、
//  重ねずに乱雑に敷き詰める。
//
//  1. 絵の透明でない部分を粗いマス目にして、シールの形にする（切り抜けなかった絵は四角）
//  2. 主役の数枚を大きく、ほかを中くらい〜小さめにして強弱をつけ、大きい順に置く
//  3. 位置と角度をたくさん試し、ほかのシールや見出しにぶつからず、まわりにいちばんくっつく場所を選ぶ
//     （形のくぼみに次のシールが入り込む）。どこにも入らなければ少し小さくしてやり直す
//  4. 置き終わったら、ぶつからない範囲で1枚ずつ少しずつ大きくして、すき間を詰める
//  5. 残ったすき間に、小さなハートや星の飾りシールを詰める
//

import CoreGraphics

nonisolated enum CollageLayout {
    struct Placement: Equatable, Sendable {
        var center: CGPoint
        /// 絵を収める正方形の一辺
        var size: CGFloat
        /// 傾き（度。時計回りが正）
        var rotation: Double
    }

    /// すき間に詰める小さな飾りシール
    struct Filler: Equatable, Sendable {
        var center: CGPoint
        var size: CGFloat
        var rotation: Double
        /// 飾りの種類と色の番号（描く側で記号と色に割り当てる）
        var kind: Int
        var color: Int
    }

    struct Packing: Equatable, Sendable {
        /// 渡したシールと同じ順の置き場所
        var placements: [Placement]
        var fillers: [Filler]
        static let empty = Packing(placements: [], fillers: [])
    }

    /// シールの形。絵を収める正方形を resolution × resolution に分け、絵があるマスを true にする
    struct Shape: Equatable, Sendable {
        static let resolution = 64
        let mask: [Bool]

        /// 正方形いっぱいの四角（切り抜けなかった絵のカード）
        static let square = Shape(mask: Array(repeating: true, count: resolution * resolution))
        /// 円（飾りシール）
        static let disk: Shape = {
            let n = resolution
            let mask = (0..<(n * n)).map { index -> Bool in
                let x = CGFloat(index % n) + 0.5 - CGFloat(n) / 2, y = CGFloat(index / n) + 0.5 - CGFloat(n) / 2
                return x * x + y * y <= CGFloat(n * n) / 4
            }
            return Shape(mask: mask)
        }()

        /// 正方形に対して絵が占める割合
        var fill: CGFloat { CGFloat(mask.filter { $0 }.count) / CGFloat(mask.count) }

        /// 透明な背景の絵から形を作る（正方形の中に、縦横比を保って中央に収めたときの形）
        static func of(_ image: CGImage) -> Shape {
            let n = resolution
            var alpha = [UInt8](repeating: 0, count: n * n)
            let drawn = alpha.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
                else { return false }
                let scale = CGFloat(n) / CGFloat(max(image.width, image.height))
                let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
                context.interpolationQuality = .low
                context.draw(image, in: CGRect(x: (CGFloat(n) - width) / 2, y: (CGFloat(n) - height) / 2, width: width, height: height))
                return true
            }
            guard drawn else { return .square }
            // ビットマップのメモリは画像の上の行から並ぶ。薄いところも拾うよう、しきい値は低めにする
            let raw = alpha.map { $0 > 16 }
            guard raw.contains(true) else { return .square }
            // 星の先のような細いところが形から漏れないよう、1マスぶん外に広げる
            let mask = (0..<(n * n)).map { index -> Bool in
                let x = index % n, y = index / n
                for dy in -1...1 {
                    for dx in -1...1 {
                        let nx = x + dx, ny = y + dy
                        if nx >= 0, nx < n, ny >= 0, ny < n, raw[ny * n + nx] { return true }
                    }
                }
                return false
            }
            return Shape(mask: mask)
        }
    }

    /// 埋まり具合を数えるマス目の一辺（pt）
    static let cell: CGFloat = 3
    /// シールとシール（と見出し）のあいだに空けるすき間（pt）
    static let gap: CGFloat = 3
    /// 傾きの最大（度）
    static let maxRotation = 12.0
    /// はじめに試す大きさ: シールの面積の合計を、空いている紙の何割にするか（入らなければ1枚ずつ小さくする）
    static let coverage: CGFloat = 0.62
    /// 1枚あたりに試す置き場所の数
    static let candidates = 500

    /// シールの白いふちの太さ（MonthPoster の描き方と合わせる）
    static func outline(for size: CGFloat) -> CGFloat { max(2, size * 0.035) }

    /// `shapes` のシールを `bounds` の中に重ならないよう敷き詰める。`reserved`（見出しなど）にはかぶせない
    static func pack(_ shapes: [Shape], in bounds: CGRect, avoiding reserved: [CGRect], seed: UInt64) -> Packing {
        guard !shapes.isEmpty, bounds.width > cell * 4, bounds.height > cell * 4 else { return .empty }
        var random = SplitMix64(state: seed)
        var board = Board(bounds: bounds, reserved: reserved)

        // 大きさの強弱: 主役の数枚を大きく、ほかは中くらい〜小さめ
        let count = shapes.count
        let heroes = count == 1 ? 1 : min(3, 1 + count / 8)
        let heroIndices = Set((0..<count).shuffled(using: &random).prefix(heroes))
        let weights = (0..<count).map { index -> CGFloat in
            heroIndices.contains(index) && count > 1
                ? .random(in: 1.9...2.4, using: &random) : .random(in: 0.65...1.2, using: &random)
        }
        // 絵の面積（ふちを含めて少し大きめに数える）の合計が、空いている紙の coverage 割になる大きさ
        var footprint: CGFloat = 0
        for (shape, weight) in zip(shapes, weights) {
            footprint += min(1, shape.fill + 0.12) * weight * weight
        }
        let unit = (board.freeArea * coverage / max(footprint, 0.01)).squareRoot()
        let largest = min(bounds.width, bounds.height) * 0.72

        var placed = [Spot?](repeating: nil, count: count)
        // 大きい順に置くと、小さいシールが大きいシールのすき間に入る
        for index in (0..<count).sorted(by: { weights[$0] > weights[$1] }) {
            var size = min(unit * weights[index], largest)
            while placed[index] == nil {
                placed[index] = place(shapes[index], size: size, owner: index, on: &board, random: &random)
                size *= 0.9
                if placed[index] == nil && size < cell * 4 {
                    // ここまで小さくしても入らないことはまずないが、念のため紙の中央に置く
                    let stamp = Stamp(shape: shapes[index], size: size, rotation: 0)
                    placed[index] = Spot(size: size, stamp: stamp, column: board.columns / 2, row: board.rows / 2)
                }
            }
        }
        var spots = placed.map { $0! }

        // すき間を詰める: 1枚ずつ、ぶつからない範囲で少し大きくする（近くに少しずらしてもよい）。
        // 小さいシールばかり大きくなって強弱が消えないよう、はじめの大きさの 1.5 倍までにする
        let limits = spots.map { min($0.size * 1.5, largest) }
        for _ in 0..<14 {
            var grew = false
            for index in (0..<count).shuffled(using: &random) {
                let spot = spots[index]
                let size = spot.size * 1.06
                guard size <= limits[index] else { continue }
                board.clear(owner: index)
                let stamp = Stamp(shape: shapes[index], size: size, rotation: spot.stamp.rotation)
                let moves = [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1), (2, 0), (-2, 0), (0, 2), (0, -2)]
                if let move = moves.first(where: { board.fits(stamp.clearance, column: spot.column + $0.0, row: spot.row + $0.1) }) {
                    spots[index] = Spot(size: size, stamp: stamp, column: spot.column + move.0, row: spot.row + move.1)
                    grew = true
                }
                board.stamp(spots[index].stamp.body, column: spots[index].column, row: spots[index].row, owner: index)
            }
            if !grew { break }
        }

        // 残ったすき間に飾りシールを詰める（シールが少ない月に飾りばかりにならないよう、数は枚数に合わせる）
        var fillers: [Filler] = []
        var misses = 0
        let maxFillers = min(36, 10 + count)
        while fillers.count < maxFillers && misses < 30 {
            let size = CGFloat.random(in: 13...24, using: &random)
            if let spot = place(.disk, size: size, owner: Board.decoration, on: &board, random: &random, tries: 160) {
                fillers.append(Filler(center: board.point(column: spot.column, row: spot.row), size: size, rotation: spot.stamp.rotation,
                                      kind: .random(in: 0..<8, using: &random), color: .random(in: 0..<8, using: &random)))
                misses = 0
            } else {
                misses += 1
            }
        }
        let placements = spots.map {
            Placement(center: board.point(column: $0.column, row: $0.row), size: $0.size, rotation: $0.stamp.rotation)
        }
        return Packing(placements: placements, fillers: fillers)
    }

    /// 置いたシール1枚
    private struct Spot {
        let size: CGFloat
        let stamp: Stamp
        let column: Int, row: Int
    }

    /// 1枚を、ぶつからずにまわりへいちばんくっつく場所に置く。置けなければ nil
    private static func place(_ shape: Shape, size: CGFloat, owner: Int, on board: inout Board, random: inout SplitMix64,
                              tries: Int = candidates) -> Spot? {
        // 角度は数通りだけ用意し、それぞれの形のマス目を先に作っておく
        let stamps = (0..<3).map { _ in
            Stamp(shape: shape, size: size, rotation: .random(in: -maxRotation...maxRotation, using: &random))
        }
        var best: (stamp: Stamp, column: Int, row: Int, score: CGFloat)?
        for _ in 0..<tries {
            let stamp = stamps[Int.random(in: 0..<stamps.count, using: &random)]
            let column = Int.random(in: 0..<board.columns, using: &random)
            let row = Int.random(in: 0..<board.rows, using: &random)
            guard board.fits(stamp.clearance, column: column, row: row) else { continue }
            // まわりの輪がどれだけ埋まっているか（紙の外も埋まっているとみなす）。少しだけ乱数を混ぜて、毎回同じ形にならないように
            let score = board.contact(stamp.ring, column: column, row: row) + .random(in: 0...0.12, using: &random)
            if best == nil || score > best!.score { best = (stamp, column, row, score) }
        }
        guard let best else { return nil }
        board.stamp(best.stamp.body, column: best.column, row: best.row, owner: owner)
        return Spot(size: size, stamp: best.stamp, column: best.column, row: best.row)
    }

    /// 1つの大きさ・角度のシールが覆うマス（中心からのずれ）
    struct Stamp {
        let rotation: Double
        /// 絵と白いふち
        let body: [(Int, Int)]
        /// body にすき間を足したもの（ほかのシールとぶつからないか調べる）
        let clearance: [(Int, Int)]
        /// clearance のすぐ外側の輪（まわりにくっついているかを数える）
        let ring: [(Int, Int)]

        init(shape: Shape, size: CGFloat, rotation: Double) {
            self.rotation = rotation
            let outline = CollageLayout.outline(for: size)
            let bodySteps = Int((outline / cell).rounded(.up))
            let gapSteps = Int((gap / cell).rounded(.up))
            let radius = Int((size / 2 * 1.42 / cell).rounded(.up)) + bodySteps + gapSteps + 1
            let width = radius * 2 + 1
            var bits = [Bool](repeating: false, count: width * width)
            let n = Shape.resolution
            let radians = rotation * .pi / 180
            let cosine = cos(radians), sine = sin(radians)
            for y in 0..<width {
                for x in 0..<width {
                    // 画面上の点を、シールの傾きの逆に回して、絵の中のどこにあたるか調べる
                    let px = CGFloat(x - radius) * cell, py = CGFloat(y - radius) * cell
                    let u = px * cosine + py * sine, v = -px * sine + py * cosine
                    let mx = Int((u / size + 0.5) * CGFloat(n)), my = Int((v / size + 0.5) * CGFloat(n))
                    if mx >= 0, mx < n, my >= 0, my < n, shape.mask[my * n + mx] { bits[y * width + x] = true }
                }
            }
            func grow(_ bits: [Bool], by steps: Int) -> [Bool] {
                var current = bits
                for _ in 0..<steps {
                    var next = current
                    for y in 0..<width {
                        for x in 0..<width where !current[y * width + x] {
                            if (x > 0 && current[y * width + x - 1]) || (x < width - 1 && current[y * width + x + 1])
                                || (y > 0 && current[(y - 1) * width + x]) || (y < width - 1 && current[(y + 1) * width + x]) {
                                next[y * width + x] = true
                            }
                        }
                    }
                    current = next
                }
                return current
            }
            func offsets(_ bits: [Bool]) -> [(Int, Int)] {
                (0..<bits.count).filter { bits[$0] }.map { ($0 % width - radius, $0 / width - radius) }
            }
            let bodyBits = grow(bits, by: bodySteps)
            let clearanceBits = grow(bodyBits, by: gapSteps)
            let outer = grow(clearanceBits, by: 1)
            body = offsets(bodyBits)
            clearance = offsets(clearanceBits)
            ring = offsets(zip(outer, clearanceBits).map { $0 && !$1 })
        }
    }

    /// 紙をマス目に分けて、シールや見出しで埋まったマスを覚えておく
    private struct Board {
        /// マスの持ち主: 空き・見出し・飾り、または何枚目のシールか
        static let free = -1, reserved = -2, decoration = -3
        let origin: CGPoint
        let columns: Int, rows: Int
        var owners: [Int]

        init(bounds: CGRect, reserved: [CGRect]) {
            origin = bounds.origin
            columns = Int(bounds.width / cell)
            rows = Int(bounds.height / cell)
            owners = [Int](repeating: Board.free, count: columns * rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    let p = CGPoint(x: origin.x + (CGFloat(column) + 0.5) * cell, y: origin.y + (CGFloat(row) + 0.5) * cell)
                    if reserved.contains(where: { $0.contains(p) }) { owners[row * columns + column] = Board.reserved }
                }
            }
        }

        var freeArea: CGFloat { CGFloat(owners.filter { $0 == Board.free }.count) * cell * cell }

        func point(column: Int, row: Int) -> CGPoint {
            CGPoint(x: origin.x + (CGFloat(column) + 0.5) * cell, y: origin.y + (CGFloat(row) + 0.5) * cell)
        }

        func fits(_ offsets: [(Int, Int)], column: Int, row: Int) -> Bool {
            for (dx, dy) in offsets {
                let x = column + dx, y = row + dy
                // すき間ごと紙の中に収める
                guard x >= 0, x < columns, y >= 0, y < rows else { return false }
                if owners[y * columns + x] != Board.free { return false }
            }
            return true
        }

        func contact(_ offsets: [(Int, Int)], column: Int, row: Int) -> CGFloat {
            guard !offsets.isEmpty else { return 0 }
            var touching = 0
            for (dx, dy) in offsets {
                let x = column + dx, y = row + dy
                if x < 0 || x >= columns || y < 0 || y >= rows || owners[y * columns + x] != Board.free { touching += 1 }
            }
            return CGFloat(touching) / CGFloat(offsets.count)
        }

        mutating func stamp(_ offsets: [(Int, Int)], column: Int, row: Int, owner: Int) {
            for (dx, dy) in offsets {
                let x = column + dx, y = row + dy
                if x >= 0, x < columns, y >= 0, y < rows, owners[y * columns + x] == Board.free { owners[y * columns + x] = owner }
            }
        }

        /// そのシールが覆っていたマスを空ける
        mutating func clear(owner: Int) {
            for index in owners.indices where owners[index] == owner { owners[index] = Board.free }
        }
    }
}
