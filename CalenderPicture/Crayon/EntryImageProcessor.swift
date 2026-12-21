//
//  EntryImageProcessor.swift
//  CalenderPicture
//
//  登録する写真を選んだ塗り方（PaintStyle）の絵に変換し、保存用のデータにする。数秒かかるのでメインスレッド外で呼ぶ。
//

import UIKit

/// 塗り方を選ぶ前の下ごしらえを済ませた写真。塗り方を変えて描き直すときは使い回す（下ごしらえは重い）
/// 中身は作った後に変えないので、スレッドをまたいで渡してよい
nonisolated struct PreparedPhoto: @unchecked Sendable {
    /// 保存する元写真（向き補正・縮小済み）
    let original: CGImage
    let canvas: CrayonFilter.Canvas
}

nonisolated enum EntryImageProcessor {
    /// クレヨン変換に渡す写真の長辺
    static let crayonInputLongSide: CGFloat = 1200
    /// 保存する元写真の長辺
    static let originalLongSide: CGFloat = 2048
    /// 保存するキャラクター画像の長辺
    static let characterLongSide: CGFloat = 1024
    static let jpegQuality: CGFloat = 0.85

    /// 写真ライブラリから読んだデータを変換する。フルサイズには展開せず、縮小しながら読み込む。失敗したら nil。
    static func process(data: Data, style: PaintStyle = .current) -> EncodedEntryImages? {
        guard let original = ImageDownsampler.downsample(data, maxPixelSize: originalLongSide) else { return nil }
        return process(original: original, style: style)
    }

    /// 変換・エンコードに失敗したら nil。
    static func process(_ image: UIImage, style: PaintStyle = .current) -> EncodedEntryImages? {
        guard let original = image.uprightCGImage(maxSize: originalLongSide) else { return nil }
        return process(original: original, style: style)
    }

    /// 写真ライブラリから読んだデータを、塗り方の変換に渡す大きさの画像にする（見比べ画面用）。失敗したら nil。
    static func paintInput(data: Data) -> CGImage? {
        ImageDownsampler.downsample(data, maxPixelSize: originalLongSide).flatMap(paintInput(original:))
    }

    private static func paintInput(original: CGImage) -> CGImage? {
        UIImage(cgImage: original).uprightCGImage(maxSize: crayonInputLongSide)
    }

    /// 写真ライブラリから読んだデータを読み込み、下ごしらえまで済ませる。失敗したら nil。
    static func prepare(data: Data) -> PreparedPhoto? {
        ImageDownsampler.downsample(data, maxPixelSize: originalLongSide).flatMap(prepare(original:))
    }

    /// 下ごしらえ済みの写真を塗り方の絵に変換する。失敗したら nil。
    static func process(_ photo: PreparedPhoto, style: PaintStyle) -> EncodedEntryImages? {
        style.apply(canvas: photo.canvas).flatMap { encode(original: photo.original, crayon: $0, style: style) }
    }

    private static func prepare(original: CGImage) -> PreparedPhoto? {
        paintInput(original: original).map { PreparedPhoto(original: original, canvas: CrayonFilter.canvas(for: $0)) }
    }

    /// 元写真（向き補正・縮小済み）から変換入力を作って変換する。
    private static func process(original: CGImage, style: PaintStyle) -> EncodedEntryImages? {
        prepare(original: original).flatMap { process($0, style: style) }
    }

    static func encode(original: CGImage, crayon: CrayonResult, style: PaintStyle? = nil) -> EncodedEntryImages? {
        guard let drawing = UIImage(cgImage: crayon.drawing).jpegData(compressionQuality: jpegQuality),
              let originalData = UIImage(cgImage: original).jpegData(compressionQuality: jpegQuality)
        else { return nil }
        func png(_ image: CGImage?) -> Data? {
            image
                .flatMap { UIImage(cgImage: $0).uprightCGImage(maxSize: characterLongSide) }
                .flatMap { UIImage(cgImage: $0).pngData() }
        }
        return EncodedEntryImages(drawing: drawing, original: originalData,
                                  character: png(crayon.character), cutout: png(crayon.photoCutout), style: style)
    }
}
