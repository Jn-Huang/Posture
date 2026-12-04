import XCTest
@testable import PostureCore

final class StoreTests: XCTestCase {
    private let fm = FileManager.default
    private var root: URL!
    private var legacy: URL { root.appendingPathComponent("Legacy") }
    private var store: PostureStore { PostureStore(folder: root.appendingPathComponent("Posture")) }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("posture-store-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: root)
    }

    private func files(_ url: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for case let path as String in fm.enumerator(atPath: url.path) ?? FileManager.DirectoryEnumerator() {
            var isDir: ObjCBool = false
            let file = url.appendingPathComponent(path)
            if fm.fileExists(atPath: file.path, isDirectory: &isDir), !isDir.boolValue { out[path] = try Data(contentsOf: file) }
        }
        return out
    }

    func testFirstLaunchCopiesCalibrationsAndRecordingsAndLeavesTheOriginals() throws {
        try fm.createDirectory(at: legacy.appendingPathComponent("posture-recordings"), withIntermediateDirectories: true)
        try Data("profiles".utf8).write(to: legacy.appendingPathComponent("posture-profiles.json"))
        try Data("one".utf8).write(to: legacy.appendingPathComponent("posture-recordings/a.json"))
        try Data("other".utf8).write(to: legacy.appendingPathComponent("unrelated.json"))
        let before = try files(legacy)

        XCTAssertTrue(store.create(copyingFrom: legacy))

        XCTAssertEqual(try files(legacy), before)
        XCTAssertEqual(try files(store.folder), ["calibrations.json": Data("profiles".utf8), "recordings/a.json": Data("one".utf8)])
    }

    func testLaterLaunchesCopyNothing() throws {
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacy.appendingPathComponent("posture-profiles.json"))
        XCTAssertTrue(store.create(copyingFrom: legacy))
        // A calibration forgotten in the new app must not come back.
        try fm.removeItem(at: store.calibrationsURL)
        XCTAssertFalse(store.create(copyingFrom: legacy))
        XCTAssertEqual(try files(store.folder), [:])
    }

    func testFirstLaunchWithNothingToCopy() throws {
        XCTAssertTrue(store.create(copyingFrom: legacy))
        XCTAssertEqual(store.loadProfiles(), PostureProfiles())
        XCTAssertFalse(fm.fileExists(atPath: legacy.path))
    }

    func testCalibrationsAndRecordingsRoundTrip() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var f = PoseFrame()
        f.face = FaceBox(cx: 0.6, cy: 0.6, w: 0.3, h: 0.35)
        f.yaw = 0
        f.lid = 105
        var profiles = PostureProfiles()
        profiles.add(try PostureBaseline.calibrate(Array(repeating: f, count: 8), at: t0), setupKey: "builtin", name: "MacBook")
        store.save(profiles)
        XCTAssertEqual(store.loadProfiles(), profiles)

        var rec = PostureRecording(setupKey: "builtin", setupName: "MacBook", createdAt: t0)
        rec.frames = [.init(t: 0, label: "good", frame: f), .init(t: 0.5, label: "away", frame: nil)]
        XCTAssertEqual(try PostureStore.loadRecording(try store.save(rec)), rec)
    }

    func testFilesWithoutLidAnglesStillLoad() throws {
        try fm.createDirectory(at: store.folder, withIntermediateDirectories: true)
        try Data("""
            {"profiles":[{"setupKey":"builtin","name":"MacBook","baselines":[{"createdAt":"2026-12-02T10:00:00Z","facing":0,
            "view":"front","metrics":{"earCount":2,"faceSize":0.35,"headX":0.67,"headY":0.6,"shoulderCount":2}}]}]}
            """.utf8).write(to: store.calibrationsURL)
        let b = try XCTUnwrap(store.loadProfiles().profile(for: "builtin")?.baselines.first)
        XCTAssertEqual(b.metrics.headY, 0.6)
        XCTAssertNil(b.lid)

        let url = root.appendingPathComponent("old.json")
        try Data("""
            {"createdAt":"2026-12-02T10:00:00Z","setupKey":"builtin","setupName":"MacBook",
            "frames":[{"t":0,"label":"work","frame":{"face":{"cx":0.6,"cy":0.6,"h":0.35,"w":0.3}}}]}
            """.utf8).write(to: url)
        let frame = try XCTUnwrap(PostureStore.loadRecording(url).frames.first?.frame)
        XCTAssertEqual(frame.face?.cy, 0.6)
        XCTAssertNil(frame.lid)
    }
}
