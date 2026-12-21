//
//  CollageLayout.swift
//  CalenderPicture
//
//  ひと月の画像に貼るらくがきの置き場所を決める。絵どうしは重ねない。
//  少ない月は、ばらばらに見えるよう乱数で傾けて置く。候補をいくつも試して、重ならずに、ほかの絵や紙の端に
//  いちばん寄せられる場所を選ぶ。全部置けなければ少し小さくしてやり直す。見出しなどの場所にはかぶせない。
//  枚数が多い月は、シール帳のようにマス目へすき間なく敷き詰める（`mosaic`）。
//

import CoreGraphics

nonisolated enum CollageLayout {
    struct Placement: Equatable {
        var center: CGPoint
        /// 正方形の一辺（絵はこの中に収める）
        var size: CGFloat
        /// 傾き（度）
        var rotation: Double
    }

    /// 1枚あたりに試す置き場所の候補数。多いほど隙間なく埋まる
    static let candidates = 240
    /// はじめに試す大きさ: 絵の面積の合計を、空いている紙の面積の何倍にするか（置けなければ少しずつ小さくする）
    static let coverage: CGFloat = 0.85
    /// 絵と絵（と見出し）のあいだに必ず空けるすき間
    static let gap: CGFloat = 6
    /// 傾きの最大（度）
    static let maxRotation = 10.0
    /// `count` 枚を `bounds` の中に、重ならないようばらばらに置く。`reserved`（見出しなど）にもかぶせない。
    /// 全部置けるまで、大きさを少しずつ小さくしてやり直す
    static func place(count: Int, in bounds: CGRect, avoiding reserved: [CGRect], seed: UInt64) -> [Placement] {
        guard count > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        let freeArea = bounds.width * bounds.height - reserved.reduce(0) { total, area in
            let overlap = area.intersection(bounds)
            return total + (overlap.isNull ? 0 : overlap.width * overlap.height)
        }
        // 枚数が少ないほど大きく（紙の幅の 6 割まで）
        var base = min((max(freeArea, 1) * coverage / CGFloat(count)).squareRoot(), bounds.width * 0.6)
        for _ in 0..<40 {
            if let placed = attempt(count: count, base: base, in: bounds, avoiding: reserved, seed: seed) { return placed }
            base *= 0.96
        }
        // ここまで小さくしても置けないことはまずないが、念のためマス目に並べる
        return mosaic(count: count, in: bounds, avoiding: reserved, seed: seed).placements
    }

    /// 1つの大きさで全部を重ならないように置けるか試す。置けなければ nil
    private static func attempt(count: Int, base: CGFloat, in bounds: CGRect, avoiding reserved: [CGRect],
                                seed: UInt64) -> [Placement]? {
        var random = SplitMix64(state: seed)
        // 大きい絵から置くと、小さい絵が隙間に入ってきれいに詰まる
        let sizes = (0..<count).map { _ in base * .random(in: 0.85...1.15, using: &random) }.sorted(by: >)
        var placed: [Placement] = []
        var occupied: [CGRect] = reserved
        for size in sizes {
            var best: (placement: Placement, frame: CGRect, score: CGFloat)?
            for _ in 0..<candidates {
                let rotation = Double.random(in: -maxRotation...maxRotation, using: &random)
                let half = extent(size: size, rotation: rotation)
                let area = bounds.insetBy(dx: half, dy: half)
                guard area.width >= 0, area.height >= 0 else { continue }
                let center = candidate(half: half, area: area, next: occupied, random: &random)
                let frame = CGRect(x: center.x - half, y: center.y - half, width: half * 2, height: half * 2)
                guard area.insetBy(dx: -0.01, dy: -0.01).contains(center) else { continue }
                // 傾けた絵がおさまる四角どうしが、すき間ぶん離れていること
                guard !occupied.contains(where: { distance(frame, $0) < gap - 0.01 || $0.intersects(frame) }) else { continue }
                // ほかの絵や紙の端にできるだけ寄せる（まん中にぽつんと置くと、あとの絵の場所がなくなる）
                let edge = min(frame.minX - bounds.minX, bounds.maxX - frame.maxX, frame.minY - bounds.minY, bounds.maxY - frame.maxY)
                let nearest = occupied.reduce(edge) { min($0, distance(frame, $1)) }
                let placement = Placement(center: center, size: size, rotation: rotation)
                if best == nil || -nearest > best!.score { best = (placement, frame, -nearest) }
            }
            guard let best else { return nil }
            placed.append(best.placement)
            occupied.append(best.frame)
        }
        return placed.shuffled(using: &random)
    }

    /// 置き場所の候補。半分は紙の中のどこか、残りは紙の端か、すでに置いた絵（見出し）のとなりにぴったり付ける
    private static func candidate(half: CGFloat, area: CGRect, next occupied: [CGRect],
                                  random: inout SplitMix64) -> CGPoint {
        let anywhere = CGPoint(x: .random(in: area.minX...area.maxX, using: &random),
                               y: .random(in: area.minY...area.maxY, using: &random))
        guard Bool.random(using: &random), let anchor = occupied.randomElement(using: &random) else {
            // 紙の端に付ける
            switch Int.random(in: 0..<5, using: &random) {
            case 0: return CGPoint(x: area.minX, y: anywhere.y)
            case 1: return CGPoint(x: area.maxX, y: anywhere.y)
            case 2: return CGPoint(x: anywhere.x, y: area.minY)
            case 3: return CGPoint(x: anywhere.x, y: area.maxY)
            default: return anywhere
            }
        }
        let offset = half + gap
        let slideX = CGFloat.random(in: (anchor.minX - half)...(anchor.maxX + half), using: &random)
        let slideY = CGFloat.random(in: (anchor.minY - half)...(anchor.maxY + half), using: &random)
        switch Int.random(in: 0..<4, using: &random) {
        case 0: return CGPoint(x: anchor.maxX + offset, y: slideY)
        case 1: return CGPoint(x: anchor.minX - offset, y: slideY)
        case 2: return CGPoint(x: slideX, y: anchor.maxY + offset)
        default: return CGPoint(x: slideX, y: anchor.minY - offset)
        }
    }

    /// 2つの四角のあいだの距離（重なっていれば 0）
    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = max(0, b.minX - a.maxX, a.minX - b.maxX)
        let dy = max(0, b.minY - a.maxY, a.minY - b.maxY)
        return hypot(dx, dy)
    }

    /// 一辺 `size` の正方形を `rotation` 度傾けたときに、すっぽりおさまる正方形の半分の幅
    static func extent(size: CGFloat, rotation: Double) -> CGFloat {
        let radians = rotation * .pi / 180
        return size / 2 * (abs(cos(radians)) + abs(sin(radians)))
    }

    // MARK: - パズルのように敷き詰める

    /// この枚数以上なら、シール帳のように重ねずにすき間なく敷き詰める（少ない月は、ばらばらに貼るほうが映える）
    static let mosaicThreshold = 10
    /// 敷き詰めるときの、絵と絵のすき間（シールの白いふちどうしがほぼ接するくらい）
    static let mosaicGap: CGFloat = 2

    struct Mosaic: Equatable {
        /// 絵を置く場所（count 枚ぶん。大きいマスと小さいマスが混ざり、重ならない）
        var placements: [Placement]
        /// 絵が余らなかった空きマス（飾りを置く）。ふつうは 0 か 1
        var spares: [CGRect]
    }

    /// `count` 枚を、マス目に重ならないようすき間なく敷き詰める。ところどころを 2×2・3×3 の大きいマスにして、
    /// 余るはずのマスを吸収する（2×2 で小さいマス 3 つぶん、3×3 で 8 つぶん）。`reserved`（見出しなど）にかかるマスは使わない
    static func mosaic(count: Int, in bounds: CGRect, avoiding reserved: [CGRect], seed: UInt64) -> Mosaic {
        guard count > 0, bounds.width > 0, bounds.height > 0 else { return Mosaic(placements: [], spares: []) }
        var random = SplitMix64(state: seed)
        // 列の数と大きいマスの数の組み合わせを試し、空きマスがいちばん少なくなるものを選ぶ
        var plans: [(grid: MosaicGrid, large: Int, medium: Int, spare: Int)] = []
        for columns in 3...10 {
            let grid = MosaicGrid(bounds: bounds, columns: columns, reserved: reserved)
            let extra = grid.freeCount - count
            guard extra >= 0 else { continue }
            for large in 0...2 where large * 8 <= extra && grid.columns >= 3 {
                // 大きいマスばかりにならないよう、半分までにする
                let medium = min((extra - large * 8) / 3, max(0, count / 2 - large))
                plans.append((grid, large, medium, extra - large * 8 - medium * 3))
            }
        }
        // 空きが少ない順。ただし全部同じ大きさだと単調なので、空きが 1 つ出ても大きいマスが混ざるほうを選ぶ。
        // 同じなら大きいマスが少ないほう（小さい絵がたくさん並ぶほうがシール帳らしい）
        func cost(_ plan: (grid: MosaicGrid, large: Int, medium: Int, spare: Int)) -> (Int, Int) {
            (plan.spare + (plan.large + plan.medium == 0 ? 2 : 0), plan.large + plan.medium)
        }
        plans.sort { cost($0) < cost($1) }

        var best: (tiles: [CGRect], spares: [CGRect])?
        for plan in plans.prefix(6) {
            // 大きいマスがうまく収まる並びを、何通りか試す
            for _ in 0..<12 {
                let result = layTiles(plan.grid, large: plan.large, medium: plan.medium, count: count, random: &random)
                if best == nil || result.spares.count < best!.spares.count { best = result }
                if best!.spares.count <= plan.spare { break }
            }
            if best!.spares.count <= 1 { break }
        }
        guard let best else { return Mosaic(placements: [], spares: []) }
        // どの日が大きいマスになるかは乱数で混ぜる
        let tiles = best.tiles.shuffled(using: &random)
        let placements = tiles.map {
            Placement(center: CGPoint(x: $0.midX, y: $0.midY), size: min($0.width, $0.height) - mosaicGap, rotation: 0)
        }
        return Mosaic(placements: placements, spares: best.spares)
    }

    /// 3×3 と 2×2 の大きいマスを乱数の位置に置けるだけ置き、残りを小さいマスで埋める
    private static func layTiles(_ grid: MosaicGrid, large: Int, medium: Int, count: Int,
                                 random: inout SplitMix64) -> (tiles: [CGRect], spares: [CGRect]) {
        var used = grid.reservedCells
        var tiles: [CGRect] = []
        for (span, wanted) in [(3, large), (2, medium)] {
            guard grid.columns >= span, grid.rows >= span else { continue }
            var corners = (0...(grid.rows - span)).flatMap { row in (0...(grid.columns - span)).map { (column: $0, row: row) } }
            corners.shuffle(using: &random)
            var placed = 0
            for corner in corners where placed < wanted && tiles.count < count {
                let cells = (0..<span).flatMap { dy in (0..<span).map { dx in grid.index(corner.column + dx, corner.row + dy) } }
                guard cells.allSatisfy({ !used[$0] }) else { continue }
                for cell in cells { used[cell] = true }
                tiles.append(grid.rect(column: corner.column, row: corner.row, span: span))
                placed += 1
            }
        }
        // 残りの空きマスを小さいマスで埋め、絵が足りなくなったら飾りの場所にする
        var spares: [CGRect] = []
        for row in 0..<grid.rows {
            for column in 0..<grid.columns where !used[grid.index(column, row)] {
                if tiles.count < count {
                    tiles.append(grid.rect(column: column, row: row, span: 1))
                } else {
                    spares.append(grid.rect(column: column, row: row, span: 1))
                }
            }
        }
        return (tiles, spares)
    }

    /// 紙を正方形のマス目に分けたもの。縦に余った分は上下に均等に空ける
    private struct MosaicGrid {
        let origin: CGPoint
        let cell: CGFloat
        let columns: Int, rows: Int
        /// 見出しなどにかかって使えないマス
        let reservedCells: [Bool]

        init(bounds: CGRect, columns: Int, reserved: [CGRect]) {
            let cell = bounds.width / CGFloat(columns)
            let rows = Int(bounds.height / cell)
            let origin = CGPoint(x: bounds.minX, y: bounds.minY + (bounds.height - CGFloat(rows) * cell) / 2)
            self.cell = cell
            self.columns = columns
            self.rows = rows
            self.origin = origin
            var cells = Array(repeating: false, count: columns * rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    let rect = CGRect(x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(row) * cell, width: cell, height: cell)
                    // マスの 1/4 以上が見出しにかかるなら使わない
                    cells[row * columns + column] = reserved.contains { area in
                        let overlap = rect.intersection(area)
                        return !overlap.isNull && overlap.width * overlap.height > cell * cell * 0.25
                    }
                }
            }
            reservedCells = cells
        }

        var freeCount: Int { reservedCells.filter { !$0 }.count }

        func index(_ column: Int, _ row: Int) -> Int { row * columns + column }

        func rect(column: Int, row: Int, span: Int) -> CGRect {
            CGRect(x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(row) * cell,
                   width: cell * CGFloat(span), height: cell * CGFloat(span))
        }
    }
}
