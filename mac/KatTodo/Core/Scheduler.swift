import Foundation

enum SnoozePreset: String, CaseIterable, Identifiable, Sendable {
    case min15
    case min30
    case hour1
    case tomorrow

    var id: String { rawValue }

    var label: String {
        switch self {
        case .min15: return "15 minutes"
        case .min30: return "30 minutes"
        case .hour1: return "1 hour"
        case .tomorrow: return "Tomorrow 9 AM"
        }
    }
}

struct TickResult: Equatable, Sendable {
    var activeDay: String
    var activeSeconds: Double
    var shouldCheckIn: Bool
    var shouldPop: Bool
    var newLastSlot: Int?
    var delayedByGate: Bool
}

enum Scheduler {
    static let maxTickDeltaSeconds: Double = 15.0
    static let idleCutoffSeconds: Double = 300.0
    static let checkInThresholdSeconds: Double = 30.0 * 60.0

    private static let formatterLock = NSLock()
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let dueFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A day runs from 4 am to 4 am, so late nights still count as the same day.
    static func dayKey(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let shifted = date.addingTimeInterval(-4 * 3600)
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if dayFormatter.timeZone != timeZone {
            dayFormatter.timeZone = timeZone
        }
        return dayFormatter.string(from: shifted)
    }

    /// Calendar date string (`YYYY-MM-DD`) without the 4am shift, used for task due dates.
    static func dueKey(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        if dueFormatter.timeZone != timeZone {
            dueFormatter.timeZone = timeZone
        }
        return dueFormatter.string(from: date)
    }

    static func parseMinutesHHMM(_ raw: String) -> Int? {
        let bytes = Array(raw.utf8)
        guard bytes.count == 5, bytes[2] == UInt8(ascii: ":") else { return nil }
        for idx in [0, 1, 3, 4] {
            if bytes[idx] < UInt8(ascii: "0") || bytes[idx] > UInt8(ascii: "9") {
                return nil
            }
        }
        guard let hour = Int(raw.prefix(2)),
              let minute = Int(raw.suffix(2)),
              (0...23).contains(hour),
              (0...59).contains(minute) else {
            return nil
        }
        return hour * 60 + minute
    }

    static func isInQuietHours(_ date: Date, quietHours: QuietHours, timeZone: TimeZone = .current) -> Bool {
        guard quietHours.enabled,
              let start = parseMinutesHHMM(quietHours.start),
              let end = parseMinutesHHMM(quietHours.end),
              start != end else {
            return false
        }
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        let current = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if start < end {
            return current >= start && current < end
        } else {
            return current >= start || current < end
        }
    }

    static func slot(now: Date, every: Double) -> Int {
        let interval = max(60, every.isFinite ? every : 3600)
        return Int(floor(now.timeIntervalSince1970 / interval))
    }

    static func minutesToNext(now: Date, every: Double, snoozeUntil: Double = 0) -> Int {
        let nowSec = now.timeIntervalSince1970
        if snoozeUntil > nowSec {
            return max(1, Int(ceil((snoozeUntil - nowSec) / 60.0)))
        }
        let interval = max(60, every.isFinite ? every : 3600)
        let next = Double(slot(now: now, every: interval) + 1) * interval
        return max(1, Int(ceil((next - nowSec) / 60.0)))
    }

    static func computeSnoozeUntil(now: Date, preset: SnoozePreset, timeZone: TimeZone = .current) -> Double {
        switch preset {
        case .min15:
            return now.timeIntervalSince1970 + 15 * 60
        case .min30:
            return now.timeIntervalSince1970 + 30 * 60
        case .hour1:
            return now.timeIntervalSince1970 + 60 * 60
        case .tomorrow:
            var cal = Calendar(identifier: .gregorian)
            cal.locale = Locale(identifier: "en_US_POSIX")
            cal.timeZone = timeZone
            let startOfToday = cal.startOfDay(for: now)
            let tomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(24 * 3600)
            let nineAM = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow.addingTimeInterval(9 * 3600)
            return nineAM.timeIntervalSince1970
        }
    }

