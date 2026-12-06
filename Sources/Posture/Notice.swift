import AppKit
import SwiftUI
import PostureCore

enum Notice: Equatable {
    case issue(PostureIssue)
    /// Shown briefly in place of the issue when you sit up.
    case fixed
    /// A desk setup with no calibration yet (named).
    case calibrate(String)
}

struct NoticeView: View {
    let notice: Notice
    var onCalibrate: () -> Void
    var onNotNow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            switch notice {
            case .issue: Button("Not now", action: onNotNow).help("Stop checking for 30 minutes")
            case .fixed: EmptyView()
            case .calibrate:
                Button("Calibrate", action: onCalibrate)
                Button("Not now", action: onNotNow)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 420)
        .background(Color.green.opacity(notice == .fixed ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 14))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var icon: String {
        switch notice {
        case .issue: "figure.stand"
        case .fixed: "checkmark.circle.fill"
        case .calibrate: "camera.viewfinder"
        }
    }

    private var tint: Color {
        switch notice {
        case .issue: .orange
        case .fixed: .green
        case .calibrate: .accentColor
        }
    }

    private var title: String {
        switch notice {
        case .issue(let i): i.title
        case .fixed: "That's better"
        case .calibrate: "Set up posture checks"
        }
    }

    private var subtitle: String {
        switch notice {
        case .issue(let i): i.advice
        case .fixed: "Keep it up."
        case .calibrate(let name): "New desk setup: \(name). Sit upright at your usual distance for a few seconds so Posture learns it."
        }
    }
}

/// Reacts to the first click even though the panel never becomes active.
final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The notice: a small floating panel at the top of the screen you're using. It never takes focus,
/// and never shows in screen sharing or recordings (checks go on during calls).
final class NoticePanel {
    private(set) var notice: Notice?
    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?
    var onCalibrate: () -> Void = {}
    var onNotNow: () -> Void = {}

    func show(_ notice: Notice) {
        guard notice != self.notice else { return }
        hideWork?.cancel()
        self.notice = notice
        let view = FirstClickHostingView(rootView: NoticeView(
            notice: notice, onCalibrate: { [weak self] in self?.onCalibrate() }, onNotNow: { [weak self] in self?.onNotNow() }))
        let size = view.fittingSize
        let p = panel ?? makePanel()
        p.contentView = view
        // A new notice goes on the screen with the mouse; a changed one stays where it is.
        let screen = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.screens[0]).visibleFrame
        let top = panel?.frame.maxY ?? screen.maxY - 12
        let midX = panel?.frame.midX ?? screen.midX
        p.setFrame(NSRect(x: midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)
        p.orderFrontRegardless()
        panel = p
    }

    func hide(after delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        panel?.orderOut(nil)
        panel = nil
        notice = nil
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.sharingType = .none
        return p
    }
}
