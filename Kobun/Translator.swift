import Foundation

/// 文体。同じ訳文に、話し手の身分と時代の色を付ける。
enum KobunStyle: String, CaseIterable {
    case heian = "HEIAN"
    case samurai = "SAMURAI"
    case edo = "EDO"
    case kanbun = "KANBUN"

    var label: String {
        switch self {
        case .heian: return "平安貴族"
        case .samurai: return "武士"
        case .edo: return "江戸町人"
        case .kanbun: return "漢文訓読"
        }
    }
}

/// 現代語と古文(っぽい何か)を相互に変換する。Android版 Translator.kt の移植。
/// 語彙・規則データは TranslatorData.swift(機械生成)にある。
enum Translator {

    // MARK: - 正規表現置換

    private static var regexCache: [String: NSRegularExpression] = [:]
    private static let regexCacheLock = NSLock()

    static func regexReplace(_ text: String, pattern: String, template: String) -> String {
        regexCacheLock.lock()
        let cached = regexCache[pattern]
        regexCacheLock.unlock()
        let regex: NSRegularExpression
        if let cached {
            regex = cached
        } else {
            guard let created = try? NSRegularExpression(pattern: pattern) else {
                return text
            }
            regexCacheLock.lock()
            regexCache[pattern] = created
            regexCacheLock.unlock()
            regex = created
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(
            in: text, range: range, withTemplate: template)
    }

    private static func applyRules(_ text: String, _ rules: [(String, String)]) -> String {
        var result = text
        for (pattern, template) in rules {
            result = regexReplace(result, pattern: pattern, template: template)
        }
        return result
    }

    /// Kotlin の String.length(UTF-16単位)に合わせた長さ。
    static func length(_ s: String) -> Int { s.utf16.count }

    // MARK: - 辞書の組み立て

    private static let protectedWords: [(String, String)] = {
        let all = TranslatorData.phrases + TranslatorData.nouns + TranslatorData.verbs
            + TranslatorData.adverbs + TranslatorData.adjectives
            + TranslatorData.katakanaWords + TranslatorData.modernWords
        return all.sorted { length($0.0) > length($1.0) }
    }()

    private static var bundledWords: [(String, String)] = []
    private(set) static var combinedWords: [(String, String)] = protectedWords
    private static var knownKeys: [String] = protectedWords.map { $0.0 }

    /// assets の古語辞書(現代語<TAB>古語)を読み込む。手書き辞書より優先度は低い。
    /// 出典: ja.wiktionary.org(CC BY-SA)
    static func loadBundledDictionary(lines: [String]) {
        bundledWords = lines.compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let a = String(parts[0])
            let b = String(parts[1])
            guard !a.trimmingCharacters(in: .whitespaces).isEmpty,
                  !b.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return (a, b)
        }
        rebuildCombined()
    }

    /// 長い語から順に、同じ長さなら手書き辞書を優先して適用する。
    private static func rebuildCombined() {
        let curated = protectedWords.map { ($0, 0) }
        let bundled = bundledWords.map { ($0, 1) }
        let sorted = (curated + bundled).sorted { lhs, rhs in
            if length(lhs.0.0) != length(rhs.0.0) {
                return length(lhs.0.0) > length(rhs.0.0)
            }
            return lhs.1 < rhs.1
        }
        var seen = Set<String>()
        combinedWords = sorted.map { $0.0 }.filter { seen.insert($0.0).inserted }
        knownKeys = combinedWords.map { $0.0 }
    }

    /// 辞書に無く、オンラインで調べる価値のある語(カタカナ語・漢語)を拾う。
    static func findUnknownWords(_ input: String) -> [String] {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        guard let regex = try? NSRegularExpression(
            pattern: "[ァ-ヴー]{2,}|[一-龠]{2,}") else { return [] }
        let range = NSRange(input.startIndex..., in: input)
        var result: [String] = []
        for match in regex.matches(in: input, range: range) {
            guard let r = Range(match.range, in: input) else { continue }
            let word = String(input[r])
            let known = knownKeys.contains { word.contains($0) || $0.contains(word) }
            if !known && !result.contains(word) {
                result.append(word)
                if result.count >= 6 { break }
            }
        }
        return result
    }

    // MARK: - 現代語 -> 古文

    private static let tokenHead = "\u{2508}\u{2508}"
    private static let tokenTail = "\u{2509}\u{2509}"

    static func toKobun(
        _ input: String,
        online: [(String, String)] = [],
        style: KobunStyle = .heian,
        intensity: Int = 1
    ) -> String {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        var vault: [String] = []
        var text = input

        text = applyRules(text, TranslatorData.colloquialRules)
        for (from, to) in online + combinedWords {
            if !text.contains(from) { continue }
            vault.append(to)
            text = text.replacingOccurrences(
                of: from, with: "\(tokenHead)\(vault.count - 1)\(tokenTail)")
        }
        for (from, to) in TranslatorData.adjectiveStems {
            text = text.replacingOccurrences(of: from, with: to)
        }
        text = applyRules(text, TranslatorData.specialVerbRules)
        text = applyRules(text, TranslatorData.auxiliaryRules)
        if intensity >= 1 {
            text = applyRules(text, TranslatorData.conjugationRules)
            text = applyRules(text, TranslatorData.kanaRules)
            text = katakanaRunToHiragana(text)
        }

        var result = restoreVault(text, vault: vault)
        if intensity >= 2 { result = intensify(result) }
        return applyStyle(result, style: style)
    }

