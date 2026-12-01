import Foundation

struct SyncRun: Codable, Equatable, Sendable {
    var date: Date
    var summary: SyncSummary
}

protocol SyncRunStoring {
    func load() -> SyncRun?
    func save(_ run: SyncRun)
    func clear()
}

final class UserDefaultsSyncRunStore: SyncRunStoring {
    private let defaults: UserDefaults
    private let key = "last-sync-run-v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> SyncRun? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SyncRun.self, from: data)
    }

    func save(_ run: SyncRun) {
        guard let data = try? JSONEncoder().encode(run) else { return }
        defaults.set(data, forKey: key)
    }

    func clear() {
        defaults.removeObject(forKey: key)
    }
}
