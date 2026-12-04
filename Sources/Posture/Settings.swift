import SwiftUI
import PostureCore

/// What you can change: how strict the checks are, and which ones run. Kept in UserDefaults.
struct Preferences: Codable, Equatable {
    var sensitivity = PostureSensitivity.normal
    var disabledChecks: Set<PostureIssue> = []

    static func load() -> Preferences {
        UserDefaults.standard.data(forKey: "preferences").flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "preferences")
    }
}

struct SettingsView: View {
    @State var preferences: Preferences
    let onChange: (Preferences) -> Void

    var body: some View {
        Form {
            Picker("Sensitivity", selection: $preferences.sensitivity) {
                ForEach(PostureSensitivity.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }
            Section("Check for") {
                ForEach(PostureIssue.allCases, id: \.self) { issue in
                    Toggle(issue.name, isOn: Binding(
                        get: { !preferences.disabledChecks.contains(issue) },
                        set: { on in
                            if on { preferences.disabledChecks.remove(issue) } else { preferences.disabledChecks.insert(issue) }
                        }))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 360, height: 310)
        .onChange(of: preferences) { _, new in onChange(new) }
    }
}
