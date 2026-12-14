import Foundation

// Cache metadata only, keeping the original media URLs and quality.
actor HomeCache {
    static let shared = HomeCache()
    private let directory = URL.cachesDirectory
        .appendingPathComponent("Home-v1-" + (Locale.current.region?.identifier ?? "default"))
    private struct Record<T: Codable>: Codable {
        let date: Date
        let value: T
    }
    func read<T: Codable & Sendable>(_ key: String, as: T.Type) -> T? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(key)),
              let item = try? JSONDecoder().decode(Record<T>.self, from: data),
              (0..<3600).contains(Date().timeIntervalSince(item.date)) else { return nil }
        return item.value
    }
    func save<T: Codable & Sendable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(Record(date: Date(), value: value)) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent(key), options: .atomic)
    }
}
