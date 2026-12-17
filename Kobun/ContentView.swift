import AVFoundation
import SwiftUI
import UIKit

enum Direction: String, CaseIterable {
    case toKobun = "TO_KOBUN"
    case toModern = "TO_MODERN"

    var label: String {
        switch self {
        case .toKobun: return "現代語 → 古文"
        case .toModern: return "古文 → 現代語"
        }
    }
}

private let examplesKobun = [
    "今は昔、竹取の翁といふものありけり。",
    "春はあけぼの。やうやう白くなりゆく山際、少し明かりて、紫だちたる雲の細くたなびきたる。",
    "つれづれなるままに、日暮らし、硯に向かひて、心にうつりゆくよしなし事を、そこはかとなく書きつくれば、あやしうこそものぐるほしけれ。",
    "祇園精舎の鐘の声、諸行無常の響きあり。",
    "ゆく河の流れは絶えずして、しかももとの水にあらず。",
    "昔、男ありけり。いとをかしき女を見て、心ときめきけり。",
]

private let examples = [
    "こんにちは。私は学生です。",
    "今日はスマホで動画を見て、推しの配信にコメントした。",
    "サブスクの料金が高くて、解約しようか迷っている。",
    "明日は雨らしいから、傘を持っていったほうがいい。",
    "彼は鬼のようだ。早く帰ったほうがいい。",
    "新しいアプリをダウンロードしたら、通知がたくさん来た。",
]

/// 読み上げ用に、歴史的仮名遣いや漢文の字を読みに寄せる。
private func readingOf(_ text: String) -> String {
    var result = text
    let rules: [(String, String)] = [
        ("侍らざりき", "はべらざりき"), ("侍りき", "はべりき"),
        ("侍らず", "はべらず"), ("侍らむ", "はべらむ"), ("侍り", "はべり"),
        ("候ふ", "そうろう"), ("候", "そうろう"),
        ("給へ", "たまえ"), ("給ふ", "たまう"),
        ("ゐ", "い"), ("ゑ", "え"), ("をり", "おり"),
        ("哉", "かな"), ("也", "なり"), ("不", "ず"), ("可し", "べし"),
        ("吾", "われ"), ("汝", "なんじ"),
    ]
    for (from, to) in rules {
        result = result.replacingOccurrences(of: from, with: to)
    }
    return result
}

final class Speaker: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: readingOf(text))
        utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        synthesizer.speak(utterance)
    }
}

struct ContentView: View {
    @State private var input = ""
    @State private var direction: Direction = .toKobun
    @State private var style: KobunStyle = .heian
    @State private var intensity = 1
    @State private var useOnline = true
    @State private var lookingUp = false
    @State private var onlineWords: [OnlineKogo.Lookup] = []
    @State private var dictSize = 0
    @State private var history: [HistoryStore.Entry] = []
    @State private var favoritesOnly = false
    @State private var message: String?
    @StateObject private var speaker = Speaker()

    private var output: String {
        switch direction {
        case .toKobun:
            return Translator.toKobun(
                input,
                online: onlineWords.map { ($0.word, $0.coined) },
                style: style,
                intensity: intensity)
        case .toModern:
            return Translator.toModern(input)
        }
    }

