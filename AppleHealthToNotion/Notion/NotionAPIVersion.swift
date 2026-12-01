import Foundation

final class NotionAPIVersionStore {
    static let shared = NotionAPIVersionStore()

    private let defaults: UserDefaults
    private let key = "notion-api-version-v1"
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var resolved: String? {
        lock.lock()
        defer { lock.unlock() }
        return defaults.string(forKey: key)
    }

    func set(_ version: String) {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(version, forKey: key)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        defaults.removeObject(forKey: key)
    }

    static let fallbackVersion = "2021-05-13"

    static func acceptedVersions(from message: String) -> [String] {
        // 错误格式："Notion-Version header shoud be "2021-05-11", "2021-05-13", instead was "2022-10-28""
        // 只取 "instead" 之前的可接受版本，避免把本次发送的版本误当成候选。
        let acceptedPart = message.range(of: "instead", options: .caseInsensitive)
            .map { String(message[..<$0.lowerBound]) } ?? message
        let pattern = #"\d{4}-\d{2}-\d{2}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(acceptedPart.startIndex..., in: acceptedPart)
        let versions = regex.matches(in: message, range: range).compactMap { match -> String? in
            guard let range = Range(match.range, in: acceptedPart) else { return nil }
            return String(acceptedPart[range])
        }
        return Array(Set(versions)).sorted(by: >)
    }
}
