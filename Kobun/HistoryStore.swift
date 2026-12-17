import Foundation

/// 訳文の文庫(履歴とお気に入り)。端末の中だけに残す。
enum HistoryStore {

    struct Entry: Codable, Identifiable, Equatable {
        var input: String
        var output: String
        var direction: String
        var style: String
        var favorite: Bool
        var time: Double

        var id: String { "\(time)-\(input)-\(output)" }
    }

    private static let key = "kobun_history_entries"
    private static let maxEntries = 100

    static func load() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }
        return entries
    }

    static func save(_ entries: [Entry]) {
        let trimmed = Array(entries.prefix(maxEntries))
        if let data = try? JSONEncoder().encode(trimmed) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
