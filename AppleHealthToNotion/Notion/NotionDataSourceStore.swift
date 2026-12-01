import Foundation

final class NotionDataSourceStore {
    static let shared = NotionDataSourceStore()

    private let defaults: UserDefaults
    private let key = "notion-data-source-ids-v1"
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func dataSourceID(for databaseID: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return cache()[key(for: databaseID)]
    }

    func set(_ dataSourceID: String, for databaseID: String) {
        lock.lock()
        defer { lock.unlock() }
        var values = cache()
        values[key(for: databaseID)] = dataSourceID
        defaults.set(values, forKey: key)
    }

    func remove(for databaseID: String) {
        lock.lock()
        defer { lock.unlock() }
        var values = cache()
        values.removeValue(forKey: key(for: databaseID))
        defaults.set(values, forKey: key)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: key)
    }

    private func key(for databaseID: String) -> String {
        databaseID.replacingOccurrences(of: "-", with: "").lowercased()
    }

    private func cache() -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}
