import Foundation

protocol AppConfigurationStoring {
    func load() -> AppConfiguration
    func save(_ configuration: AppConfiguration)
}

final class UserDefaultsAppConfigurationStore: AppConfigurationStoring {
    private let defaults: UserDefaults
    private let key = "app-configuration-v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AppConfiguration {
        guard let data = defaults.data(forKey: key),
              let configuration = try? JSONDecoder().decode(AppConfiguration.self, from: data) else {
            return .initial
        }
        return configuration
    }

    func save(_ configuration: AppConfiguration) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: key)
    }
}

protocol SyncStateStoring {
    func load() -> SyncState
    func save(_ state: SyncState)
    func resetIncrementalState(for types: Set<HealthDataType>)
}

final class UserDefaultsSyncStateStore: SyncStateStoring {
    private let defaults: UserDefaults
    private let key = "sync-state-v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> SyncState {
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(SyncState.self, from: data) else {
            return SyncState()
        }
        return state
    }

    func save(_ state: SyncState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: key)
    }

    func resetIncrementalState(for types: Set<HealthDataType>) {
        var state = load()
        for type in types {
            state.anchors.removeValue(forKey: type.rawValue)
            state.dailySampleDays.removeValue(forKey: type.rawValue)
            let prefix = Self.hashPrefix(for: type)
            state.contentHashes = state.contentHashes.filter { !$0.key.hasPrefix(prefix) }
        }
        if types.contains(.sleep) {
            state.sleepDays = []
        }
        save(state)
    }

    private static func hashPrefix(for type: HealthDataType) -> String {
        switch type {
        case .steps, .distance, .activeEnergy, .exerciseTime: "daily:"
        case .sleep: "sleep:"
        case .workouts: "workout:"
        case .weight: "weight:"
        }
    }
}
