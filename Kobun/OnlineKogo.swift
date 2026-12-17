import Foundation

/// 辞書に無い語をオンラインで調べ、語釈から「古語の名」を授ける。
/// Wikipedia / Wiktionary(いずれも CC BY-SA)を参照する。Android版 OnlineKogo.kt の移植。
///
/// Wiktionary の語源・参照行(「英語 drone からの借用語」等)を語釈と
/// 取り違えないよう、名詞の語釈だけを拾う。名は助詞が素直に付く名詞句の形に整える。
enum OnlineKogo {

    /// 調べた結果。gloss は元の語釈、coined は授けた名。
    struct Lookup: Identifiable {
        let word: String
        let gloss: String
        var variant: Int = 0
        var id: String { word }
        var coined: String { coinName(word: word, gloss: gloss, variant: variant) }
    }

    private static let userAgent = "KobunHonyaku/2.0 (iOS; educational toy app)"
    private static let cacheKey = "kobun_gloss_cache_v2"
    private static var cache: [String: String?] = [:]
    private static var loaded = false

    private static func loadCacheIfNeeded() {
        if loaded { return }
        loaded = true
        if let dict = UserDefaults.standard.dictionary(forKey: cacheKey) {
            for (word, value) in dict {
                if let gloss = value as? String {
                    cache[word] = .some(gloss.isEmpty ? nil : gloss)
                }
            }
        }
    }

    private static func saveCache() {
        var dict: [String: String] = [:]
        for (word, gloss) in cache {
            dict[word] = gloss ?? ""
        }
        UserDefaults.standard.set(dict, forKey: cacheKey)
    }

    /// 調べがつかなければ nil。呼び出し側は従来どおり平仮名化にフォールバックする。
    static func lookup(_ word: String) async -> Lookup? {
        loadCacheIfNeeded()
        if let cached = cache[word] {
            return cached.map { Lookup(word: word, gloss: $0) }
        }
        var gloss = await wiktionaryGloss(word)
        if gloss == nil {
            gloss = await wikipediaGloss(word)
        }
        cache[word] = .some(gloss)
        saveCache()
        return gloss.map { Lookup(word: word, gloss: $0) }
    }

    // MARK: - 名を授ける

    /// 語釈から古語ふうの名を造る。variant を変えると別の名になる(引き直し用)。
    /// 同じ語・同じ variant では常に同じ名になる(Android版と同じ決定性)。
    static func coinName(word: String, gloss: String, variant: Int = 0) -> String {
        var core = coreOf(gloss)
        var replaced = false
        for (head, archaic) in TranslatorData.headNouns {
            if core.hasSuffix(head) && Translator.length(core) > Translator.length(head) {
                core = String(core.dropLast(head.count)) + archaic
                replaced = true
                break
            }
        }
        var kobunCore = Translator.toKobun(core)
        while let last = kobunCore.last, last == "。" || last == "、" {
            kobunCore.removeLast()
        }
        for suffix in ["なり", "である", "です"] {
            if kobunCore.hasSuffix(suffix) {
                kobunCore = String(kobunCore.dropLast(suffix.count))
            }
        }
        if kobunCore.trimmingCharacters(in: .whitespaces).isEmpty {
            kobunCore = core
        }
        let templates = templatesFor(
            word: word, gloss: gloss, core: kobunCore, headReplaced: replaced)
        let seed = abs(Int64(javaHashCode(word) &+ Int32(variant) &* 31))
        return templates[Int(seed % Int64(templates.count))]
    }

    /// Java の String.hashCode() と同じ値(Android版と名付けを一致させるため)。
    static func javaHashCode(_ s: String) -> Int32 {
        var hash: Int32 = 0
        for unit in s.utf16 {
            hash = hash &* 31 &+ Int32(unit)
        }
        return hash
    }