    private var annotations: [(String, String)] {
        Translator.annotate(input, toKobun: direction == .toKobun)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("古文翻訳機")
                    .font(.system(size: 26, weight: .bold))
                Text("精度は一切保証しません。むしろ何の役にも立ちません。")
                    .font(.system(size: 12))
                    .padding(.top, 4)
                    .padding(.bottom, 16)

                // 方向
                FlowLayout(spacing: 8) {
                    ForEach(Direction.allCases, id: \.self) { d in
                        chip(d.label, selected: direction == d) { direction = d }
                    }
                    Button("入れ替へる") {
                        if !output.trimmingCharacters(in: .whitespaces).isEmpty {
                            input = output
                            direction = direction == .toKobun ? .toModern : .toKobun
                        }
                    }
                }

                // 文体と濃さ(古文方向のときだけ)
                if direction == .toKobun {
                    sectionLabel("文体", topPadding: 12)
                    FlowLayout(spacing: 8) {
                        ForEach(KobunStyle.allCases, id: \.self) { s in
                            chip(s.label, selected: style == s) { style = s }
                        }
                    }
                    sectionLabel("古文の濃さ", topPadding: 10)
                    FlowLayout(spacing: 8) {
                        ForEach(0..<3, id: \.self) { value in
                            chip(["控えめ", "通常", "濃いめ"][value],
                                 selected: intensity == value) {
                                intensity = value
                            }
                        }
                    }
                    Toggle(isOn: $useOnline) {
                        Text("知らぬ語は世に問ふ(オンライン検索)")
                            .font(.system(size: 13))
                    }
                    .padding(.top, 8)
                }

                // 例文
                HStack(spacing: 16) {
                    Button("例文を引く") {
                        input = direction == .toKobun
                            ? (examples.randomElement() ?? "")
                            : (examplesKobun.randomElement() ?? "")
                    }
                    Button("貼り付ける") {
                        if let text = UIPasteboard.general.string {
                            input = text
                        }
                    }
                    Spacer()
                    if !input.isEmpty {
                        Button("消す") { input = "" }
                    }
                }
                .padding(.top, 8)

                // 入力
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $input)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 120)
                        .padding(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(Color.gray.opacity(0.6), lineWidth: 1))
                    if input.isEmpty {
                        Text(direction == .toKobun ? "現代語を入力" : "古文を入力")
                            .foregroundColor(.gray)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.top, 4)

                HStack(spacing: 4) {
                    Text("訳文")
                        .font(.system(size: 16, weight: .bold))
                    if lookingUp {
                        Text("… 世に問ひ中")
                            .font(.system(size: 12))
                    }
                    if let message {
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.top, 20)

                card {
                    Text(output.isEmpty
                        ? "ここに訳文が出るはずである(出ないこともある)"
                        : output)
                        .font(.system(size: 20))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // 訳文への操作
                FlowLayout(spacing: 4) {
                    Button("写す") {
                        UIPasteboard.general.string = output
                        showMessage("写し取った")
                    }
                    .disabled(output.isEmpty)
                    ShareLink(item: output) { Text("遣る") }
                        .disabled(output.isEmpty)
                    ShareLink(
                        item: ShareCardImage(
                            input: input,
                            output: output,
                            styleLabel: direction == .toKobun ? style.label : "現代語訳"),
                        preview: SharePreview("訳文を遣る")
                    ) { Text("札にする") }
                        .disabled(output.isEmpty)
                    Button("読む") { speaker.speak(output) }
                        .disabled(output.isEmpty)
                    Button("文庫に収める") { saveHistory(favorite: false) }
                        .disabled(output.isEmpty)
                }
                .padding(.top, 8)

                // 世に問うて得た語
                if !onlineWords.isEmpty {
                    card {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("世に問うて得た語")
                                .font(.system(size: 12, weight: .bold))
                            ForEach(onlineWords) { lookup in
                                HStack(alignment: .center) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(lookup.word) → \(lookup.coined)")
                                            .font(.system(size: 14))
                                        Text("語釈: \(lookup.gloss)")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button("別の名") {
                                        onlineWords = onlineWords.map { item in
                                            var copy = item
                                            if item.word == lookup.word {
                                                copy.variant += 1
                                            }
                                            return copy
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 語の注釈
                if !annotations.isEmpty {
                    card {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("語の注釈")
                                .font(.system(size: 12, weight: .bold))
                            ForEach(Array(annotations.enumerated()), id: \.offset) { pair in
                                Text("\(pair.element.0) → \(pair.element.1)")
                                    .font(.system(size: 13))
                            }
                        }
                    }
                }

                // 文庫(履歴・お気に入り)
                if !history.isEmpty {
                    FlowLayout(spacing: 8) {
                        Text("文庫")
                            .font(.system(size: 16, weight: .bold))
                        chip("お気に入りのみ", selected: favoritesOnly) {
                            favoritesOnly.toggle()
                        }
                        Button("文庫を空にする") {
                            history = []
                            HistoryStore.save(history)
                        }
                    }
                    .padding(.top, 24)

                    let shown = favoritesOnly
                        ? history.filter { $0.favorite } : history
                    ForEach(Array(shown.prefix(30))) { entry in
                        card {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.output)
                                    .font(.system(size: 15))
                                Text(entry.input)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                HStack {
                                    Button(entry.favorite ? "★ お気に入り" : "☆ お気に入り") {
                                        history = history.map { item in
                                            var copy = item
                                            if item == entry {
                                                copy.favorite.toggle()
                                            }
                                            return copy
                                        }
                                        HistoryStore.save(history)
                                    }
                                    Button("写す") {
                                        UIPasteboard.general.string = entry.output
                                        showMessage("写し取った")
                                    }
                                    Spacer()
                                    Button("捨てる") {
                                        history = history.filter { $0 != entry }
                                        HistoryStore.save(history)
                                    }
                                }
                            }
                        }
                        .onTapGesture {
                            input = entry.input
                            direction = Direction(rawValue: entry.direction) ?? .toKobun
                            style = KobunStyle(rawValue: entry.style) ?? .heian
                        }
                    }
                }

                Text("※古語辞書(手書き"
                    + (dictSize > 0 ? "+約\(dictSize)語の外部辞書" : "")
                    + ")と活用規則(二段活用化・歴史的仮名遣い・助動詞・係り結び)で動いている。"
                    + "それらしく見えるだけなので、国語の宿題には絶対に使わないこと。")
                    .font(.system(size: 11))
                    .padding(.top, 24)
                Text("外部辞書および語義検索: ja.wiktionary.org / ja.wikipedia.org (CC BY-SA)")
                    .font(.system(size: 10))
                    .padding(.top, 6)
            }
            .padding(20)
        }
        .background(Color.white)
        .task {
            history = HistoryStore.load()
            if let url = Bundle.main.url(forResource: "kogo_dict", withExtension: "tsv"),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                let lines = text.components(separatedBy: "\n")
                    .filter { !$0.isEmpty }
                Translator.loadBundledDictionary(lines: lines)
                dictSize = lines.count
            }
        }
        .task(id: LookupKey(input: input, useOnline: useOnline, direction: direction)) {
            await lookupUnknownWords()
        }
    }

    private struct LookupKey: Equatable {
        let input: String
        let useOnline: Bool
        let direction: Direction
    }

    /// 入力が落ち着いてから、辞書に無い語だけをオンラインで調べる。
    private func lookupUnknownWords() async {
        guard useOnline, direction == .toKobun,
              !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onlineWords = []
            return
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        if Task.isCancelled { return }
        let unknown = Translator.findUnknownWords(input)
        if unknown.isEmpty {
            onlineWords = []
            return
        }
        lookingUp = true
        let results = await withTaskGroup(of: OnlineKogo.Lookup?.self) { group in
            for word in unknown {
                group.addTask { await OnlineKogo.lookup(word) }
            }
            var collected: [OnlineKogo.Lookup] = []
            for await result in group {
                if let result { collected.append(result) }
            }
            return collected
        }
        // 入力中の出現順に並べ直す
        onlineWords = results.sorted { lhs, rhs in
            let l = input.range(of: lhs.word)?.lowerBound ?? input.endIndex
            let r = input.range(of: rhs.word)?.lowerBound ?? input.endIndex
            return l < r
        }
        lookingUp = false
    }

    private func saveHistory(favorite: Bool) {
        if input.trimmingCharacters(in: .whitespaces).isEmpty
            || output.trimmingCharacters(in: .whitespaces).isEmpty { return }
        let entry = HistoryStore.Entry(
            input: input,
            output: output,
            direction: direction.rawValue,
            style: style.rawValue,
            favorite: favorite,
            time: Date().timeIntervalSince1970 * 1000)
        history = Array(
            ([entry] + history.filter {
                !($0.input == entry.input && $0.output == entry.output
                    && $0.style == entry.style)
            }).prefix(100))
        HistoryStore.save(history)
        showMessage("文庫に収めた")
    }

    private func showMessage(_ text: String) {
        message = text
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if message == text { message = nil }
        }
    }

    private func sectionLabel(_ text: String, topPadding: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .padding(.top, topPadding)
            .padding(.bottom, 4)
    }

    private func chip(
        _ label: String, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 15))
                .foregroundColor(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    Capsule().fill(
                        selected
                            ? Color(red: 0.92, green: 0.89, blue: 0.98)
                            : Color.clear))
                .overlay(
                    Capsule().stroke(Color.gray.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func card<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(red: 0.98, green: 0.97, blue: 1.0)))
            .padding(.top, 8)
    }
}

/// チップを折り返して並べる素朴なレイアウト。
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(
            width: maxWidth == .infinity ? x : maxWidth,
            height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize,
        subviews: Subviews, cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
