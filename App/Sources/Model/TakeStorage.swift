import Foundation

/// File layout: Documents/Takes/<take name>/{video.mov, camera.json, summary.json, <name>_AE.jsx, ...}
enum TakeStorage {
    static let videoFileName = "video.mov"
    static let cameraFileName = "camera.json"
    static let summaryFileName = "summary.json"
    static let thumbFileName = "thumb.jpg"
    static let meshFileName = "scene_mesh.obj"
    static let pointsFileName = "points.ply"
    static let readmeFileName = "README.txt"

    static var rootURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Takes", isDirectory: true)
    }

    static func ensureRoot() {
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
    }

    static func directory(for name: String, base: URL = rootURL) -> URL {
        base.appendingPathComponent(name, isDirectory: true)
    }

    static func scriptFileName(for name: String) -> String { "\(name)_AE.jsx" }

    static func newTakeName(prefix: String = "Take", base: URL = rootURL, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = formatter.string(from: date)
        var name = "\(prefix)_\(stamp)"
        var n = 2
        while FileManager.default.fileExists(atPath: directory(for: name, base: base).path) {
            name = "\(prefix)_\(stamp)_\(n)"
            n += 1
        }
        return name
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    static func save(_ info: TakeInfo, in directory: URL) throws {
        try encoder().encode(info).write(to: directory.appendingPathComponent(cameraFileName), options: .atomic)
        let summaryEncoder = encoder()
        summaryEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try summaryEncoder.encode(TakeSummary(info: info)).write(to: directory.appendingPathComponent(summaryFileName), options: .atomic)
    }

    static func loadInfo(in directory: URL) throws -> TakeInfo {
        let data = try Data(contentsOf: directory.appendingPathComponent(cameraFileName))
        return try decoder().decode(TakeInfo.self, from: data)
    }

    static func loadInfo(name: String) throws -> TakeInfo {
        try loadInfo(in: directory(for: name))
    }

    static func loadSummaries(base: URL = rootURL) -> [TakeSummary] {
        guard let dirs = try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }
        let dec = decoder()
        var list: [TakeSummary] = []
        for dir in dirs {
            let url = dir.appendingPathComponent(summaryFileName)
            guard let data = try? Data(contentsOf: url), let summary = try? dec.decode(TakeSummary.self, from: data) else { continue }
            list.append(summary)
        }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

    /// Free space for new takes, in bytes (nil when the system does not report it).
    static func availableBytes() -> Int64? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let values = try? docs.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) else {
            return nil
        }
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return nil
    }

    static func totalBytes() -> Int64? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let total = (try? docs.resourceValues(forKeys: [.volumeTotalCapacityKey]))?.volumeTotalCapacity else { return nil }
        return Int64(total)
    }

    static func delete(name: String) throws {
        try FileManager.default.removeItem(at: directory(for: name))
    }

    struct FileEntry: Identifiable, Hashable {
        var name: String
        var size: Int64
        var id: String { name }
    }

    static func files(of name: String) -> [FileEntry] {
        let dir = directory(for: name)
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        return urls.map { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            return FileEntry(name: url.lastPathComponent, size: Int64(size))
        }
        .sorted { $0.name < $1.name }
    }
}
