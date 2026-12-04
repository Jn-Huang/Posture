import AppKit
import PostureCore

let args = CommandLine.arguments

// `Posture --posture-eval <recording.json> [--sensitivity gentle|normal|strict]` replays a test
// session or a work log and prints what was caught.
if let i = args.firstIndex(of: "--posture-eval"), i + 1 < args.count {
    let sensitivity = args.firstIndex(of: "--sensitivity").flatMap { args.indices.contains($0 + 1) ? PostureSensitivity(rawValue: args[$0 + 1]) : nil }
    do {
        let rec = try PostureStore.loadRecording(URL(fileURLWithPath: args[i + 1]))
        if let work = PostureWorkReplay.run(rec, sensitivity: sensitivity ?? .normal) {
            print(PostureWorkReplay.report(work))
        } else {
            print(PostureEvaluation.report(try PostureEvaluation.run(rec, sensitivity: sensitivity ?? .normal)))
        }
        exit(0)
    } catch {
        print("Couldn't evaluate: \(error)")
        exit(1)
    }
}

// One copy at a time.
if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
    exit(0)
}

// The first time, bring over calibrations made in the earlier combined app (copied, not moved).
let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
let firstLaunch = PostureStore.standard.create(copyingFrom: support.appendingPathComponent("EyeBreak"))

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(firstLaunch: firstLaunch)
app.delegate = delegate
app.run()
