import Foundation

public final class TuneLock {
    public static let releaseHysteresisMs: Int64 = 135
    public static let holdHysteresisCents = 1.5
    public static let holdingGraceMs: Int64 = 120

    public private(set) var confirmed = false
    public private(set) var holdProgress: Double = 0.0
    private var lockedTargetId: Int?
    private var holdStartedAt: Int64?
    private var holdingSince: Int64?
    private var outOfRangeSince: Int64?

    public init() {}

    public func reset() {
        confirmed = false
        holdProgress = 0.0
        lockedTargetId = nil
        holdStartedAt = nil
        holdingSince = nil
        outOfRangeSince = nil
    }

    public func step(
        now: Int64,
        targetId: Int? = nil,
        cents: Double?,
        tracking: PitchTrackingState,
        tolerance: Double,
        holdMs: Int64
    ) -> Bool {
        if tracking == .idle || targetId == nil {
            reset()
            return false
        }

        if let currentTarget = lockedTargetId, currentTarget != targetId {
            reset()
        }

        if tracking == .holding {
            if confirmed {
                outOfRangeSince = nil
                holdProgress = 1.0
                return false
            }
            if holdStartedAt != nil {
                let since = holdingSince ?? now
                holdingSince = since
                if now - since > Self.holdingGraceMs {
                    holdStartedAt = nil
                    holdingSince = nil
                    holdProgress = 0.0
                }
            }
            return false
        }

        holdingSince = nil
        let locked = tracking == .locked
        let inRange = locked && cents != nil && abs(cents!) <= tolerance

        if confirmed {
            if inRange {
                outOfRangeSince = nil
                holdProgress = 1.0
            } else {
                let since = outOfRangeSince ?? now
                outOfRangeSince = since
                if now - since >= Self.releaseHysteresisMs {
                    reset()
                }
            }
            return false
        }

        if !inRange {
            let withinHysteresis = locked && holdStartedAt != nil && cents != nil &&
                abs(cents!) <= tolerance + Self.holdHysteresisCents
            if !withinHysteresis {
                holdStartedAt = nil
                holdProgress = 0.0
                return false
            }
        }

        lockedTargetId = targetId
        let start = holdStartedAt ?? now
        holdStartedAt = start
        let elapsed = max(0, now - start)
        holdProgress = min(1.0, Double(elapsed) / Double(max(1, holdMs)))
        if elapsed < holdMs { return false }

        confirmed = true
        holdProgress = 1.0
        holdStartedAt = nil
        holdingSince = nil
        outOfRangeSince = nil
        return true
    }
}
