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

    /// 語釈から古語ふうの名を造る。variant 0 は説明全部入りの名で、
    /// 引き直すごとに説明の切り口が変わる。同じ語・同じ variant では
    /// 常に同じ名になる(Android版と同じ)。
    ///
    /// 「南蛮の〜」「大いなる〜」のような起源・格上げの飾りは使わない。
    /// ものの本質(何をするものか・どういう仕組みか)を説明するのが名の仕事。
    static func coinName(word: String, gloss: String, variant: Int = 0) -> String {
        let candidates = nameCandidates(word: word, gloss: gloss)
        let index = ((variant % candidates.count) + candidates.count) % candidates.count
        return candidates[index]
    }

    /// 引き直しの候補。飾りの違いではなく、説明の切り口の違いで作る。
    /// 1. 説明全部入り(機能・仕組みまで残した長い名)
    /// 2. 芯だけ(短い名)
    /// 3. 働きを立てた名(機能の枕詞+芯、または種類の語を付けた名)
    /// 足りなければ種類を前に立てた形で補う。
    private static func nameCandidates(word: String, gloss: String) -> [String] {
        let text = gloss + word
        let (full, fullKind) = archaizeCore(coreOf(gloss, limit: 24))
        var kind = fullKind
        var shortRaw = coreOf(gloss, limit: 12)
        if gloss.contains("や") {
            // 定額制のコンテンツやサービス → 芯は「定額制のサービス」
            let headPart = String(gloss.components(separatedBy: "や")[0]
                .components(separatedBy: "の")[0])
            let tailPart = String(gloss.components(separatedBy: "や").last ?? "")
            if TranslatorData.headNouns.contains(where: { tailPart.hasSuffix($0.0) }) {
                shortRaw = headPart + "の" + tailPart
            }
        }
        let short = archaizeCore(shortRaw).0
        var candidates = [full]
        if short != full { candidates.append(short) }
        // 働きを立てた名
        for (keys, epithet) in functionalEpithets {
            if keys.contains(where: { text.contains($0) }) {
                let base: String
                if let kind,
                   epithet.hasSuffix("の")
                    || keys.contains(where: { shortRaw.contains($0) }) {
                    base = kind
                } else {
                    base = short
                }
                let name = epithet + base
                if !candidates.contains(name) { candidates.append(name) }
                break
            }
        }
        // 種類の語を付けた名(語釈末尾に種類が無かった場合)
        if kind == nil {
            for (keys, category) in categoryKinds {
                if keys.contains(where: { text.contains($0) }) {
                    let base = Translator.length(short) <= 10 ? short : full
                    let name = "\(base)の\(category)"
                    if !candidates.contains(name) { candidates.append(name) }
                    kind = category
                    break
                }
            }
        }
        // 種類を立てた形で補う(定額制の契り → 定額制なる契り / 契りなる定額制)
        if let kind, full.hasSuffix(kind),
           Translator.length(full) > Translator.length(kind) {
            var modifier = String(full.dropLast(kind.count))
            while modifier.hasSuffix("の") { modifier.removeLast() }
            for name in ["\(modifier)なる\(kind)", "\(kind)なる\(modifier)"] {
                if candidates.count >= 3 { break }
                if !candidates.contains(name) { candidates.append(name) }
            }
        }
        if candidates.count < 3, let kind {
            let name = "\(kind)なる\(full)"
            if !candidates.contains(name) { candidates.append(name) }
        }
        if candidates.count < 3 {
            for name in ["\(full)の心", "心なる\(full)"] {
                if candidates.count >= 3 { break }
                if !candidates.contains(name) { candidates.append(name) }
            }
        }
        return candidates
    }

    /// 芯の末尾の種類の語を古語に言い換え、古文調に整える。
    /// 戻り値は (名, 種類の古語)。動詞で終わる説明は「〜する業」と
    /// 名詞化し、助詞が素直に付く形にする。
    private static func archaizeCore(_ coreIn: String) -> (String, String?) {
        var core = coreIn
        var kind: String? = nil
        for (head, archaic) in TranslatorData.headNouns {
            if core.hasSuffix(head)
                && Translator.length(core) > Translator.length(head) {
                core = String(core.dropLast(head.count)) + archaic
                kind = archaic
                break
            }
        }
        if core.hasSuffix("する") || core.hasSuffix("した") {
            core += "業"
            if kind == nil { kind = "業" }
        }
        var kobun = Translator.toKobun(core)
        while let last = kobun.last, last == "。" || last == "、" {
            kobun.removeLast()
        }
        for suffix in ["なり", "である", "です"] {
            if kobun.hasSuffix(suffix) {
                kobun = String(kobun.dropLast(suffix.count))
            }
        }
        return (kobun.trimmingCharacters(in: .whitespaces).isEmpty ? core : kobun, kind)
    }

    /// 語釈の中の働き・仕組みを表す語と、それを立てた枕詞。
    /// 「南蛮の〜」のような起源の飾りではなく、何をするものかを言う。
    private static let functionalEpithets: [([String], String)] = [
        (["遠隔"], "遠くより操る"),
        (["航空", "飛行", "空を飛"], "空を翔ける"),
        (["免疫", "予防", "感染"], "病を防ぐ"),
        (["抽出", "焙煎"], "湯に浸して引く"),
        (["耳", "聴", "音声", "音楽"], "耳に寄せて聴く"),
        (["定額", "月額"], "月々払ひの"),
        (["指示", "手順", "プログラム"], "手順を書き記す"),
        (["集まる", "施設", "店舗"], "人の集まる"),
    ]

    /// 種類の語が語釈末尾に無いとき、語釈の内容から立てる種類。
    private static let categoryKinds: [([String], String)] = [
        (["機械", "装置", "設備", "器具", "機器", "コンピュータ", "航空", "飛行",
          "電子", "アプリ", "ソフトウェア", "システム"], "からくり"),
        (["制度", "仕組み", "仕組", "契約", "定額", "料金",
          "サービス", "方法", "方式", "規則"], "契り"),
        (["料理", "食品", "食べ物", "飲み物", "菓子", "酒", "麺", "飯"], "馳走"),
        (["職業", "選手", "歌手", "作家", "俳優"], "師"),
        (["施設", "建物", "場所", "店舗", "駅", "学校", "病院"], "処"),
        (["動物", "鳥", "魚", "植物", "花"], "生き物"),
        (["考え", "概念", "気持ち", "感情", "思想", "理論", "状態"], "心"),
    ]

    /// 語釈から名の本体になる名詞句を取り出す。
    /// 以前は14文字目安で末尾名詞句に切り詰め、機能・仕組みの説明が
    /// 落ちていた。今は limit(通常24)まで説明を残し、超えた分だけ
    /// 読点・動詞句の境目で前側を落とす。
    private static func coreOf(_ gloss: String, limit: Int = 24) -> String {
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
            if Translator.length(head) >= 3 { s = head }
        }
        if Translator.length(s) > limit && s.contains("、") {
            // 末尾の区切りから、入るだけ前の区切りも残す(説明を捨てない)
            let segments = s.components(separatedBy: "、")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { Translator.length($0) >= 3 }
            if let last = segments.last {
                var picked = last
                for seg in segments.dropLast().reversed() {
                    if Translator.length(seg) + 1 + Translator.length(picked) <= limit {
                        picked = seg + "、" + picked
                    } else { break }
                }
                if Translator.length(picked) < Translator.length(s) { s = picked }
            }
        }
        if Translator.length(s) > limit {
            // 動詞句の境目で切り、limit に収まる一番長い末尾を残す
            var best: String? = nil
            let trimSet = CharacterSet(charactersIn: "、，・をにはがと 　")
            for marker in [
                "させる", "される", "における", "のための", "によって", "により",
                "による", "を用いて", "を使って", "した", "する", "して",
                "ための", "ために",
            ] {
                var searchStart = s.startIndex
                while let range = s.range(
                    of: marker, range: searchStart..<s.endIndex) {
                    var tail = String(s[range.upperBound...])
                        .trimmingCharacters(in: trimSet)
                    for remnant in ["よる", "による", "おける", "する", "した"] {
                        if tail.hasPrefix(remnant)
                            && Translator.length(tail)
                                > Translator.length(remnant) + 2 {
                            tail = String(tail.dropFirst(remnant.count))
                                .trimmingCharacters(in: trimSet)
                            break
                        }
                    }
                    if (5...limit).contains(Translator.length(tail)),
                       best == nil
                        || Translator.length(tail) > Translator.length(best!) {
                        best = tail
                    }
                    searchStart = range.upperBound
                }
            }
            if let best,
               limit < 20 || Double(Translator.length(best)) >= Double(limit) * 0.6 {
                s = best
            }
        }
        if Translator.length(s) > limit {
            // 境目が見つからなければ末尾 limit 文字を取り、助詞の後ろに寄せる
            var tail = String(s.suffix(limit))
            for (i, ch) in tail.prefix(5).enumerated() {
                if "をにのはがてで、".contains(ch) {
                    tail = String(tail.dropFirst(i + 1))
                    break
                }
            }
            s = tail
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
