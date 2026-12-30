import Foundation

/// How long the current focus or break has actually been running.
///
/// Uses system uptime, which stops while the Mac sleeps and ignores changes to the
/// wall clock, so only time spent running counts: not pauses, and not sleep.
struct SessionClock {
    var length: TimeInterval
    private var banked: TimeInterval = 0
    private var resumedAt: TimeInterval?

    init(minutes: Int) {
        length = TimeInterval(minutes * 60)
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    var isRunning: Bool { resumedAt != nil }
    /// True from the first start until the session is replaced, even while paused.
    var hasStarted: Bool { isRunning || banked > 0 }

    var elapsed: TimeInterval {
        min(length, banked + (resumedAt.map { Self.now - $0 } ?? 0))
    }
    var elapsedMinutes: Int { Int(elapsed / 60) }
    var remainingSeconds: Int { Int((length - elapsed).rounded(.up)) }
    var isFinished: Bool { elapsed >= length }

    mutating func start() {
        if resumedAt == nil { resumedAt = Self.now }
    }

    mutating func pause() {
        banked = elapsed
        resumedAt = nil
    }

    mutating func setRemaining(minutes: Int) {
        length = elapsed + TimeInterval(minutes * 60)
    }
}
