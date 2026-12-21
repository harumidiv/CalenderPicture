//
//  RegistrationView.swift
//  CalenderPicture
//
//  選んだ写真を塗り方の絵に変換し、確認してから登録する。確認しながら塗り方を変えて描き直せる。
//

import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct RegistrationView: View {
    let day: DayKey
    let item: PhotosPickerItem
    var onFinish: () -> Void

    /// 塗り方ごとの変換結果
    private enum Rendered {
        case ready(EncodedEntryImages, drawing: UIImage, original: UIImage)
        case failed
    }

    @Environment(\.modelContext) private var modelContext
    /// 選んだ塗り方は次に登録するときの初期値にもなる
    @AppStorage(PaintStyle.storageKey) private var style: PaintStyle = .defaultStyle
    /// 下ごしらえ済みの写真（塗り方を変えるたびに使い回す）
    @State private var photo: PreparedPhoto?
    @State private var loadFailed = false
    /// 描き終えた塗り方（塗り方を戻したときに描き直さない）
    @State private var rendered: [PaintStyle: Rendered] = [:]
    @State private var showsOriginal = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                stylePicker
            }
            .padding(.vertical)
            .navigationTitle(day.date().formatted(.dateTime.year().month().day().locale(Locale(identifier: "ja_JP"))))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル", action: onFinish)
                        .accessibilityIdentifier("registration-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("登録", action: register)
                        .disabled(!isReady)
                        .accessibilityIdentifier("registration-register")
                }
            }
            .alert("保存できませんでした", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled()
        .task(id: style) { await convert(style) }
    }

    @ViewBuilder
    private var preview: some View {
        switch loadFailed ? Rendered.failed : rendered[style] {
        case nil:
            ProgressView("\(style.title)で描いています…")
        case .failed:
            ContentUnavailableView(
                "写真を変換できませんでした",
                systemImage: "exclamationmark.triangle",
                description: Text(loadFailed ? "別の写真を選んでください" : "別の塗り方を選ぶか、別の写真を選んでください")
            )
        case .ready(_, let drawing, let original):
            // 登録後のカードと同じ形で出し、タップで裏返して元の写真と見比べる（絵と写真で大きさが変わらない）
            VStack(spacing: 12) {
                FlipCard(front: Image(uiImage: drawing), back: Image(uiImage: original),
                         isFlipped: $showsOriginal, footnote: footnote, identifier: "registration-card", sheen: style)
                    .aspectRatio(CardDeck.cardAspectRatio, contentMode: .fit)
                Text(showsOriginal ? "元の写真（タップで\(style.title)の絵）" : "タップで元の写真と見比べ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 32)
        }
    }

    /// カードの表に添える日付（登録後のカードと同じ書き方）
    private var footnote: String {
        day.date().formatted(.dateTime.month().day().weekday(.abbreviated).locale(Locale(identifier: "ja_JP")))
    }

    /// 塗り方を選ぶボタンの列。選ぶとその塗り方で描き直す
    private var stylePicker: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(PaintStyle.allCases) { option in
                    let button = Button(option.title, systemImage: option.systemImage) {
                        style = option
                        showsOriginal = false
                    }
                    Group {
                        if option == style {
                            button.buttonStyle(.prominentPill)
                        } else {
                            button.buttonStyle(.pill)
                        }
                    }
                    .accessibilityAddTraits(option == style ? .isSelected : [])
                    .accessibilityIdentifier("registration-style-\(option.rawValue)")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .disabled(loadFailed)
    }

    private var isReady: Bool {
        if !loadFailed, case .ready = rendered[style] { true } else { false }
    }

    /// まだ描いていない塗り方なら描く。写真の読み込みと下ごしらえは最初の 1 回だけ
    private func convert(_ style: PaintStyle) async {
        guard rendered[style] == nil, !loadFailed else { return }
        if photo == nil {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let prepared = await Task.detached(priority: .userInitiated, operation: { EntryImageProcessor.prepare(data: data) }).value
            else {
                // 読み込み中に塗り方を変えて中断されたときは、次の呼び出しが読み込み直す
                if !Task.isCancelled { loadFailed = true }
                return
            }
            photo = prepared
        }
        guard let photo else { return }
        let result = await Task.detached(priority: .userInitiated) { () -> Rendered in
            // 表示用の画像もここで展開しておき、メインスレッドで展開しないようにする
            guard let images = EntryImageProcessor.process(photo, style: style),
                  let drawing = UIImage(data: images.drawing)?.preparingForDisplay(),
                  let original = UIImage(data: images.original)?.preparingForDisplay()
            else { return .failed }
            return .ready(images, drawing: drawing, original: original)
        }.value
        // 途中で塗り方を変えても、描けた結果は覚えておく
        rendered[style] = result
    }

    private func register() {
        guard case .ready(let images, _, _) = rendered[style] else { return }
        do {
            try DiaryStore(context: modelContext).save(images, for: day)
            onFinish()
        } catch {
            saveFailed = true
        }
    }
}
