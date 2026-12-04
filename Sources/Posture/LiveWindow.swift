import AppKit
import SwiftUI
import PostureCore

/// A window with one live bar per check, sized to the window so it reads well in full screen. It
/// only shows what the checks already measure: opening it never starts the camera.
enum LiveWindow {
    static func make(checker: Checker) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.title = "Posture"
        w.contentView = NSHostingView(rootView: LiveView(checker: checker))
        w.collectionBehavior = .fullScreenPrimary
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }
}

struct LiveView: View {
    @ObservedObject var checker: Checker

    var body: some View {
        if case .watching = checker.state, let r = checker.lastReading?.reading, !r.checks.isEmpty {
            LivePanel(reading: r)
        } else {
            LivePanel(message: checker.statusLine, hint: hint)
        }
    }

    private var hint: String {
        switch checker.state {
        case .notCalibrated: return "Choose Calibrate Posture… from the menu bar icon."
        case .held: return checker.isPaused ? "Choose Resume from the menu bar icon." : "Checks start again on their own."
        case .watching(.noPerson): return "Sit in front of the camera."
        case .watching(.good): return "No check is turned on for this camera view."
        default: return ""
        }
    }
}

/// The bars, or a message when there's nothing to measure.
struct LivePanel: View {
    var reading: PostureReading?
    var message = ""
    var hint = ""

    var body: some View {
        GeometryReader { g in
            let u = max(10, min(g.size.width / 34, g.size.height / 26))     // grows with the window
            Group {
                if let reading { bars(reading, u) } else {
                    VStack(spacing: u) {
                        Text(message).font(.system(size: 2.2 * u, weight: .semibold))
                        Text(hint).font(.system(size: 1.2 * u)).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                }
            }
            .padding(2 * u)
            .frame(width: g.size.width, height: g.size.height)
        }
        .frame(minWidth: 480, minHeight: 320)
    }

    private func bars(_ r: PostureReading, _ u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: u) {
            if let worst = r.worstOver {
                Text(worst.title).font(.system(size: 2.6 * u, weight: .bold)).foregroundStyle(.red)
                Text(worst.advice).font(.system(size: 1.4 * u))
            } else {
                Text("Posture looks good").font(.system(size: 2.6 * u, weight: .bold)).foregroundStyle(.green)
                Text("Every check is under its limit.").font(.system(size: 1.4 * u)).foregroundStyle(.secondary)
            }
            Spacer().frame(height: 0.5 * u)
            ForEach(r.checks, id: \.self) { row($0, r, u, named: $0 == r.worstOver) }
            Text("The line marks each limit. A reminder comes after 20 seconds over it within a minute.")
                .font(.system(size: 0.9 * u)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The bar runs from 0 to twice the limit, so the limit sits in the middle. Every check over its
    /// limit is red; the one the headline names is also highlighted.
    private func row(_ issue: PostureIssue, _ r: PostureReading, _ u: CGFloat, named: Bool) -> some View {
        let over = r.isOver(issue)
        let score = r.scores[issue]
        return HStack(spacing: u) {
            Text(issue.name)
                .font(.system(size: 1.3 * u, weight: over ? .bold : .regular))
                .foregroundStyle(over ? Color.red : Color.primary.opacity(score == nil ? 0.35 : 0.7))
                .frame(width: 12 * u, alignment: .leading)
            GeometryReader { b in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    let fill = b.size.width * min(1, max(0, (score ?? 0) / 2))
                    Capsule().fill(over ? Color.red : Color.primary.opacity(0.3))
                        .frame(width: fill > 0 ? max(b.size.height, fill) : 0)
                    if score == nil {
                        Text("not in view").font(.system(size: 0.9 * u)).foregroundStyle(.secondary).padding(.leading, u)
                    }
                    Rectangle().fill(Color.primary.opacity(0.6))
                        .frame(width: max(2, 0.15 * u)).offset(x: b.size.width / 2)
                }
                .animation(.easeOut(duration: 0.4), value: score)
            }
            .frame(height: 1.6 * u)
        }
        .padding(.vertical, 0.3 * u).padding(.horizontal, 0.6 * u)
        .background(RoundedRectangle(cornerRadius: 0.6 * u).fill(Color.red.opacity(named ? 0.14 : 0)))
    }
}