    /// Evaluates one scheduler heartbeat without mutating `checkInDay` (caller marks checked-in only after display).
    static func stepTick(
        now: Date,
        deltaSeconds: Double,
        idleSeconds: Double,
        state: RuntimeState,
        settings: AppSettings,
        isBusy: Bool,
        isFullscreen: Bool,
        isLookingAtApp: Bool,
        timeZone: TimeZone = .current
    ) -> TickResult {
        let clampedDelta = deltaSeconds.isFinite ? max(0, min(deltaSeconds, maxTickDeltaSeconds)) : 0
        let today = dayKey(now, timeZone: timeZone)
        var activeSeconds = state.activeDay == today ? max(0, state.activeSeconds) : 0
        if idleSeconds.isFinite && idleSeconds < idleCutoffSeconds {
            activeSeconds += clampedDelta
        }

        let currentSlot = slot(now: now, every: settings.every)
        let snoozed = settings.snoozeUntil > now.timeIntervalSince1970
        let quiet = isInQuietHours(now, quietHours: settings.quietHours, timeZone: timeZone)
        let fullscreenBlocked = settings.pauseInFullscreen && isFullscreen
        let blocked = isBusy || snoozed || quiet || fullscreenBlocked || isLookingAtApp

        if settings.dailyCheckIn && state.checkInDay != today && activeSeconds >= checkInThresholdSeconds {
            if !blocked {
                return TickResult(
                    activeDay: today,
                    activeSeconds: activeSeconds,
                    shouldCheckIn: true,
                    shouldPop: false,
                    newLastSlot: currentSlot,
                    delayedByGate: false
                )
            }
            return TickResult(
                activeDay: today,
                activeSeconds: activeSeconds,
                shouldCheckIn: false,
                shouldPop: false,
                newLastSlot: state.lastSlot ?? currentSlot,
                delayedByGate: true
            )
        }

        guard let previousSlot = state.lastSlot else {
            return TickResult(
                activeDay: today,
                activeSeconds: activeSeconds,
                shouldCheckIn: false,
                shouldPop: false,
                newLastSlot: currentSlot,
                delayedByGate: false
            )
        }

        guard currentSlot != previousSlot else {
            return TickResult(
                activeDay: today,
                activeSeconds: activeSeconds,
                shouldCheckIn: false,
                shouldPop: false,
                newLastSlot: previousSlot,
                delayedByGate: false
            )
        }

        guard settings.popOn else {
            return TickResult(
                activeDay: today,
                activeSeconds: activeSeconds,
                shouldCheckIn: false,
                shouldPop: false,
                newLastSlot: currentSlot,
                delayedByGate: false
            )
        }

        if blocked {
            return TickResult(
                activeDay: today,
                activeSeconds: activeSeconds,
                shouldCheckIn: false,
                shouldPop: false,
                newLastSlot: previousSlot,
                delayedByGate: true
            )
        }

        return TickResult(
            activeDay: today,
            activeSeconds: activeSeconds,
            shouldCheckIn: false,
            shouldPop: true,
            newLastSlot: currentSlot,
            delayedByGate: false
        )
    }

    static func dueDisplayLabel(_ due: String?, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let due = KatSchema.validDue(due) else { return nil }
        let today = dueKey(now, timeZone: timeZone)
        if due == today { return "Today" }
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "en_US_POSIX")
        cal.timeZone = timeZone
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now), due == dueKey(tomorrow, timeZone: timeZone) {
            return "Tomorrow"
        }
        return due < today ? "Overdue · \(due)" : due
    }

    static func isDueTodayOrOverdue(_ due: String?, now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
        guard let due = KatSchema.validDue(due) else { return false }
        return due <= dueKey(now, timeZone: timeZone)
    }
}
