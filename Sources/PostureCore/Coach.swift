import Foundation

/// What the coach is told each second.
public enum PostureInput: Equatable {
    /// Not checking right now (paused, away, lid closed, camera off).
    case held
    case good
    case bad(PostureIssue)
    /// Checking, but nothing to judge: no fresh reading, no one in view, or facing an uncalibrated way.
    case unknown

    public init(_ status: PostureStatus) {
        switch status {
        case .good: self = .good
        case .bad(let issue): self = .bad(issue)
        case .noPerson, .notComparable, .notCalibrated: self = .unknown
        }
    }
}

/// Decides when to show the notice. Brief slips don't count: it appears once you have spent 20
/// seconds in bad posture within a minute, and only while the posture is still bad. It goes away
/// once you sit well for 2 seconds, or after 45 seconds, and then stays away for 3 minutes. When
/// it goes because you sat up, a "That's better" confirmation shows for 2 seconds first.
public final class PostureCoach {
    public static let remindAfter: TimeInterval = 20
    public static let window: TimeInterval = 60
    public static let cooldown: TimeInterval = 3 * 60
    public static let fixedAfter = 2
    public static let timeout: TimeInterval = 45
    public static let confirmFor: TimeInterval = 2

    /// The problem the notice shows, or nil when there is no notice.
    public private(set) var notice: PostureIssue?
    /// True for `confirmFor` seconds after you sit up while the notice shows.
    public var confirming: Bool { confirmedAt != nil }
    private var confirmedAt: Date?
    private var shownAt: Date?
    private var quietUntil: Date?
    private var badTimes: [Date] = []
    private var goodStreak = 0

    public init() {}

    public func tick(now: Date, input: PostureInput) {
        badTimes.removeAll { now.timeIntervalSince($0) >= Self.window }
        if let c = confirmedAt, now.timeIntervalSince(c) >= Self.confirmFor { confirmedAt = nil }
        if input != .good { goodStreak = 0 }
        switch input {
        case .held:
            badTimes = []
            notice = nil
            confirmedAt = nil
        case .bad(let issue):
            confirmedAt = nil
            badTimes.append(now)
            if notice != nil {
                notice = issue
            } else if Double(badTimes.count) >= Self.remindAfter, quietUntil.map({ now >= $0 }) ?? true {
                notice = issue
                shownAt = now
            }
        case .good:
            goodStreak += 1
            if notice != nil, goodStreak >= Self.fixedAfter {
                hide(now)
                confirmedAt = now
            }
        case .unknown:
            break
        }
        if notice != nil, let shownAt, now.timeIntervalSince(shownAt) >= Self.timeout { hide(now) }
    }

    private func hide(_ now: Date) {
        notice = nil
        badTimes = []
        quietUntil = now.addingTimeInterval(Self.cooldown)
    }
}