    /// 語釈から意味の芯になる名詞句を取り出す。長すぎる説明は末尾側に寄せる。
    private static func coreOf(_ gloss: String) -> String {
        var s = gloss.trimmingCharacters(in: .whitespaces)
        for suffix in [
            "の一種", "のひとつ", "の一つ", "である", "です", "のこと", "こと",
            "をいう", "を言う", "というもの", "といふもの", "もの",
        ] {
            if s.hasSuffix(suffix)
                && Translator.length(s) > Translator.length(suffix) + 1 {
                s = String(s.dropLast(suffix.count))
                break
            }
        }
        if s.contains("であり") {
            let head = String(s.components(separatedBy: "であり")[0])
                .trimmingCharacters(in: .whitespaces)
            if (3...20).contains(Translator.length(head)) {
                s = head
            }
        }
        if Translator.length(s) > 14 && s.contains("、") {
            let segments = s.components(separatedBy: "、")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { Translator.length($0) >= 3 }
            let withHead = segments.last { seg in
                TranslatorData.headNouns.contains { seg.hasSuffix($0.0) }
            }
            if let picked = withHead ?? segments.last,
               Translator.length(picked) < Translator.length(s) {
                s = picked
            }
        }
        if Translator.length(s) > 14 {
            for marker in [
                "させる", "される", "における", "のための", "によって", "により",
                "を用いて", "を使って", "した", "する",
            ] {
                guard let range = s.range(of: marker, options: .backwards) else {
                    continue
                }
                var tail = String(s[range.upperBound...])
                    .trimmingCharacters(in: .whitespaces)
                if (3...14).contains(Translator.length(tail)) {
                    s = tail
                    break
                }
                if (1...2).contains(Translator.length(tail)) {
                    let startOffset = max(
                        0,
                        s.distance(from: s.startIndex, to: range.lowerBound) - 8)
                    let start = s.index(s.startIndex, offsetBy: startOffset)
                    tail = String(s[start...]).trimmingCharacters(in: .whitespaces)
                    if (4...16).contains(Translator.length(tail)) {
                        s = tail
                        break
                    }
                }
            }
        }
        s = s.trimmingCharacters(in: .whitespaces)
        for prefix in ["または", "また、", "また"] {
            if s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count))
                break
            }
        }
        let trimSet = CharacterSet(charactersIn: "、，・をにはがと 　")
        s = s.trimmingCharacters(in: trimSet)
        return s.isEmpty ? gloss : s
    }

    private static func templatesFor(
        word: String, gloss: String, core: String, headReplaced: Bool
    ) -> [String] {
        let text = gloss + word
        func has(_ keys: [String]) -> Bool { keys.contains { text.contains($0) } }
        let short = Translator.length(core) <= 8
        if !short {
            return [core, "南蛮の\(core)", "大いなる\(core)"]
        }
        if has(["航空", "飛行", "空を飛", "ドローン"]) {
            return ["空を翔ける\(core)", "天翔ける\(core)", core]
        }
        if has(["機械", "装置", "設備", "器具", "機器", "コンピュータ",
                "電子", "アプリ", "ソフトウェア", "システム"]) {
            return headReplaced
                ? [core, "南蛮渡りの\(core)", "大いなる\(core)"]
                : ["\(core)のからくり", "からくりの\(core)", "南蛮渡りの\(core)"]
        }
        if has(["制度", "仕組み", "仕組", "契約", "定額", "料金",
                "サービス", "方法", "方式", "規則"]) {
            return headReplaced
                ? [core, "世の習ひなる\(core)", "南蛮の\(core)", "大いなる\(core)"]
                : ["\(core)の契り", "\(core)の掟", core]
        }
        if has(["料理", "食品", "食べ物", "飲み物", "菓子", "酒", "麺", "飯"]) {
            return headReplaced
                ? [core, "南蛮の\(core)", "大いなる\(core)"]
                : ["\(core)の馳走", "南蛮の\(core)", core]
        }
        if has(["職業", "人である", "者である", "選手", "歌手", "作家", "俳優"]) {
            return ["\(core)師", "\(core)の者", core]
        }
        if has(["施設", "建物", "場所", "店舗", "店である", "駅", "学校", "病院"]) {
            return headReplaced
                ? [core, "人の集まる\(core)", "南蛮の\(core)"]
                : ["\(core)の処", "\(core)屋敷", core]
        }
        if has(["動物", "鳥", "魚", "植物", "花", "木である"]) {
            return ["\(core)もどき", "山の\(core)", core]
        }
        if has(["考え", "概念", "気持ち", "感情", "思想", "理論", "状態"]) {
            return headReplaced
                ? [core, "深き\(core)", "大いなる\(core)"]
                : ["\(core)の心", "\(core)の思ひ", core]
        }
        return [core, "南蛮の\(core)", "大いなる\(core)"]
    }

    // MARK: - 語釈の取得

    private static func wikipediaGloss(_ word: String) async -> String? {
        let encoded = word.addingPercentEncoding(
            withAllowedCharacters: .urlPathAllowed) ?? word
        guard let body = await fetch(
            "https://ja.wikipedia.org/api/rest_v1/page/summary/\(encoded)"),
            let data = body.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let extract = json["extract"] as? String
        else { return nil }
        return shortenToGloss(word: word, text: extract)
    }

    private static func wiktionaryGloss(_ word: String) async -> String? {
        var components = URLComponents(string: "https://ja.wiktionary.org/w/api.php")!
        components.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "prop", value: "extracts"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "redirects", value: "1"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "titles", value: word),
        ]
        guard let url = components.url,
              let body = await fetch(url.absoluteString),
              let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let query = json["query"] as? [String: Any],
              let pages = query["pages"] as? [String: Any],
              let page = pages.values.first as? [String: Any],
              let extract = page["extract"] as? String,
              !extract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return parseWiktionary(word: word, extract: extract)
    }

    /// 語源・発音・参照など、語釈ではない行を見分ける。
    private static let junkPattern =
        "借用語|も参照|略語|由来|音写|表記は|説が有力|俗説|発音|IPA|語源|同義語|類義語|対義語|関連語|翻訳|熟語"

    private static func isJunk(_ s: String) -> Bool {
        s.range(of: junkPattern, options: .regularExpression) != nil
    }

    /// Wiktionary の本文から名詞の語釈だけを拾う。
    static func parseWiktionary(word: String, extract: String) -> String? {
        var candidates: [String] = []
        var section = ""
        for raw in extract.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("=") {
                section = line.trimmingCharacters(
                    in: CharacterSet(charactersIn: "= "))
                continue
            }
            if line.isEmpty { continue }
            if section != "名詞" { continue }
            if line == word || line.hasPrefix("\(word)【")
                || line.hasPrefix("\(word) ") { continue }
            if line.hasPrefix("（") && line.contains("派生") { continue }
            var sentence = String(line.components(separatedBy: "。")[0])
                .trimmingCharacters(in: .whitespaces)
            sentence = Translator.regexReplace(
                sentence, pattern: "^\\([^)]*\\)\\s*", template: "")
            sentence = Translator.regexReplace(
                sentence, pattern: "^（[^）]*）\\s*", template: "")
            if (3...60).contains(Translator.length(sentence)) && !isJunk(sentence) {
                candidates.append(sentence)
            }
        }
        if candidates.isEmpty { return nil }
        func score(_ s: String) -> Int {
            var point = 0
            if TranslatorData.headNouns.contains(where: { s.hasSuffix($0.0) }) {
                point += 4
            }
            if (5...30).contains(Translator.length(s)) { point += 2 }
            if s.contains("また") { point -= 2 }
            if s.contains("こと") { point -= 1 }
            return point
        }
        // 同点なら短い方(Kotlin版 maxWith compareBy score thenBy -length と等価)
        let best = candidates.max { lhs, rhs in
            if score(lhs) != score(rhs) { return score(lhs) < score(rhs) }
            return Translator.length(lhs) > Translator.length(rhs)
        }
        guard let best else { return nil }
        return shortenToGloss(word: word, text: best)
    }

    private static func trimEdges(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "、，・はがと 　"))
    }

    /// 「〜とは、Xのこと。」のような説明文から、意味の芯になる名詞句を取り出す。
    private static func shortenToGloss(word: String, text: String) -> String? {
        var s = text
        for _ in 0..<3 {
            s = Translator.regexReplace(
                s, pattern: "[（(][^（()]*[）)]", template: " ")
        }
        s = String(s.components(separatedBy: "（")[0])
        s = String(s.components(separatedBy: "(")[0])
        s = String(s.components(separatedBy: "。")[0])
        if s.contains("とは") {
            s = String(s.components(separatedBy: "とは").dropFirst()
                .joined(separator: "とは"))
        }
        if s.contains("は、") {
            s = String(s.components(separatedBy: "は、").dropFirst()
                .joined(separator: "は、"))
        }
        s = s.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix(word) {
            s = String(s.dropFirst(word.count))
        }
        s = trimEdges(s)
        for suffix in ["である", "です", "のこと", "こと", "をいう", "を言う"] {
            if s.hasSuffix(suffix) {
                s = String(s.dropLast(suffix.count))
                break
            }
        }
        s = trimEdges(s)
        if Translator.length(s) < 2 || s == word { return nil }
        if isJunk(s) { return nil }
        return s
    }

    private static func fetch(_ urlString: String) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