    private static func restoreVault(_ text: String, vault: [String]) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: "\(tokenHead)(\\d+)\(tokenTail)") else { return text }
        var result = text
        // 後ろから置換して範囲がずれないようにする
        let range = NSRange(result.startIndex..., in: result)
        for match in regex.matches(in: result, range: range).reversed() {
            guard let whole = Range(match.range, in: result),
                  let numRange = Range(match.range(at: 1), in: result),
                  let index = Int(result[numRange]),
                  vault.indices.contains(index) else { continue }
            result.replaceSubrange(whole, with: vault[index])
        }
        return result
    }

    /// 濃いめ: 文頭に詠嘆を置き、文末を「かな」で締める。やりすぎない程度に。
    private static func intensify(_ text: String) -> String {
        let openers = ["あはれ、", "いみじくも、", "げに、", "さても、"]
        var index = 0
        return text.split(separator: "。", omittingEmptySubsequences: false)
            .map { part -> String in
                let sentence = String(part)
                let trimmed = sentence.trimmingCharacters(in: .whitespaces)
                if length(trimmed) < 7 || openers.contains(where: { trimmed.hasPrefix($0) }) {
                    return sentence
                }
                let opener = openers[index % openers.count]
                index += 1
                var body = trimmed
                if trimmed.hasSuffix("なり") || trimmed.hasSuffix("けり")
                    || trimmed.hasSuffix("侍り") {
                    body = trimmed + "かな"
                }
                return opener + body
            }
            .joined(separator: "。")
    }

    /// 文体の色付け。訳文の骨格は変えず、身分と時代の言い回しだけ差し替える。
    static func applyStyle(_ text: String, style: KobunStyle) -> String {
        if style == .heian || text.trimmingCharacters(in: .whitespaces).isEmpty {
            return text
        }
        let rules: [(String, String)]
        switch style {
        case .samurai: rules = TranslatorData.styleSamurai
        case .edo: rules = TranslatorData.styleEdo
        case .kanbun: rules = TranslatorData.styleKanbun
        case .heian: rules = []
        }
        var result = text
        for (from, to) in rules {
            result = result.replacingOccurrences(of: from, with: to)
        }
        return result
    }

    /// 入力文の中で実際に使われた辞書の対応を、出現順に返す(注釈表示用)。
    static func annotate(_ input: String, toKobun: Bool) -> [(String, String)] {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let source = toKobun ? combinedWords : toModernWords
        var seen = Set<String>()
        let filtered = source.filter { pair in
            length(pair.0) >= 2 && pair.0 != pair.1 && input.contains(pair.0)
                && seen.insert(pair.0).inserted
        }
        let sorted = filtered.sorted { lhs, rhs in
            let l = input.range(of: lhs.0)?.lowerBound ?? input.endIndex
            let r = input.range(of: rhs.0)?.lowerBound ?? input.endIndex
            return l < r
        }
        return Array(sorted.prefix(12))
    }

    private static func katakanaRunToHiragana(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "[ァ-ヴー]+") else {
            return text
        }
        var result = text
        let range = NSRange(result.startIndex..., in: result)
        for match in regex.matches(in: result, range: range).reversed() {
            guard let r = Range(match.range, in: result) else { continue }
            let converted = String(result[r].unicodeScalars.map { scalar -> Character in
                if scalar.value >= 0x30A1 && scalar.value <= 0x30F6 {
                    return Character(UnicodeScalar(scalar.value - 0x60)!)
                }
                return Character(scalar)
            })
            result.replaceSubrange(r, with: converted)
        }
        return result
    }

    // MARK: - 古文 -> 現代語

    private static let toModernCurated: [(String, String)] = {
        let style = TranslatorData.styleReverseWords.filter { $0.0 != $0.1 }
        let classical = TranslatorData.classicalWords.filter { pair in
            pair.0 != pair.1
                && (length(pair.0) >= 2
                    || (pair.0.unicodeScalars.first.map {
                        $0.value >= 0x4E00 && $0.value <= 0x9FA0
                    } ?? false))
        }
        let auxiliaries: Set<String> = [
            "べし", "まほし", "なり", "けり", "ざりき", "ざる",
            "たり", "侍り", "候ふ", "たまへ", "たまふ",
        ]
        let reversed = protectedWords.map { ($0.1, $0.0) }.filter { pair in
            length(pair.0) >= 2 && pair.0 != pair.1 && !auxiliaries.contains(pair.0)
        }
        var seen = Set<String>()
        let distinct = (style + classical + reversed).filter {
            seen.insert($0.0).inserted
        }
        return distinct.sorted { length($0.0) > length($1.0) }
    }()

    private static var toModernWords: [(String, String)] { toModernCurated }

    static func toModern(_ input: String) -> String {
        if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        var vault: [String] = []
        var text = input
        var seen = Set<String>()
        let bundledReverse = bundledWords
            .map { ($0.1, $0.0) }
            .filter {
                length($0.0) >= 3 && (1...8).contains(length($0.1)) && $0.0 != $0.1
            }
            .filter { seen.insert($0.0).inserted }
            .sorted { length($0.0) > length($1.0) }
        for (from, to) in toModernCurated + bundledReverse {
            if !text.contains(from) { continue }
            vault.append(to)
            text = text.replacingOccurrences(
                of: from, with: "\(tokenHead)\(vault.count - 1)\(tokenTail)")
        }
        text = applyRules(text, TranslatorData.toModernRules)
        var result = restoreVault(text, vault: vault)
        result = result.replacingOccurrences(of: "だだ。", with: "だ。")
            .replacingOccurrences(of: "であるだ。", with: "である。")
        return result
    }
}
