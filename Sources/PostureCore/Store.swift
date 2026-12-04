import Foundation

/// The data folder: calibrations and test recordings. Numbers only, never images.
public struct PostureStore {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    public static let standard = PostureStore(folder: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Posture", isDirectory: true))

    var calibrationsURL: URL { folder.appendingPathComponent("calibrations.json") }
    var recordingsFolder: URL { folder.appendingPathComponent("recordings", isDirectory: true) }

    /// Creates the folder on first launch, copying in the calibrations and recordings that the
    /// earlier combined app kept in `legacy`. The originals are only read. True on first launch.
    @discardableResult
    public func create(copyingFrom legacy: URL) -> Bool {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: folder.path) else { return false }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try? fm.copyItem(at: legacy.appendingPathComponent("posture-profiles.json"), to: calibrationsURL)
        try? fm.copyItem(at: legacy.appendingPathComponent("posture-recordings"), to: recordingsFolder)
        return true
    }

    public func loadProfiles() -> PostureProfiles {
        (try? Self.decoder.decode(PostureProfiles.self, from: Data(contentsOf: calibrationsURL))) ?? PostureProfiles()
    }

    public func save(_ profiles: PostureProfiles) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Self.encoder.encode(profiles).write(to: calibrationsURL, options: .atomic)
    }

    public func save(_ rec: PostureRecording) throws -> URL {
        try FileManager.default.createDirectory(at: recordingsFolder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: rec.createdAt).replacingOccurrences(of: ":", with: "-")
        let url = recordingsFolder.appendingPathComponent("\(stamp) \(rec.setupName.replacingOccurrences(of: "/", with: "-")).json")
        try Self.encoder.encode(rec).write(to: url, options: .atomic)
        return url
    }

    public static func loadRecording(_ url: URL) throws -> PostureRecording {
        try decoder.decode(PostureRecording.self, from: Data(contentsOf: url))
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
